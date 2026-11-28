# Помещение изменений объектов в хранилище.
# Использование: repo-commit.ps1 -Objects <имена> -Comment <текст> [-KeepLocked] [-WithChildren] [-Extension <имя>]
#   -Objects    — имена через запятую: Catalog.Валюты, Configuration, CommonModule.Новый
#   -Comment    — комментарий к версии; многострочный — как есть, с переводами строк
#   -KeepLocked — (опционально) оставить объекты захваченными
#   -WithChildren — (опционально) вместе с подчинёнными, как при захвате с -WithChildren
#   -Extension  — (опционально) расширение; не указано — основная конфигурация
# Список обязателен: без него платформа поместила бы все захваченные объекты.
# Требует .1c-devbase.ps1 (база + хранилище).
param(
	[Parameter(Mandatory)][string]$Objects,
	[Parameter(Mandatory)][string]$Comment,
	[switch]$KeepLocked,
	[switch]$WithChildren,
	[string]$Extension
)
. "$PSScriptRoot\_common.ps1"
. (Get-DevBasePath)

Write-Host 'Помещение изменений в хранилище...'
if ($Extension) { Write-Host "  Расширение: $Extension" }
Write-Host "  Комментарий: $Comment"
# Платформа принимает по одному -comment на строку комментария.
$extra = @()
foreach ($line in ($Comment -split "\r?\n")) { $extra += @('-comment', $line) }
if ($KeepLocked) { $extra += '-keepLocked'; Write-Host '  Оставить захваченными: да' }

$code = Invoke-RepoOperation '/ConfigurationRepositoryCommit' $Objects $Extension -WithChildren:$WithChildren -Extra $extra
if ($code -eq 0) { Write-Host 'Помещение завершено' } else { Write-Host 'Ошибка помещения' }
exit $code
