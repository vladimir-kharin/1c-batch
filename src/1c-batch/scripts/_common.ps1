# Общие функции для PowerShell-скриптов навыка 1c-batch.
#
# ВАЖНО (Windows PowerShell 5.1): файлы .ps1 с кириллицей хранить в UTF-8 С BOM.
# Без BOM 5.1 читает .ps1 как ANSI (Windows-1251) и портит кириллицу — проверено.
# Это и есть причина перехода с .bat (cmd под chcp 65001 ненадёжно читает UTF-8).

$ErrorActionPreference = 'Stop'

# UTF-8 для вывода и пайпов: корректное чтение лога конфигуратора (/Out) и кириллицы.
$OutputEncoding = [System.Text.Encoding]::UTF8
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

function Get-DevBasePath {
	# Путь к настроечному файлу .1c-devbase.ps1.
	# Ищется в корне проекта, затем в подпапке tools\ (чтобы не засорять корень).
	# Дот-сорсить результат в вызывающем скрипте: . (Get-DevBasePath)
	$candidates = @(
		(Join-Path (Get-Location) '.1c-devbase.ps1'),
		(Join-Path (Get-Location) 'tools\.1c-devbase.ps1')
	)
	foreach ($p in $candidates) {
		if (Test-Path -LiteralPath $p) { return $p }
	}
	Write-Host 'Ошибка: не найден .1c-devbase.ps1 (искал в корне проекта и в tools\)'
	Write-Host 'Скопируйте .1c-devbase.ps1.example как .1c-devbase.ps1 (в корень проекта или в tools\) и заполните'
	Write-Host 'Порядок настройки для агента: references\setup.md в папке навыка'
	exit 1
}

function Get-IBArgs {
	# Параметры подключения к ИБ. Приоритет — серверная база.
	if ($ONEC_SERVER) {
		return @('/S', "$ONEC_SERVER\$ONEC_BASE")
	} elseif ($ONEC_FILEBASE_PATH) {
		return @('/F', $ONEC_FILEBASE_PATH)
	} else {
		Write-Host 'Ошибка: не указан ни сервер (ONEC_SERVER), ни путь к файловой базе (ONEC_FILEBASE_PATH)'
		exit 1
	}
}

function Get-AuthArgs {
	# Параметры авторизации (пустые — опускаются).
	$a = @()
	if ($ONEC_USER)     { $a += "/N$ONEC_USER" }
	if ($ONEC_PASSWORD) { $a += "/P$ONEC_PASSWORD" }
	return ,$a
}

function Format-ArgList {
	# Массив с квотированием элементов, содержащих пробелы или кавычки; кавычка внутри значения удваивается.
	# Для Start-Process -NoNewWindow (CreateProcess) — корректно передаёт кириллицу.
	param([Parameter(Mandatory)][string[]]$Items)
	return ($Items | ForEach-Object { if ($_ -match '[\s"]') { '"' + ($_ -replace '"', '""') + '"' } else { $_ } })
}

function ConvertTo-ArgString {
	# Единая строка аргументов с квотированием пробелов.
	# Нужна для НЕблокирующего Start-Process (без -NoNewWindow), который идёт через
	# ShellExecute: передача массива там может испортить кириллицу — строка безопасна.
	param([Parameter(Mandatory)][string[]]$Items)
	return ((Format-ArgList $Items) -join ' ')
}

function Invoke-Designer {
	# Запуск конфигуратора в ПАКЕТНОМ (блокирующем) режиме. Возвращает код возврата.
	#
	# Используется Start-Process -NoNewWindow -Wait -PassThru (а НЕ оператор '&'):
	#   * '&' для GUI-приложения 1cv8.exe не дожидается завершения (отсоединяется),
	#     $LASTEXITCODE при этом мусорный, а недождавшийся конфигуратор блокирует базу;
	#   * -NoNewWindow использует CreateProcess (не ShellExecute) — массив аргументов
	#     передаётся без порчи кириллицы.
	# Диагностика конфигуратора пишется в /Out лог и выводится в консоль;
	# текст лога остаётся в $script:LastDesignerLog для разбора вызывающим скриптом.
	param([Parameter(Mandatory)][string[]]$CommandArgs)

	$tempDir = Join-Path $env:TEMP ("1cbatch_" + [Guid]::NewGuid().ToString('N'))
	New-Item -ItemType Directory -Path $tempDir -Force | Out-Null
	try {
		$outFile = Join-Path $tempDir 'designer.log'
		$all = @('DESIGNER') + (Get-IBArgs) + (Get-AuthArgs) + @('/DisableStartupDialogs') + $CommandArgs + @('/Out', $outFile)
		$proc = Start-Process -FilePath $ONEC_PATH -ArgumentList (Format-ArgList $all) -NoNewWindow -Wait -PassThru
		$script:LastDesignerLog = ''
		if (Test-Path $outFile) {
			$log = (Get-Content $outFile -Raw -Encoding UTF8 -ErrorAction SilentlyContinue)
			if ($log) { $script:LastDesignerLog = $log }
			if ($log) {
				Write-Host '--- Лог конфигуратора ---'
				Write-Host $log.TrimEnd()
				Write-Host '--- Конец лога ---'
			}
		}
		return $proc.ExitCode
	} finally {
		if (Test-Path $tempDir) { Remove-Item $tempDir -Recurse -Force -ErrorAction SilentlyContinue }
	}
}

# ============================================================
# Хранилище конфигурации
# ============================================================
# Скрипты не знают устройства метаданных: имена объектов передаются платформе как есть,
# что считается отдельным объектом хранилища — решает платформа (её ответ — в логе).

function Get-RepoArgs {
	# Параметры подключения к хранилищу основной конфигурации или расширения (из .1c-devbase.ps1):
	#   $ONEC_REPO_PATH, $ONEC_REPO_USER, $ONEC_REPO_PASSWORD — основная конфигурация;
	#   $ONEC_REPO_EXT = @{ 'ИмяРасширения' = @{ Path = '...'; User = '...'; Password = '...' } }
	#     — расширения; User и Password можно не указывать — берутся основные.
	param([string]$Extension)

	$path = $ONEC_REPO_PATH; $user = $ONEC_REPO_USER; $pass = $ONEC_REPO_PASSWORD
	if ($Extension) {
		$ext = $null
		if ($ONEC_REPO_EXT -is [System.Collections.IDictionary]) { $ext = $ONEC_REPO_EXT[$Extension] }
		if (-not $ext -or -not $ext.Path) {
			Write-Host "Ошибка: не задано хранилище расширения '$Extension' (`$ONEC_REPO_EXT в .1c-devbase.ps1)"
			exit 1
		}
		$path = $ext.Path
		if ($ext.Contains('User'))     { $user = $ext.User }
		if ($ext.Contains('Password')) { $pass = $ext.Password }
	}
	if (-not $path) {
		Write-Host 'Ошибка: не задан адрес хранилища ($ONEC_REPO_PATH в .1c-devbase.ps1)'
		exit 1
	}
	if (-not $user) {
		Write-Host 'Ошибка: не задан пользователь хранилища ($ONEC_REPO_USER в .1c-devbase.ps1)'
		exit 1
	}
	$a = @('/ConfigurationRepositoryF', $path, '/ConfigurationRepositoryN', $user)
	if ($pass) { $a += @('/ConfigurationRepositoryP', $pass) }
	return ,$a
}

function New-TempDir {
	$d = Join-Path $env:TEMP ("1cbatch_" + [Guid]::NewGuid().ToString('N'))
	New-Item -ItemType Directory -Path $d -Force | Out-Null
	return $d
}

function New-RepoObjectsFile {
	# Файл списка объектов для команд хранилища (-Objects). Возвращает путь.
	# Objects — имена через запятую, как их понимает платформа: Catalog.Валюты, Catalog.Валюты.Form.ФормаЭлемента.
	# Configuration (Конфигурация) — корень конфигурации.
	# WithChildren — вместе с подчинёнными объектами на всю глубину; иначе ровно указанный объект. К корню не применяется.
	param([Parameter(Mandatory)][string]$Objects, [Parameter(Mandatory)][string]$Dir, [switch]$WithChildren)

	$child = if ($WithChildren) { 'true' } else { 'false' }
	$names = @($Objects -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ } | Select-Object -Unique)
	if ($names.Count -eq 0) {
		Write-Host 'Ошибка: пустой список объектов'
		exit 1
	}
	$lines = @('<?xml version="1.0" encoding="UTF-8"?>', '<Objects xmlns="http://v8.1c.ru/8.3/config/objects" version="1.0">')
	foreach ($n in $names) {
		if ($n -imatch '^(Configuration|Конфигурация)$') {
			# Корень — всегда без подчинённых: с ними это вся конфигурация.
			$lines += "`t<Configuration includeChildObjects=`"false`"/>"
		} else {
			$lines += "`t<Object fullName=`"$([Security.SecurityElement]::Escape($n))`" includeChildObjects=`"$child`"/>"
		}
	}
	$lines += '</Objects>'
	$file = Join-Path $Dir 'objects.xml'
	[IO.File]::WriteAllText($file, ($lines -join "`r`n"), (New-Object System.Text.UTF8Encoding($true)))

	Write-Host "  Объекты$(if ($WithChildren) { ' (с подчинёнными)' }): $($names -join ', ')"
	return $file
}

function Invoke-RepoOperation {
	# Операция с хранилищем по списку объектов. Результат по каждому объекту — в логе платформы,
	# код возврата фактического результата не отражает (захват не атомарен).
	param([Parameter(Mandatory)][string]$Command, [string]$Objects, [string]$Extension,
		[switch]$WithChildren, [string[]]$Extra = @(), [string[]]$Tail = @())
	# Extra — ключи команды (до -Extension), Tail — следующие команды (например /UpdateDBCfg).

	$repo = Get-RepoArgs $Extension
	$tmp = New-TempDir
	try {
		$cmd = @($Command)
		if ($Objects) { $cmd += @('-Objects', (New-RepoObjectsFile $Objects $tmp -WithChildren:$WithChildren)) }
		$cmd += $Extra
		if ($Extension) { $cmd += @('-Extension', $Extension) }
		$cmd += $Tail
		return (Invoke-Designer ($repo + $cmd))
	} finally {
		Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
	}
}

function Invoke-IncrementalDump {
	# Инкрементальная выгрузка в папку после операции, изменившей базу. Возвращает код возврата.
	param([Parameter(Mandatory)][string]$XmlDir, [string]$Extension)

	Write-Host "Выгрузка изменений в $XmlDir..."
	$a = @('/DumpConfigToFiles', $XmlDir, '-update', '-force')
	if ($Extension) { $a += @('-Extension', $Extension) }
	$code = Invoke-Designer $a
	if ($code -eq 0) { Write-Host 'Выгрузка завершена' } else { Write-Host 'Ошибка выгрузки. Операция с хранилищем выполнена — её результат в логе выше.' }
	return $code
}

function Write-NoDumpNote {
	Write-Host 'Папка выгрузки не передана (-XmlDir): файлы на диске могли отстать от базы.'
}

function Test-RepoBound {
	# Подключена ли база (расширение) к хранилищу из настроек — пробный захват несуществующего объекта.
	# Ничего не захватывается: платформа отвечает «Загруженный список объектов пуст» (проверено на 8.3.27).
	# Нужна перед получением изменений: у неподключённой базы /ConfigurationRepositoryUpdateCfg
	# заменяет конфигурацию версией из хранилища. Ответ разбирается по тексту (русский интерфейс);
	# не распознан — $false, получение не выполняется.
	param([string]$Extension)

	$repo = Get-RepoArgs $Extension
	$tmp = New-TempDir
	try {
		$f = Join-Path $tmp 'probe.xml'
		[IO.File]::WriteAllText($f, '<?xml version="1.0" encoding="UTF-8"?><Objects xmlns="http://v8.1c.ru/8.3/config/objects" version="1.0"><Object fullName="CommonModule.ПробаПодключения1cBatchНетТакогоОбъекта" includeChildObjects="false"/></Objects>', (New-Object System.Text.UTF8Encoding($true)))
		$a = $repo + @('/ConfigurationRepositoryLock', '-Objects', $f)
		if ($Extension) { $a += @('-Extension', $Extension) }
		$all = @('DESIGNER') + (Get-IBArgs) + (Get-AuthArgs) + @('/DisableStartupDialogs') + $a + @('/Out', (Join-Path $tmp 'probe.log'))
		Start-Process -FilePath $ONEC_PATH -ArgumentList (Format-ArgList $all) -NoNewWindow -Wait | Out-Null
		$log = [string](Get-Content (Join-Path $tmp 'probe.log') -Raw -Encoding UTF8 -ErrorAction SilentlyContinue)
		if ($log -match 'Загруженный список объектов пуст') { return $true }
		Write-Host 'Проверка подключения к хранилищу не пройдена. Ответ платформы:'
		Write-Host $log.Trim()
		return $false
	} finally {
		Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
	}
}

# ============================================================
# Что перезапишет инкрементальная выгрузка
# ============================================================

function Show-DumpChanges {
	# Список объектов, которыми база отличается от выгрузки в папке, — без записи файлов.
	# Сравнение — по ConfigDumpInfo.xml в папке. Возвращает код возврата.
	param([Parameter(Mandatory)][string]$XmlDir, [string]$Extension)

	$info = Join-Path $XmlDir 'ConfigDumpInfo.xml'
	if (-not (Test-Path -LiteralPath $info)) {
		Write-Host "Нет $info — сравнивать не с чем, выгрузка будет полной."
		return 1
	}
	$tmp = New-TempDir
	try {
		$list = Join-Path $tmp 'changes.txt'
		$a = @('/DumpConfigToFiles', (Join-Path $tmp 'dump'), '-getChanges', $list, '-configDumpInfoForChanges', (Resolve-Path -LiteralPath $info).ProviderPath)
		if ($Extension) { $a += @('-Extension', $Extension) }
		$code = Invoke-Designer $a
		if ($code -ne 0) { Write-Host 'Ошибка получения списка изменений'; return $code }
		$lines = @()
		if (Test-Path $list) { $lines = @(Get-Content $list -Encoding UTF8 | Where-Object { $_.Trim() }) }
		if ($lines.Count -eq 0) {
			Write-Host 'Отличий нет: выгрузка ничего не перезапишет.'
		} elseif ($lines.Count -eq 1 -and $lines[0].Trim() -eq 'FullDump') {
			Write-Host 'FullDump: список получить нельзя — в базе удалены объекты, которые есть в выгрузке, или выгрузка несравнима.'
			Write-Host 'Инкрементальная выгрузка перезапишет неизвестно что; удалённые объекты пропадут из папки.'
		} else {
			Write-Host 'Выгрузка перезапишет:'
			$lines | ForEach-Object { Write-Host "  $_" }
		}
		return 0
	} finally {
		Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
	}
}
