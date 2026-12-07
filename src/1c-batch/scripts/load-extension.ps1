# Загрузка расширения конфигурации из XML в базу с обновлением БД.
# Использование: load-extension.ps1 <XML_DIR> <EXT_NAME> [FILES] [skipdbupdate]
#   XML_DIR      — каталог с XML-файлами расширения
#   EXT_NAME     — имя расширения в базе (если не существует — будет создано)
#   FILES        — (опционально) список файлов через запятую для частичной загрузки
#   skipdbupdate — (опционально) пропустить обновление расширения в БД
# По умолчанию после загрузки выполняется обновление расширения в БД.
# Требует .1c-devbase.ps1 в текущем каталоге.
param(
	[Parameter(Mandatory, Position = 0)][string]$XmlDir,
	[Parameter(Mandatory, Position = 1)][string]$ExtName,
	[Parameter(Position = 2)][string]$Arg3,
	[Parameter(Position = 3)][string]$Arg4
)
. "$PSScriptRoot\_common.ps1"
. (Get-DevBasePath)

$files = ''
$skipUpdate = $false

# %3 может быть списком файлов ИЛИ "skipdbupdate"; %4 — только "skipdbupdate".
if ($Arg3 -ieq 'skipdbupdate') {
	$skipUpdate = $true
} elseif ($Arg3) {
	$files = $Arg3
}
if ($Arg4 -ieq 'skipdbupdate') {
	$skipUpdate = $true
}

$load = @()
if ($files) {
	$load = @('-files', $files, '-Format', 'Hierarchical')
	Write-Host 'Частичная загрузка расширения...'
} else {
	Write-Host 'Загрузка расширения...'
}
Write-Host "  Источник: $XmlDir"
Write-Host "  Расширение: $ExtName"
if ($files) { Write-Host "  Файлы: $files" }

$upd = @()
if (-not $skipUpdate) {
	$upd = @('/UpdateDBCfg')
	Write-Host '  Обновление БД: да'
} else {
	Write-Host '  Обновление БД: нет'
}

$code = Invoke-Designer (@('/LoadConfigFromFiles', $XmlDir, '-Extension', $ExtName) + $load + @('-updateConfigDumpInfo') + $upd)

if ($code -eq 0) {
	Write-Host 'Загрузка завершена успешно'
	exit 0
} else {
	if ($upd) { Write-Host 'Загрузка или обновление конфигурации БД завершились ошибкой — причина в логе выше' } else { Write-Host 'Ошибка загрузки — причина в логе выше' }
	exit 1
}
