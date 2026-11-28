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
	# Массив с квотированием элементов, содержащих пробелы.
	# Для Start-Process -NoNewWindow (CreateProcess) — корректно передаёт кириллицу.
	param([Parameter(Mandatory)][string[]]$Items)
	return ($Items | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } })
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

function Get-RepoArgs {
	# Параметры подключения к хранилищу: основной конфигурации или расширения.
	# Настройки — в .1c-devbase.ps1:
	#   $ONEC_REPO_PATH, $ONEC_REPO_USER, $ONEC_REPO_PASSWORD — хранилище основной конфигурации;
	#   $ONEC_REPO_EXT = @{ 'ИмяРасширения' = @{ Path = '...'; User = '...'; Password = '...' } }
	#     — хранилища расширений (User/Password можно не указывать — берутся основные).
	param([string]$Extension)

	$path = $ONEC_REPO_PATH; $user = $ONEC_REPO_USER; $pass = $ONEC_REPO_PASSWORD
	if ($Extension) {
		$ext = $null
		if ($ONEC_REPO_EXT -is [hashtable]) { $ext = $ONEC_REPO_EXT[$Extension] }
		if (-not $ext -or -not $ext.Path) {
			Write-Host "Ошибка: не задано хранилище расширения '$Extension' (`$ONEC_REPO_EXT в .1c-devbase.ps1)"
			exit 1
		}
		$path = $ext.Path
		if ($ext.ContainsKey('User'))     { $user = $ext.User }
		if ($ext.ContainsKey('Password')) { $pass = $ext.Password }
	}
	if (-not $path) {
		Write-Host 'Ошибка: не задан путь к хранилищу ($ONEC_REPO_PATH в .1c-devbase.ps1)'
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

# Каталог XML-выгрузки → тип объекта метаданных (для полного имени в списке объектов хранилища).
$script:RepoTypeByFolder = @{
	'AccountingRegisters' = 'AccountingRegister'; 'AccumulationRegisters' = 'AccumulationRegister'
	'Bots' = 'Bot'; 'BusinessProcesses' = 'BusinessProcess'; 'CalculationRegisters' = 'CalculationRegister'
	'Catalogs' = 'Catalog'; 'ChartsOfAccounts' = 'ChartOfAccounts'
	'ChartsOfCalculationTypes' = 'ChartOfCalculationTypes'; 'ChartsOfCharacteristicTypes' = 'ChartOfCharacteristicTypes'
	'CommandGroups' = 'CommandGroup'; 'CommonAttributes' = 'CommonAttribute'; 'CommonCommands' = 'CommonCommand'
	'CommonForms' = 'CommonForm'; 'CommonModules' = 'CommonModule'; 'CommonPictures' = 'CommonPicture'
	'CommonTemplates' = 'CommonTemplate'; 'Constants' = 'Constant'; 'DataProcessors' = 'DataProcessor'
	'DefinedTypes' = 'DefinedType'; 'DocumentJournals' = 'DocumentJournal'; 'DocumentNumerators' = 'DocumentNumerator'
	'Documents' = 'Document'; 'Enums' = 'Enum'; 'EventSubscriptions' = 'EventSubscription'
	'ExchangePlans' = 'ExchangePlan'; 'ExternalDataSources' = 'ExternalDataSource'; 'FilterCriteria' = 'FilterCriterion'
	'FunctionalOptions' = 'FunctionalOption'; 'FunctionalOptionsParameters' = 'FunctionalOptionsParameter'
	'HTTPServices' = 'HTTPService'; 'InformationRegisters' = 'InformationRegister'; 'IntegrationServices' = 'IntegrationService'
	'Languages' = 'Language'; 'PaletteColors' = 'PaletteColor'; 'Reports' = 'Report'; 'Roles' = 'Role'
	'ScheduledJobs' = 'ScheduledJob'; 'Sequences' = 'Sequence'; 'SessionParameters' = 'SessionParameter'
	'SettingsStorages' = 'SettingsStorage'; 'StyleItems' = 'StyleItem'; 'Styles' = 'Style'; 'Subsystems' = 'Subsystem'
	'Tasks' = 'Task'; 'WebServices' = 'WebService'; 'WebSocketClients' = 'WebSocketClient'
	'WSReferences' = 'WSReference'; 'XDTOPackages' = 'XDTOPackage'
}

function ConvertTo-RepoObjectName {
	# Элемент списка → полное имя объекта для хранилища.
	# Принимает полное имя («ОбщийМодуль.МойМодуль», «CommonModule.МойМодуль», «Конфигурация»)
	# или путь к файлу из XML-выгрузки («CommonModules/МойМодуль/Ext/Module.bsl», «Configuration.xml»).
	# Путь сводится к объекту верхнего уровня: «Documents/Заказ/Forms/Форма/Ext/Form/Module.bsl» → Document.Заказ.
	# Возвращает $null для корня конфигурации.
	param([Parameter(Mandatory)][string]$Item)

	$s = $Item.Trim().Trim('"')
	if ($s -imatch '^(Конфигурация|Configuration)$' -or $s -imatch '^Configuration\.xml$' -or $s -imatch '^Ext[\\/]') {
		return $null
	}
	if ($s -match '[\\/]' -or $s -imatch '\.(xml|bsl)$') {
		$parts = $s -split '[\\/]'
		$folder = $parts[0]
		if (-not $script:RepoTypeByFolder.ContainsKey($folder)) {
			Write-Host "Ошибка: не удалось определить тип объекта по пути '$Item' (каталог '$folder')"
			exit 1
		}
		if ($parts.Count -lt 2 -or -not $parts[1]) {
			Write-Host "Ошибка: в пути '$Item' нет имени объекта"
			exit 1
		}
		$name = $parts[1] -replace '\.xml$', ''
		return "$($script:RepoTypeByFolder[$folder]).$name"
	}
	return $s
}

function New-RepoObjectsFile {
	# Создаёт файл списка объектов для команд хранилища (-objects) и возвращает путь к нему.
	# Objects — список через запятую (полные имена и/или пути из XML-выгрузки).
	# Объекты берутся вместе с подчинёнными (формы, макеты), корень конфигурации — без подчинённых.
	param([Parameter(Mandatory)][string]$Objects, [Parameter(Mandatory)][string]$Dir)

	$root = $false
	$names = New-Object System.Collections.Generic.List[string]
	foreach ($item in ($Objects -split ',')) {
		if (-not $item.Trim()) { continue }
		$n = ConvertTo-RepoObjectName $item
		if ($null -eq $n) { $root = $true }
		elseif (-not $names.Contains($n)) { $names.Add($n) }
	}
	if (-not $root -and $names.Count -eq 0) {
		Write-Host 'Ошибка: пустой список объектов'
		exit 1
	}

	$lines = @('<?xml version="1.0" encoding="UTF-8"?>', '<Objects xmlns="http://v8.1c.ru/8.3/config/objects" version="1.0">')
	if ($root) { $lines += "`t<Configuration includeChildObjects=`"false`"/>" }
	foreach ($n in $names) {
		$lines += "`t<Object fullName=`"$([Security.SecurityElement]::Escape($n))`" includeChildObjects=`"true`"/>"
	}
	$lines += '</Objects>'

	$file = Join-Path $Dir 'objects.xml'
	[IO.File]::WriteAllText($file, ($lines -join "`r`n"), (New-Object System.Text.UTF8Encoding($true)))

	Write-Host '  Объекты:'
	if ($root) { Write-Host '    Конфигурация (корень, без подчинённых)' }
	foreach ($n in $names) { Write-Host "    $n" }
	return $file
}

function New-TempDir {
	$d = Join-Path $env:TEMP ("1cbatch_" + [Guid]::NewGuid().ToString('N'))
	New-Item -ItemType Directory -Path $d -Force | Out-Null
	return $d
}

function Write-RepoErrorHint {
	# Платформа при ошибке операции с хранилищем не всегда называет причину.
	# Если операция с хранилищем даже не началась — чаще всего база не подключена к хранилищу.
	if ($script:LastDesignerLog -match 'блокировки информационной базы') { return }
	# Подсказка нужна, только если платформа не назвала причину: в логе одна строка «Ошибка …».
	$lines = @($script:LastDesignerLog -split '\r?\n' | Where-Object { $_.Trim() })
	if ($lines.Count -le 1 -and $script:LastDesignerLog -notmatch 'Начало операции с хранилищем') {
		Write-Host 'Подсказка: операция с хранилищем не началась. Проверьте, что конфигурация (расширение) базы'
		Write-Host 'подключена к хранилищу, а путь и пользователь хранилища в .1c-devbase.ps1 указаны верно.'
	}
}
