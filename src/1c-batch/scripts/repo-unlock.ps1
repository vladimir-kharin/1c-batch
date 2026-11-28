# Отмена захвата объектов в хранилище.
# Использование: repo-unlock.ps1 -Objects <список> [-Extension <имя>] [-Force]
#   -Objects   — объекты через запятую: полные имена или пути из XML-выгрузки (как в repo-lock.ps1)
#   -Extension — (опционально) имя расширения; не указано — основная конфигурация
#   -Force     — (опционально) отменить захват изменённых объектов. ЛОКАЛЬНЫЕ ИЗМЕНЕНИЯ ТЕРЯЮТСЯ:
#                в конфигурацию возвращается версия из хранилища. Без -Force изменённый объект
#                не освобождается (ошибка «Объект ... был изменен»).
# Список обязателен: без него платформа отменила бы захват всех объектов.
# Требует .1c-devbase.ps1 (база + хранилище) в текущем каталоге.
param(
	[Parameter(Mandatory)][string]$Objects,
	[string]$Extension,
	[switch]$Force
)
. "$PSScriptRoot\_common.ps1"
. (Get-DevBasePath)

$repo = Get-RepoArgs $Extension
$tmp = New-TempDir
try {
	Write-Host 'Отмена захвата объектов в хранилище...'
	if ($Extension) { Write-Host "  Расширение: $Extension" }
	$cmd = @('/ConfigurationRepositoryUnlock', '-objects', (New-RepoObjectsFile $Objects $tmp))
	if ($Force) { $cmd += '-force'; Write-Host '  С потерей локальных изменений: да' }
	if ($Extension) { $cmd += @('-Extension', $Extension) }

	$code = Invoke-Designer ($repo + $cmd)
} finally {
	Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
}

if ($code -eq 0) {
	Write-Host 'Отмена захвата завершена успешно'
	exit 0
} else {
	Write-Host 'Ошибка отмены захвата'
	Write-RepoErrorHint
	exit 1
}
