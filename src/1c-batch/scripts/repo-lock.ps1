# Захват объектов в хранилище (с получением актуальной версии объектов).
# Использование: repo-lock.ps1 -Objects <список> [-Extension <имя>]
#   -Objects   — объекты через запятую: полные имена («ОбщийМодуль.МойМодуль», «Конфигурация»)
#                или пути из XML-выгрузки («CommonModules/МойМодуль/Ext/Module.bsl», «Configuration.xml»).
#                Объект захватывается вместе с подчинёнными (формы, макеты, команды).
#                Для добавления/удаления объектов захватывайте и корень: «Конфигурация».
#   -Extension — (опционально) имя расширения; не указано — основная конфигурация
# Список обязателен: без него платформа захватила бы ВСЮ конфигурацию.
# Требует .1c-devbase.ps1 (база + хранилище) в текущем каталоге.
param(
	[Parameter(Mandatory)][string]$Objects,
	[string]$Extension
)
. "$PSScriptRoot\_common.ps1"
. (Get-DevBasePath)

$repo = Get-RepoArgs $Extension
$tmp = New-TempDir
try {
	Write-Host 'Захват объектов в хранилище...'
	if ($Extension) { Write-Host "  Расширение: $Extension" }
	$cmd = @('/ConfigurationRepositoryLock', '-objects', (New-RepoObjectsFile $Objects $tmp), '-revised')
	if ($Extension) { $cmd += @('-Extension', $Extension) }

	$code = Invoke-Designer ($repo + $cmd)
} finally {
	Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
}

# Версии объектов получаются из хранилища даже при неудачном захвате (например, объект занят другим).
if ($script:LastDesignerLog -match 'получен из хранилища') {
	Write-Host 'ВНИМАНИЕ: из хранилища получены более новые версии объектов.'
	Write-Host 'XML-исходники этих объектов устарели — перед правкой выгрузите их: dump-config.ps1 <XML_DIR> update (или dump-extension.ps1)'
}

if ($code -eq 0) {
	Write-Host 'Захват завершён успешно'
	exit 0
} else {
	Write-Host 'Ошибка захвата'
	Write-RepoErrorHint
	exit 1
}
