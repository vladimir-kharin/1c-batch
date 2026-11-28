# Получение изменений из хранилища в конфигурацию (расширение) базы с обновлением БД.
# Использование: repo-update.ps1 [-Objects <список>] [-Extension <имя>] [-SkipDbUpdate]
#   -Objects      — (опционально) объекты через запятую: полные имена («ОбщийМодуль.МойМодуль»)
#                   или пути из XML-выгрузки («CommonModules/МойМодуль/Ext/Module.bsl»).
#                   Не указан — получаются все изменения.
#   -Extension    — (опционально) имя расширения; не указано — основная конфигурация
#   -SkipDbUpdate — (опционально) не обновлять конфигурацию БД
# Новые и удалённые в хранилище объекты принимаются без вопросов (-force).
# Захваченные текущим пользователем объекты не перезаписываются.
# Требует .1c-devbase.ps1 (база + хранилище) в текущем каталоге.
param(
	[string]$Objects,
	[string]$Extension,
	[switch]$SkipDbUpdate
)
. "$PSScriptRoot\_common.ps1"
. (Get-DevBasePath)

$repo = Get-RepoArgs $Extension
$tmp = New-TempDir
try {
	Write-Host 'Получение изменений из хранилища...'
	if ($Extension) { Write-Host "  Расширение: $Extension" }
	$cmd = @('/ConfigurationRepositoryUpdateCfg')
	if ($Objects) {
		$cmd += @('-objects', (New-RepoObjectsFile $Objects $tmp))
	} else {
		Write-Host '  Объекты: все'
	}
	$cmd += '-force'
	if ($Extension) { $cmd += @('-Extension', $Extension) }
	if (-not $SkipDbUpdate) {
		$cmd += '/UpdateDBCfg'
		Write-Host '  Обновление БД: да'
	} else {
		Write-Host '  Обновление БД: нет'
	}

	$code = Invoke-Designer ($repo + $cmd)
} finally {
	Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
}

if ($code -eq 0) {
	Write-Host 'Получение из хранилища завершено успешно'
	Write-Host 'Чтобы XML-исходники соответствовали базе — выгрузите изменения: dump-config.ps1 <XML_DIR> update (или dump-extension.ps1)'
	exit 0
} else {
	Write-Host 'Ошибка получения из хранилища'
	Write-RepoErrorHint
	exit 1
}
