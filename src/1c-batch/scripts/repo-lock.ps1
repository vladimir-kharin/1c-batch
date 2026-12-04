# Захват объектов в хранилище с получением их актуальной версии.
# Использование: repo-lock.ps1 -Objects <имена> [-XmlDir <папка>] [-WithChildren] [-Extension <имя>]
#   -Objects      — имена через запятую: Catalog.Валюты, Catalog.Валюты.Form.ФормаЭлемента, Configuration
#   -XmlDir       — (опционально) папка выгрузки: после захвата — инкрементальная выгрузка в неё
#   -WithChildren — (опционально) вместе с подчинёнными объектами на всю глубину
#   -Extension    — (опционально) расширение; не указано — основная конфигурация
# Результат по каждому объекту — в логе. Захват не атомарен: при коде 1 часть объектов может быть захвачена.
# Требует .1c-devbase.ps1 (база + хранилище).
param(
	[Parameter(Mandatory)][string]$Objects,
	[string]$XmlDir,
	[switch]$WithChildren,
	[string]$Extension
)
. "$PSScriptRoot\_common.ps1"
. (Get-DevBasePath)

Write-Host 'Захват объектов в хранилище...'
if ($Extension) { Write-Host "  Расширение: $Extension" }
$code = Invoke-RepoOperation '/ConfigurationRepositoryLock' $Objects $Extension -WithChildren:$WithChildren -Extra @('-revised')
if ($code -eq 0) { Write-Host 'Захват завершён' } else { Write-Host 'Захват завершён с ошибкой — смотрите строки лога по каждому объекту' }

# Версии приходят и для объектов, которые захватить не удалось, — выгрузка нужна в любом случае.
if ($XmlDir) {
	if ((Invoke-IncrementalDump $XmlDir $Extension) -ne 0) { exit 1 }
} else {
	Write-NoDumpNote
}
exit $code
