# Выгрузка конфигурации из базы в XML.
# Использование: dump-config.ps1 <XML_DIR> [full|changes]
#   XML_DIR — каталог для выгрузки XML
#   по умолчанию — инкрементальная выгрузка (только изменения; update — то же самое)
#   full    — (опционально) полная выгрузка
#   changes — (опционально) только показать, что перезапишет инкрементальная выгрузка; файлы не пишутся
# Требует .1c-devbase.ps1 в текущем каталоге.
param(
	[Parameter(Mandatory, Position = 0)][string]$XmlDir,
	[Parameter(Position = 1)][string]$Mode
)
. "$PSScriptRoot\_common.ps1"
. (Get-DevBasePath)

if ($Mode -and $Mode -notin @('full', 'update', 'changes')) {
	Write-Host "Ошибка: неизвестный режим '$Mode' (допустимо: full, changes)"
	exit 1
}
if ($Mode -ieq 'changes') { exit (Show-DumpChanges $XmlDir) }

$dump = @()
if ($Mode -ieq 'full') {
	Write-Host 'Полная выгрузка конфигурации...'
} else {
	$dump = @('-update', '-force')
	Write-Host 'Инкрементальная выгрузка конфигурации...'
}
Write-Host "  Результат: $XmlDir"

$code = Invoke-Designer (@('/DumpConfigToFiles', $XmlDir) + $dump) -BriefOnSuccess

if ($code -eq 0) {
	Write-Host 'Выгрузка завершена успешно'
	exit 0
} else {
	Write-Host 'Ошибка выгрузки'
	exit 1
}
