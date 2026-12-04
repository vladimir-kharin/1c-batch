# Поиск окружения 1С для установки и настройки навыка. Результат — JSON в stdout.
#
# Использование:
#   detect-env.ps1          — установленные платформы и базы из списков окна запуска
#                             (+ запомненные конфигуратором адреса хранилищ по каждой базе)
#   detect-env.ps1 -Base <часть имени> — то же, но только базы, у которых имя, имя на сервере
#                             или путь содержат эту строку (без учёта регистра)
#   detect-env.ps1 -Probe   — по .1c-devbase.ps1 текущего каталога: расширения базы и ответы платформы
#                             на пробные команды хранилища для конфигурации и каждого расширения
#
# Режим -Probe запускает конфигуратор в пакетном режиме (нужны логин и пароль базы в файле).
# Ответы платформы скрипт НЕ толкует: отдаёт код возврата и текст лога как есть.
# Что они значат, решает агент — по таблице в конце references\setup.md и по смыслу текста
# (формулировки зависят от версии и языка платформы).
param(
	[switch]$Probe,
	[string]$Base,
	[int]$TimeoutSec = 300
)
. "$PSScriptRoot\_common.ps1"
$script:DesignerTimeoutSec = $TimeoutSec

# ------------------------------------------------------------
# Чтение файлов окна запуска
# ------------------------------------------------------------

function Read-TextAuto([string]$Path) {
	# ReadAllText распознаёт BOM: ibases.v8i — UTF-8, 1cestart.cfg — UTF-16 LE.
	if (-not (Test-Path -LiteralPath $Path)) { return $null }
	return [IO.File]::ReadAllText($Path)
}

function Get-CfgValues([string]$Key) {
	# Значения ключа из пользовательского и общего 1cestart.cfg (ключи могут повторяться).
	$files = @(
		(Join-Path $env:APPDATA '1C\1CEStart\1cestart.cfg'),
		(Join-Path $env:ProgramData '1C\1CEStart\1cestart.cfg')
	)
	$res = @()
	foreach ($f in $files) {
		$t = Read-TextAuto $f
		if (-not $t) { continue }
		foreach ($line in ($t -split "`r?`n")) {
			if ($line -match "^\s*$Key\s*=\s*(.+?)\s*$") { $res += $matches[1] }
		}
	}
	return $res
}

function Get-DefaultRoots {
	# Стандартные каталоги установки платформы (пустые переменные пропускаются: на 32-разрядной
	# Windows нет ProgramFiles(x86), а Join-Path с пустым путём падает).
	$r = @()
	foreach ($pf in @($env:ProgramFiles, ${env:ProgramFiles(x86)})) { if ($pf) { $r += (Join-Path $pf '1cv8') } }
	return $r
}

function Test-LocalHost([string]$HostName) {
	# Имя этой машины: localhost, 127.0.0.1, имя компьютера или полное доменное имя.
	if (-not $HostName) { return $false }
	$names = @('localhost', '127.0.0.1', $env:COMPUTERNAME)
	try { $names += [Net.Dns]::GetHostEntry('localhost').HostName } catch { }
	if ($env:USERDNSDOMAIN) { $names += "$env:COMPUTERNAME.$env:USERDNSDOMAIN" }
	return [bool]($names | Where-Object { $_ -and $_ -ieq $HostName })
}

function ConvertTo-ServerKey([string]$Server) {
	# Сервер кластера → «host:port» для сравнения: первый адрес из списка, порт по умолчанию 1541,
	# все имена этой машины сводятся к localhost.
	$s = ($Server -split ',')[0].Trim()
	$h = $s; $port = '1541'
	if ($s -match '^(.+):(\d+)$') { $h = $matches[1]; $port = $matches[2] }
	if (Test-LocalHost $h) { $h = 'localhost' }
	return ($h.ToLowerInvariant() + ':' + $port)
}

function Get-Platforms {
	$roots = @(Get-CfgValues 'InstalledLocation')
	$roots += @(Get-DefaultRoots)
	if ($env:LOCALAPPDATA) { $roots += (Join-Path $env:LOCALAPPDATA 'Programs\1cv8') }
	$seen = @{}
	$list = @()
	foreach ($r in $roots) {
		if (-not $r -or -not (Test-Path -LiteralPath $r)) { continue }
		foreach ($d in Get-ChildItem -LiteralPath $r -Directory -ErrorAction SilentlyContinue) {
			if ($d.Name -notmatch '^\d+\.\d+\.\d+\.\d+$') { continue }
			$exe = Join-Path $d.FullName 'bin\1cv8.exe'
			if (-not (Test-Path -LiteralPath $exe)) { continue }
			$key = $exe.ToLowerInvariant()
			if ($seen.ContainsKey($key)) { continue }
			$seen[$key] = $true
			$list += [pscustomobject]@{ version = $d.Name; path = $exe; x86 = ($exe -match '\(x86\)') }
		}
	}
	# Сначала новые версии; при равной версии — 64-разрядная.
	return @($list | Sort-Object -Property @{ Expression = { [version]$_.version }; Descending = $true }, x86)
}

function ConvertFrom-ConnectString([string]$Connect) {
	# File="путь"; | Srvr="сервер";Ref="база"; | ws="URL";  (кавычки внутри удваиваются)
	$p = @{}
	foreach ($m in [regex]::Matches($Connect, '(\w+)\s*=\s*"((?:[^"]|"")*)"')) {
		$p[$m.Groups[1].Value.ToLowerInvariant()] = $m.Groups[2].Value -replace '""', '"'
	}
	if ($p.ContainsKey('file')) { return [pscustomobject]@{ type = 'file'; path = $p['file'] } }
	if ($p.ContainsKey('srvr')) { return [pscustomobject]@{ type = 'server'; server = $p['srvr']; ref = $p['ref'] } }
	if ($p.ContainsKey('ws'))   { return [pscustomobject]@{ type = 'web'; url = $p['ws'] } }
	return [pscustomobject]@{ type = 'unknown'; raw = $Connect }
}

function Read-V8i([string]$Path, [string]$Source) {
	$t = Read-TextAuto $Path
	if (-not $t) { return @() }
	$bases = @()
	$cur = $null
	$flush = {
		if ($cur -and $cur.Connect) {
			$bases += [pscustomobject]@{
				name           = $cur.Name
				folder         = $cur.Folder
				id             = $cur.ID
				connect        = (ConvertFrom-ConnectString $cur.Connect)
				version        = $cur.Version
				defaultVersion = $cur.DefaultVersion
				source         = $Source
			}
		}
	}
	foreach ($line in ($t -split "`r?`n")) {
		if ($line -match '^\s*\[(.+)\]\s*$') {
			. $flush
			$cur = @{ Name = $matches[1] }
		} elseif ($cur -and $line -match '^\s*(\w+)\s*=\s*(.*?)\s*$') {
			$cur[$matches[1]] = $matches[2]
		}
	}
	. $flush
	return $bases
}

function Get-Bases {
	$all = @()
	$all += Read-V8i (Join-Path $env:APPDATA '1C\1CEStart\ibases.v8i') 'user'
	foreach ($common in Get-CfgValues 'CommonInfoBases') {
		$all += Read-V8i $common $common
	}
	return $all
}

function Get-SrvInfoDirs {
	# Каталоги srvinfo локального сервера 1С: из параметра -d службы агента (ragent.exe),
	# иначе — <каталог установки>\srvinfo.
	$dirs = @()
	try {
		foreach ($s in Get-CimInstance Win32_Service -ErrorAction Stop | Where-Object { $_.PathName -match 'ragent\.exe' }) {
			if ($s.PathName -match '-d\s+"([^"]+)"' -or $s.PathName -match '-d\s+(\S+)') { $dirs += $matches[1] }
		}
	} catch { }
	foreach ($r in @(Get-CfgValues 'InstalledLocation') + @(Get-DefaultRoots)) {
		if ($r) { $dirs += (Join-Path $r 'srvinfo') }
	}
	# Без учёта регистра и завершающего слеша — один каталог, найденный двумя путями, не дублирует базы.
	$seen = @{}
	$res = @()
	foreach ($d in $dirs) {
		if (-not (Test-Path -LiteralPath $d)) { continue }
		$k = (Resolve-Path -LiteralPath $d).ProviderPath.TrimEnd('\').ToLowerInvariant()
		if ($seen.ContainsKey($k)) { continue }
		$seen[$k] = $true
		$res += $d
	}
	return $res
}

function Get-ClusterBases($Known) {
	# Серверные базы локального кластера из реестра кластера srvinfo\reg_<порт>\1CV8Clst.lst.
	# Файл читается и при остановленной службе (тогда базы видны, но подключиться к ним нельзя).
	# Базы, уже найденные в списках окна запуска, пропускаются.
	$res = @()
	$seenKeys = @{}
	foreach ($b in $Known) {
		if ($b.connect.type -eq 'server') { $seenKeys[(ConvertTo-ServerKey $b.connect.server) + '/' + ([string]$b.connect.ref).ToLowerInvariant()] = $true }
	}
	foreach ($dir in Get-SrvInfoDirs) {
		foreach ($reg in Get-ChildItem -LiteralPath $dir -Directory -Filter 'reg_*' -ErrorAction SilentlyContinue) {
			$lst = Join-Path $reg.FullName '1CV8Clst.lst'
			if (-not (Test-Path -LiteralPath $lst)) { continue }
			$port = $reg.Name -replace '^reg_', ''
			$server = if ($port -eq '1541') { 'localhost' } else { "localhost:$port" }
			$t = $null
			try { $t = [IO.File]::ReadAllText($lst) } catch { continue }
			foreach ($m in [regex]::Matches($t, '\{[0-9a-fA-F-]{36},"((?:[^"]|"")*)","((?:[^"]|"")*)","(?:PostgreSQL|MSSQLServer|IBMDB2|OracleDatabase)"')) {
				$ref = $m.Groups[1].Value -replace '""', '"'
				$key = (ConvertTo-ServerKey $server) + '/' + $ref.ToLowerInvariant()
				if ($seenKeys.ContainsKey($key)) { continue }
				$seenKeys[$key] = $true
				$res += [pscustomobject]@{
					name           = $ref
					folder         = $null
					id             = $null
					connect        = [pscustomobject]@{ type = 'server'; server = $server; ref = $ref }
					version        = $null
					defaultVersion = $null
					source         = 'cluster'
					description    = ($m.Groups[2].Value -replace '""', '"')
				}
			}
		}
	}
	return $res
}

# ------------------------------------------------------------
# Запомненные конфигуратором адреса хранилищ (без паролей)
# ------------------------------------------------------------

function Get-RepoHints([string]$BaseId) {
	# Конфигуратор хранит последние введённые адрес и пользователя хранилища в
	# %APPDATA%\1C\1cv8\<ID базы>\<подпапка>\1cv8.pfl. Для расширений адрес привязан
	# к идентификатору расширения, а не к имени. Это подсказка, а не факт подключения.
	if (-not $BaseId) { return $null }
	$dir = Join-Path $env:APPDATA "1C\1cv8\$BaseId"
	if (-not (Test-Path -LiteralPath $dir)) { return $null }
	$cfg = @(); $ext = @()
	foreach ($f in Get-ChildItem -LiteralPath $dir -Recurse -Filter '1cv8.pfl' -File -ErrorAction SilentlyContinue) {
		# Файл может быть занят конфигуратором — подсказка не обязательна, такой файл пропускаем.
		try { $t = [IO.File]::ReadAllText($f.FullName) } catch { continue }
		if ($t -notmatch 'Repository') { continue }
		$m = [regex]::Match($t, '"ConfigurationRepositoryURL",\s*\{"S","([^"]*)"\}(?:,\s*"ConfigurationRepositoryUserName",\s*\{"S","([^"]*)"\})?')
		if ($m.Success) {
			$cfg += [pscustomobject]@{ url = ($m.Groups[1].Value -replace '^file://', ''); user = $m.Groups[2].Value }
		}
		foreach ($e in [regex]::Matches($t, '\{1,([0-9a-fA-F-]{36})\}\s*\},\s*\{"#",[0-9a-fA-F-]{36},\s*\{\d+,\s*\{\s*\{"S","URL"\},\s*\{"S","([^"]*)"\}\s*\}(?:,\s*\{\s*\{"S","User"\},\s*\{"S","([^"]*)"\}\s*\})?')) {
			$ext += [pscustomobject]@{ extensionId = $e.Groups[1].Value; url = ($e.Groups[2].Value -replace '^file://', ''); user = $e.Groups[3].Value }
		}
	}
	if (-not $cfg -and -not $ext) { return $null }
	return [pscustomobject]@{
		configuration = @($cfg | Sort-Object url, user -Unique)
		extensions    = @($ext | Sort-Object extensionId, url, user -Unique)
	}
}

# ------------------------------------------------------------
# Пакетный запуск без вывода в консоль (stdout — только JSON)
# ------------------------------------------------------------

function Invoke-DesignerQuiet([string[]]$CommandArgs) {
	$tempDir = Join-Path $env:TEMP ('1cbatch_' + [Guid]::NewGuid().ToString('N'))
	New-Item -ItemType Directory -Path $tempDir -Force | Out-Null
	try {
		$outFile = Join-Path $tempDir 'designer.log'
		$CommandArgs = $CommandArgs | ForEach-Object { $_ -replace '\{TMP\}', $tempDir }
		$all = @('DESIGNER') + (Get-IBArgs) + (Get-AuthArgs) + @('/DisableStartupDialogs') + $CommandArgs + @('/Out', $outFile)
		# Окно с вопросом или монопольно открытая база держат конфигуратор бесконечно — ограничиваем ожидание.
		$proc = Start-Process -FilePath $ONEC_PATH -ArgumentList (Format-ArgList $all) -NoNewWindow -PassThru
		$null = $proc.Handle   # без обращения к Handle PowerShell 5.1 теряет ExitCode, если не ждать через -Wait
		$code = $null
		if ($proc.WaitForExit($script:DesignerTimeoutSec * 1000)) { $code = $proc.ExitCode }
		else {
			try { $proc.Kill() } catch { }
			$code = 'timeout'
		}
		$log = ''
		if (Test-Path $outFile) { $log = "$(Get-Content $outFile -Raw -Encoding UTF8 -ErrorAction SilentlyContinue)" }
		$log = $log.Trim()
		if ($code -eq 'timeout') { $log = ("конфигуратор не завершился за $($script:DesignerTimeoutSec) с и остановлен: возможно, база открыта монопольно или 1С показала окно с вопросом. " + $log).Trim() }
		return [pscustomobject]@{ code = $code; log = $log }
	} finally {
		Remove-Item $tempDir -Recurse -Force -ErrorAction SilentlyContinue
	}
}

function Invoke-RepoReport([string]$Extension) {
	# Проба без пароля: отчёт по хранилищу (только чтение, одна версия) БЕЗ параметров хранилища.
	# Получение изменений для пробы не годится: у неподключённой базы оно заменяет конфигурацию конфигурацией из хранилища.
	$a = @('/ConfigurationRepositoryReport', '{TMP}\report.txt', '-NBegin', '1', '-NEnd', '1')
	if ($Extension) { $a += @('-Extension', $Extension) }
	$r = Invoke-DesignerQuiet $a
	return [pscustomobject][ordered]@{ command = 'ConfigurationRepositoryReport без параметров хранилища'; code = $r.code; log = $r.log }
}

function Invoke-RepoLockProbe([string]$Extension) {
	# Проверка с параметрами хранилища из .1c-devbase.ps1: захват заведомо несуществующего объекта.
	# Безопасность: по ИТС (7.4.15.4) при указанном -Objects «в операции участвуют только указанные в файле объекты»;
	# несуществующий объект даёт пустой список и отказ, ничего не захватывается (проверено на 8.3.27).
	# Без -Objects платформа захватила бы всю конфигурацию — поэтому файл списка обязателен.
	$repo = Get-RepoArgsSafe $Extension
	if (-not $repo) { return $null }
	if ($repo -is [string]) { return [pscustomobject]@{ skipped = $repo } }
	$objFile = Join-Path $env:TEMP ('1cbatch_probe_' + [Guid]::NewGuid().ToString('N') + '.xml')
	$xml = '<?xml version="1.0" encoding="UTF-8"?><Objects xmlns="http://v8.1c.ru/8.3/config/objects" version="1.0">' +
		'<Object fullName="CommonModule.ПробаПодключения1cBatchНетТакогоОбъекта" includeChildObjects="false"/></Objects>'
	[IO.File]::WriteAllText($objFile, $xml, (New-Object Text.UTF8Encoding $true))
	try {
		$a = $repo + @('/ConfigurationRepositoryLock', '-Objects', $objFile)
		if ($Extension) { $a += @('-Extension', $Extension) }
		$r = Invoke-DesignerQuiet $a
	} finally {
		Remove-Item $objFile -Force -ErrorAction SilentlyContinue
	}
	return [pscustomobject][ordered]@{
		command = 'ConfigurationRepositoryLock несуществующего объекта CommonModule.ПробаПодключения1cBatchНетТакогоОбъекта с параметрами хранилища'
		repository = $repo[1]
		user       = $repo[3]
		code       = $r.code
		log        = $r.log
	}
}

function Get-RepoArgsSafe([string]$Extension) {
	# Как Get-RepoArgs из _common.ps1 (если он есть), но без exit: нет настроек — $null.
	$path = $ONEC_REPO_PATH; $user = $ONEC_REPO_USER; $pass = $ONEC_REPO_PASSWORD
	if ($Extension) {
		$ext = $null
		if ($ONEC_REPO_EXT -is [System.Collections.IDictionary]) { $ext = $ONEC_REPO_EXT[$Extension] }
		if (-not $ext -or -not $ext.Path) { return $null }
		$path = $ext.Path
		if ($ext.Contains('User'))     { $user = $ext.User }
		if ($ext.Contains('Password')) { $pass = $ext.Password }
	}
	if (-not $path) { return $null }
	# Хранилище указано, а пользователя нет (например, у расширения без User при неподключённой основной) — сказать, почему проверки нет.
	if (-not $user) { return 'не задан пользователь хранилища: ни User у расширения, ни $ONEC_REPO_USER' }
	$a = @('/ConfigurationRepositoryF', $path, '/ConfigurationRepositoryN', $user)
	if ($pass) { $a += @('/ConfigurationRepositoryP', $pass) }
	return ,$a
}

function Find-BaseId {
	# ID текущей базы (.1c-devbase.ps1) в списках окна запуска — для подсказок адресов.
	foreach ($b in Get-Bases) {
		$c = $b.connect
		if ($ONEC_SERVER -and $c.type -eq 'server') {
			if ((ConvertTo-ServerKey $c.server) -eq (ConvertTo-ServerKey $ONEC_SERVER) -and $c.ref -ieq $ONEC_BASE) { return $b.id }
		} elseif ($ONEC_FILEBASE_PATH -and $c.type -eq 'file') {
			$x = $c.path.TrimEnd('\', '/').Replace('/', '\')
			$y = $ONEC_FILEBASE_PATH.TrimEnd('\', '/').Replace('/', '\')
			if ($x -ieq $y) { return $b.id }
		}
	}
	return $null
}

# ------------------------------------------------------------

if (-not $Probe) {
	$bases = @(Get-Bases | ForEach-Object {
		$_ | Add-Member -NotePropertyName repoHints -NotePropertyValue (Get-RepoHints $_.id) -PassThru
	})
	$bases += @(Get-ClusterBases $bases)
	if ($Base) {
		$bases = @($bases | Where-Object { ($_.name, $_.connect.ref, $_.connect.path) -join '|' -like "*$Base*" })
	}
	$agents = @()
	try { $agents = @(Get-CimInstance Win32_Service -ErrorAction Stop | Where-Object { $_.PathName -match 'ragent\.exe' } | ForEach-Object { [pscustomobject]@{ Status = $(if ($_.State -eq 'Running') { 'Running' } else { $_.State }) } }) } catch { }
	[pscustomobject]@{
		platforms     = @(Get-Platforms)
		bases         = $bases
		serverRunning = $(if ($agents) { [bool]($agents | Where-Object { $_.Status -eq 'Running' }) } else { $null })
		note          = 'source: user — список окна запуска пользователя, путь к .v8i — общий список, cluster — реестр локального кластера (в окне запуска не зарегистрирована). web-базы (connect.type=web) пакетный режим не поддерживает; repoHints — последние введённые в конфигураторе адрес и пользователь хранилища, не факт подключения; serverRunning=false — служба сервера 1С остановлена, серверные базы недоступны'
	} | ConvertTo-Json -Depth 8 -Compress
	exit 0
}

# Файл настроек ищется так же, как в Get-DevBasePath, но при отсутствии ответ — JSON (stdout — только JSON).
$devBase = @((Join-Path (Get-Location) '.1c-devbase.ps1'), (Join-Path (Get-Location) 'tools\.1c-devbase.ps1')) |
	Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not $devBase) {
	[pscustomobject]@{ error = 'не найден .1c-devbase.ps1 (искал в корне проекта и в tools\); порядок настройки — references\setup.md' } | ConvertTo-Json
	exit 1
}
. $devBase
if (-not $ONEC_SERVER -and -not $ONEC_FILEBASE_PATH) {
	[pscustomobject]@{ error = 'в .1c-devbase.ps1 не указана база: нужен $ONEC_SERVER + $ONEC_BASE или $ONEC_FILEBASE_PATH' } | ConvertTo-Json
	exit 1
}
if (-not $ONEC_PATH -or -not (Test-Path -LiteralPath $ONEC_PATH)) {
	[pscustomobject]@{ error = "не найден исполняемый файл платформы: $ONEC_PATH" } | ConvertTo-Json
	exit 1
}

$list = Invoke-DesignerQuiet @('/DumpDBCfgList', '-AllExtensions')
if ($list.code -ne 0) {
	[pscustomobject][ordered]@{ error = 'команда /DumpDBCfgList завершилась с ошибкой — причина в log'; code = $list.code; log = $list.log } | ConvertTo-Json
	exit 1
}
# Имя расширения — идентификатор; служебные сообщения платформы содержат пробелы.
# Сырой ответ тоже отдаётся (extensionList), чтобы агент мог сверить список.
$extNames = @($list.log -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '^[\p{L}_][\p{L}\p{Nd}_]*$' })

$cfg = [ordered]@{ repoReport = (Invoke-RepoReport '') }
$lock = Invoke-RepoLockProbe ''
if ($lock) { $cfg.repoLockProbe = $lock }

$exts = @()
foreach ($n in $extNames) {
	$e = [ordered]@{ name = $n; repoReport = (Invoke-RepoReport $n) }
	$lock = Invoke-RepoLockProbe $n
	if ($lock) { $e.repoLockProbe = $lock }
	$exts += [pscustomobject]$e
}

[pscustomobject][ordered]@{
	base          = $(if ($ONEC_SERVER) { "$ONEC_SERVER\$ONEC_BASE" } else { $ONEC_FILEBASE_PATH })
	platform      = $ONEC_PATH
	extensionList = [pscustomobject][ordered]@{ command = 'DumpDBCfgList -AllExtensions'; code = $list.code; log = $list.log }
	configuration = [pscustomobject]$cfg
	extensions    = $exts
	repoHints     = (Get-RepoHints (Find-BaseId))
	note          = 'ответы платформы не истолкованы: значение code и log определи по таблице в конце references\setup.md, незнакомый текст — по смыслу'
} | ConvertTo-Json -Depth 8 -Compress
exit 0
