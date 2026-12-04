# История хранилища: версии с автором, датой, комментарием и изменёнными объектами — обычным текстом.
# Использование: repo-history.ps1 [-Last <число>] [-NBegin <номер>] [-NEnd <номер>] [-Extension <имя>]
#   -Last           — (опционально) только последние N версий; отчёт строится целиком, в вывод — шапка и последние N
#   -NBegin         — (опционально) с какой версии; не указано — с первой (у большого хранилища вывод длинный)
#   -NEnd           — (опционально) по какую версию; не указано — по последнюю
#   -Extension      — (опционально) расширение; не указано — основная конфигурация
# Платформа строит отчёт только во внутреннем формате табличного документа (MOXCEL);
# скрипт переводит его в текст: строки отчёта — строками, ячейки строки — через пробел. Смысл текста не разбирается.
# Требует .1c-devbase.ps1 (база + хранилище).
param(
	[int]$Last,
	[int]$NBegin,
	[int]$NEnd,
	[string]$Extension
)
. "$PSScriptRoot\_common.ps1"
. (Get-DevBasePath)

function ConvertFrom-Moxcel([string]$Text) {
	# Текст ячеек по порядку. Ячейка: {"#","текст"}, кавычка внутри текста удвоена.
	# Начало новой строки отчёта в промежутке между ячейками: «},0},<строка>,0,<число ячеек>,0,»;
	# две такие метки подряд (пустая строка отчёта) — граница между версиями.
	$cells = [regex]::Matches($Text, '\{"#","((?:[^"]|"")*)"\}')
	$sb = New-Object System.Text.StringBuilder
	$prevEnd = 0
	foreach ($m in $cells) {
		$value = $m.Groups[1].Value.Replace('""', '"')
		if ($value -eq '') { $prevEnd = $m.Index + $m.Length; continue }
		if ($sb.Length -gt 0) {
			$gap = $Text.Substring($prevEnd, $m.Index - $prevEnd)
			$rows = [regex]::Matches($gap, '\},0\},\d+,0,\d+,0,').Count
			if ($rows -ge 2) { [void]$sb.Append("`n`n") } elseif ($rows -eq 1) { [void]$sb.Append("`n") } else { [void]$sb.Append(' ') }
		}
		[void]$sb.Append($value)
		$prevEnd = $m.Index + $m.Length
	}
	return $sb.ToString()
}

Write-Host 'История хранилища...'
if ($Extension) { Write-Host "  Расширение: $Extension" }
$repo = Get-RepoArgs $Extension
$tmp = New-TempDir
try {
	$file = Join-Path $tmp 'report.mxl'
	$a = @('/ConfigurationRepositoryReport', $file)
	if ($NBegin) { $a += @('-NBegin', $NBegin); Write-Host "  С версии: $NBegin" }
	if ($NEnd) { $a += @('-NEnd', $NEnd); Write-Host "  По версию: $NEnd" }
	if ($Extension) { $a += @('-Extension', $Extension) }
	$code = Invoke-Designer ($repo + $a)
	if ($code -ne 0 -or -not (Test-Path -LiteralPath $file)) {
		Write-Host 'Отчёт по хранилищу не построен — причина в логе выше'
		exit 1
	}
	$raw = [IO.File]::ReadAllText($file, [Text.Encoding]::UTF8)
	$text = ConvertFrom-Moxcel $raw
	if ($Last -gt 0) {
		# Блоки разделены пустой строкой (ConvertFrom-Moxcel): первый — шапка отчёта, дальше — версии по порядку.
		$blocks = @($text -split "`n`n")
		if ($blocks.Count -gt $Last + 1) {
			$text = (@($blocks[0]) + $blocks[($blocks.Count - $Last)..($blocks.Count - 1)]) -join "`n`n"
		}
		Write-Host "  Последних версий: $Last"
	}
	Write-DesignerLog $text -MaxLines 200 -Head 20 -Tail 150 -Title 'История хранилища' -EndTitle 'Конец истории'
	exit 0
} finally {
	Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
