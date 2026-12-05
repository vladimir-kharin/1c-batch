# Выгрузка расширения конфигурации из базы в XML.
# Использование: dump-extension.ps1 <XML_DIR> <EXT_NAME> [full|changes]
#   XML_DIR  — каталог для выгрузки XML
#   EXT_NAME — имя расширения в базе
#   по умолчанию — инкрементальная выгрузка (только изменения; update — то же самое)
#   full     — (опционально) полная выгрузка
#   changes  — (опционально) только показать, что перезапишет инкрементальная выгрузка; файлы не пишутся
#   -Objects <имена> — (опционально, без режима) выгрузить только эти объекты: их файлы — версия базы
# Требует .1c-devbase.ps1 в текущем каталоге.
param(
	[Parameter(Mandatory, Position = 0)][string]$XmlDir,
	[Parameter(Mandatory, Position = 1)][string]$ExtName,
	[Parameter(Position = 2)][string]$Mode,
	[string]$Objects
)
. "$PSScriptRoot\_common.ps1"
. (Get-DevBasePath)

if ($Mode -and $Mode -notin @('full', 'update', 'changes')) {
	Write-Host "Ошибка: неизвестный режим '$Mode' (допустимо: full, changes)"
	exit 1
}
if ($Objects) {
	if ($Mode) { Write-Host 'Ошибка: -Objects не сочетается с режимом'; exit 1 }
	Write-Host 'Выгрузка объектов расширения...'
	Write-Host "  Результат: $XmlDir"
	Write-Host "  Расширение: $ExtName"
	$code = Invoke-ObjectsDump $XmlDir $Objects $ExtName
	if ($code -eq 0) { Write-Host 'Выгрузка завершена успешно'; exit 0 } else { Write-Host 'Ошибка выгрузки'; exit 1 }
}
if ($Mode -ieq 'changes') { exit (Show-DumpChanges $XmlDir $ExtName) }

Write-Host 'Выгрузка расширения...'
Write-Host "  Результат: $XmlDir"
Write-Host "  Расширение: $ExtName"

$upd = @()
if ($Mode -ieq 'full') {
	Write-Host '  Режим: полная'
} else {
	$upd = @('-update', '-force')
	Write-Host '  Режим: инкрементальная'
}

$code = Invoke-Designer (@('/DumpConfigToFiles', $XmlDir, '-Extension', $ExtName) + $upd) -BriefOnSuccess

if ($code -eq 0) {
	Write-Host 'Выгрузка завершена успешно'
	exit 0
} else {
	Write-Host 'Ошибка выгрузки'
	exit 1
}
