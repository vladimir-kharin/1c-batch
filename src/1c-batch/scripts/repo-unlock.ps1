# Отмена захвата объектов в хранилище.
# Использование: repo-unlock.ps1 -Objects <имена> [-Force] [-XmlDir <папка>] [-SkipDbUpdate] [-WithChildren] [-Extension <имя>]
#   -Objects   — имена через запятую: Catalog.Валюты, Catalog.Валюты.Form.ФормаЭлемента
#   -Force     — (опционально) отменить и для изменённых объектов: в базу возвращается версия из хранилища,
#                ЛОКАЛЬНЫЕ ИЗМЕНЕНИЯ В БАЗЕ ТЕРЯЮТСЯ. Без -Force изменённый объект не освобождается.
#   -XmlDir    — (опционально) с -Force: после отмены — инкрементальная выгрузка в папку
#   -SkipDbUpdate — (опционально) с -Force: не обновлять конфигурацию БД (по умолчанию обновляется,
#                иначе в базе продолжают работать отменённые правки)
#   -WithChildren — (опционально) вместе с подчинёнными, как при захвате с -WithChildren
#   -Extension — (опционально) расширение; не указано — основная конфигурация
# Список обязателен: без него платформа отменила бы захват всех объектов.
# Требует .1c-devbase.ps1 (база + хранилище).
param(
	[Parameter(Mandatory)][string]$Objects,
	[switch]$Force,
	[string]$XmlDir,
	[switch]$SkipDbUpdate,
	[switch]$WithChildren,
	[string]$Extension
)
. "$PSScriptRoot\_common.ps1"
. (Get-DevBasePath)

Write-Host 'Отмена захвата объектов в хранилище...'
if ($Extension) { Write-Host "  Расширение: $Extension" }
$extra = @()
if ($Force) { $extra += '-force'; Write-Host '  С потерей изменений в базе: да' }
$code = Invoke-RepoOperation '/ConfigurationRepositoryUnlock' $Objects $Extension -WithChildren:$WithChildren -Extra $extra
if ($code -eq 0) { Write-Host 'Отмена захвата завершена' } else { Write-Host 'Ошибка отмены захвата' }

# С -Force конфигурация вернулась к версии хранилища, а конфигурация БД — нет: обновляем отдельным запуском.
# В одной команде с /ConfigurationRepositoryUnlock платформа /UpdateDBCfg не выполняет (проверено 05.12.2026, 8.3.27).
if ($Force -and -not $SkipDbUpdate) {
	Write-Host 'Обновление конфигурации БД...'
	$u = @('/UpdateDBCfg')
	if ($Extension) { $u += @('-Extension', $Extension) }
	if ((Invoke-Designer $u) -eq 0) { Write-Host 'Обновление БД завершено' } else { Write-Host 'Ошибка обновления конфигурации БД'; $code = 1 }
}

# С -Force база вернулась к версии хранилища — файлы надо догнать.
if ($Force) {
	if ($XmlDir) {
		if ((Invoke-IncrementalDump $XmlDir $Extension) -ne 0) { exit 1 }
	} else {
		Write-NoDumpNote
	}
}
exit $code
