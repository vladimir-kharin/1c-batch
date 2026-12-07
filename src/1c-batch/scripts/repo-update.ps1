# Получение изменений из хранилища в базу с обновлением БД.
# Использование: repo-update.ps1 [-Objects <имена>] [-XmlDir <папка>] [-SkipDbUpdate] [-Extension <имя>]
#   -Objects      — (опционально) имена через запятую; не указано — все изменения
#   -XmlDir       — (опционально) папка выгрузки: после получения — инкрементальная выгрузка в неё
#   -SkipDbUpdate — (опционально) не обновлять конфигурацию БД
#   -Extension    — (опционально) расширение; не указано — основная конфигурация
# Новые и удалённые в хранилище объекты принимаются без вопросов. Свои захваченные объекты не перезаписываются.
# В неподключённой к хранилищу базе получение заменяет всю конфигурацию — подключение проверяется при настройке (setup.md).
# Требует .1c-devbase.ps1 (база + хранилище).
param(
	[string]$Objects,
	[string]$XmlDir,
	[switch]$SkipDbUpdate,
	[string]$Extension
)
. "$PSScriptRoot\_common.ps1"
. (Get-DevBasePath)

Write-Host 'Получение изменений из хранилища...'
if ($Extension) { Write-Host "  Расширение: $Extension" }
if (-not $Objects) { Write-Host '  Объекты: все' }
$tail = @()
if (-not $SkipDbUpdate) { $tail = @('/UpdateDBCfg'); Write-Host '  Обновление БД: да' } else { Write-Host '  Обновление БД: нет' }
$code = Invoke-RepoOperation '/ConfigurationRepositoryUpdateCfg' $Objects $Extension -Extra @('-force') -Tail $tail
if ($code -ne 0) {
	Write-Host 'Ошибка получения из хранилища'
	exit 1
}
Write-Host 'Получение завершено'

if ($XmlDir) {
	if ((Invoke-IncrementalDump $XmlDir $Extension) -ne 0) { exit 1 }
} else {
	Write-NoDumpNote
}
exit 0
