# Выгрузка конфигурации из базы в XML.
# Использование: dump-config.ps1 <XML_DIR> [update|changes]
#   XML_DIR — каталог для выгрузки XML
#   update  — (опционально) инкрементальная выгрузка (только изменения)
#   changes — (опционально) только показать, что перезапишет инкрементальная выгрузка; файлы не пишутся
# Требует .1c-devbase.ps1 в текущем каталоге.
param(
	[Parameter(Mandatory, Position = 0)][string]$XmlDir,
	[Parameter(Position = 1)][string]$Mode
)
. "$PSScriptRoot\_common.ps1"
. (Get-DevBasePath)

if ($Mode -and $Mode -notin @('update', 'changes')) {
	Write-Host "Ошибка: неизвестный режим '$Mode' (допустимо: update, changes)"
	exit 1
}
if ($Mode -ieq 'changes') { exit (Show-DumpChanges $XmlDir) }

$dump = @()
if ($Mode -ieq 'update') {
	$dump = @('-update', '-force')
	Write-Host 'Инкрементальная выгрузка конфигурации...'
} else {
	Write-Host 'Полная выгрузка конфигурации...'
}
Write-Host "  Результат: $XmlDir"

$code = Invoke-Designer (@('/DumpConfigToFiles', $XmlDir) + $dump)

if ($code -eq 0) {
	Write-Host 'Выгрузка завершена успешно'
	exit 0
} else {
	Write-Host 'Ошибка выгрузки'
	exit 1
}
