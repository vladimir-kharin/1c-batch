# Помещение изменений объектов в хранилище.
# Использование: repo-commit.ps1 -Objects <список> -Comment <текст> [-Extension <имя>] [-KeepLocked]
#   -Objects    — объекты через запятую: полные имена или пути из XML-выгрузки (как в repo-lock.ps1).
#                 Новый объект помещается вместе с корнем: «Конфигурация,ОбщийМодуль.Новый».
#   -Comment    — комментарий к версии хранилища
#   -Extension  — (опционально) имя расширения; не указано — основная конфигурация
#   -KeepLocked — (опционально) оставить объекты захваченными после помещения
# Список обязателен: без него платформа поместила бы все захваченные объекты.
# Требует .1c-devbase.ps1 (база + хранилище) в текущем каталоге.
param(
	[Parameter(Mandatory)][string]$Objects,
	[Parameter(Mandatory)][string]$Comment,
	[string]$Extension,
	[switch]$KeepLocked
)
. "$PSScriptRoot\_common.ps1"
. (Get-DevBasePath)

$repo = Get-RepoArgs $Extension
$tmp = New-TempDir
try {
	Write-Host 'Помещение изменений в хранилище...'
	if ($Extension) { Write-Host "  Расширение: $Extension" }
	Write-Host "  Комментарий: $Comment"
	$cmd = @('/ConfigurationRepositoryCommit', '-objects', (New-RepoObjectsFile $Objects $tmp), '-comment', $Comment)
	if ($KeepLocked) { $cmd += '-keepLocked'; Write-Host '  Оставить захваченными: да' }
	if ($Extension) { $cmd += @('-Extension', $Extension) }

	$code = Invoke-Designer ($repo + $cmd)
} finally {
	Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
}

if ($code -eq 0) {
	Write-Host 'Помещение завершено успешно'
	exit 0
} else {
	Write-Host 'Ошибка помещения'
	Write-RepoErrorHint
	exit 1
}
