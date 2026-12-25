param(
    [string]$Ticker = 'SMOKEGUI',
    [switch]$WaitRealDelay
)

$ErrorActionPreference = 'Stop'
if ($WaitRealDelay) {
    Write-Host 'INFO: -WaitRealDelay hanya untuk Smoke-Chart.ps1; test GUI memakai data siap render.'
}
if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) {
    Write-Host 'SKIP: Smoke test WinForms chart hanya dijalankan di Windows.'
    exit 0
}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Windows.Forms.DataVisualization

$repoRoot = Split-Path -Parent $PSScriptRoot
$dashboardPath = Join-Path (Join-Path $repoRoot 'Core') 'DashboardGUI.ps1'
$tokens = $null
$errors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($dashboardPath, [ref]$tokens, [ref]$errors)
if (@($errors).Count -gt 0) { throw $errors[0].Message }
$names = @('Get-HistPricePt', 'Get-HistPointTime', 'Get-ChartWindowCutoff', 'Update-Chart', 'Update-StockCards')
$functions = $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)
foreach ($function in $functions) {
    if ($names -contains $function.Name) { Invoke-Expression $function.Extent.Text }
}

function Get-EntryField($Obj, [string]$Name) {
    if ($null -eq $Obj) { return $null }
    if ($Obj -is [System.Collections.IDictionary]) { return $Obj[$Name] }
    $property = $Obj.PSObject.Properties[$Name]
    if ($null -eq $property) { return $null }
    return $property.Value
}
function Load-StocksData { return @($script:TestStock) }
function Get-ChartHistoryFor($s) { return $script:TestHistory }
function Get-PrefCardGraph { return 'live' }
function Write-ChartError($Key, $Err) { throw ("Renderer error ${Key}: $Err") }
function Assert-Gui($Condition, $Message) { if (-not $Condition) { throw $Message } }

$nowUtc = [DateTime]::UtcNow
$script:TestStock = [PSCustomObject]@{ Ticker = $Ticker; Price = 110.0 }
$script:TestHistory = @(
    [PSCustomObject]@{ Time = $nowUtc.AddMinutes(-5).ToString('o'); C = 100.0; Price = 100.0 },
    [PSCustomObject]@{ Time = $nowUtc.AddMinutes(-1).ToString('o'); C = 110.0; Price = 110.0 }
)

$dgvStocks = New-Object System.Windows.Forms.DataGridView
$dgvStocks.Columns.Add('Ticker', 'Ticker') | Out-Null
$rowIndex = $dgvStocks.Rows.Add($Ticker)
$dgvStocks.Rows[$rowIndex].Tag = $Ticker
$dgvStocks.Rows[$rowIndex].Selected = $true
$chart = New-Object System.Windows.Forms.DataVisualization.Charting.Chart
$chartArea = New-Object System.Windows.Forms.DataVisualization.Charting.ChartArea
$chart.ChartAreas.Add($chartArea)
$series = New-Object System.Windows.Forms.DataVisualization.Charting.Series
$series.ChartType = [System.Windows.Forms.DataVisualization.Charting.SeriesChartType]::Line
$series.XValueType = [System.Windows.Forms.DataVisualization.Charting.ChartValueType]::DateTime
$series.MarkerStyle = [System.Windows.Forms.DataVisualization.Charting.MarkerStyle]::Circle
$chart.Series.Add($series)

$Global:SelectedTicker = $Ticker
$Global:CurrentTimeframe = 60
$Global:ChartCandles = $false
$Global:IsZoomed = $false
$Global:ZoomLevel = 1.0
$script:ChartForceDraw = $true
$script:ChartLastKey = ''
$ColorBg = [System.Drawing.Color]::FromArgb(24, 24, 28)
$ColorPanel = [System.Drawing.Color]::FromArgb(36, 36, 42)
$ColorText = [System.Drawing.Color]::FromArgb(220, 220, 225)
$ColorAccent = [System.Drawing.Color]::FromArgb(0, 150, 255)
$ColorSuccess = [System.Drawing.Color]::FromArgb(0, 200, 100)
$ColorDanger = [System.Drawing.Color]::FromArgb(255, 60, 60)
$ColorGrid = [System.Drawing.Color]::FromArgb(45, 45, 55)

try {
    Update-Chart
    Assert-Gui ($chart.Series[0].Points.Count -eq 2) "Grafik besar hanya memiliki $($chart.Series[0].Points.Count) titik"
    Assert-Gui ($chartArea.AxisX.Minimum -lt $chartArea.AxisX.Maximum) 'Axis X grafik besar kolaps'
    Write-Host 'PASS: Update-Chart menambahkan dua titik dari timestamp UTC'

    $script:TestHistory = @($script:TestHistory[0])
    $script:ChartForceDraw = $true
    Update-Chart
    Assert-Gui ($chart.Series[0].Points.Count -eq 1) 'Grafik besar satu titik tidak terisi'
    Assert-Gui ($chartArea.AxisX.Minimum -lt $chartArea.AxisX.Maximum) 'Axis X satu titik masih kolaps'
    Assert-Gui ($series.MarkerStyle -ne [System.Windows.Forms.DataVisualization.Charting.MarkerStyle]::None) 'Marker satu titik tidak aktif'
    Write-Host 'PASS: Grafik besar satu titik tetap memiliki axis dan marker'

    $Global:CurrentTimeframe = 1
    $script:TestHistory = @(
        [PSCustomObject]@{ Time = $nowUtc.AddMinutes(-5).ToString('o'); C = 100.0; Price = 100.0 },
        [PSCustomObject]@{ Time = $nowUtc.AddMinutes(-2).ToString('o'); C = 110.0; Price = 110.0 }
    )
    $script:ChartForceDraw = $true
    Update-Chart
    Assert-Gui ($chart.Series[0].Points.Count -ge 1) 'Grafik besar kosong saat seluruh data lebih tua dari timeframe'
    Assert-Gui ($chartArea.AxisX.Minimum -lt $chartArea.AxisX.Maximum) 'Axis data lama kolaps'
    Write-Host 'PASS: Grafik besar memakai jendela data lama yang tersedia'
    $Global:CurrentTimeframe = 60

    $script:TestHistory = @(
        [PSCustomObject]@{ Time = $nowUtc.AddHours(-2).ToString('o'); C = 100.0; Price = 100.0 },
        [PSCustomObject]@{ Time = $nowUtc.AddMinutes(-90).ToString('o'); C = 110.0; Price = 110.0 }
    )
    $parent = New-Object System.Windows.Forms.Panel
    $parent.Size = New-Object System.Drawing.Size(300, 200)
    $cardPanel = New-Object System.Windows.Forms.Panel
    $cardPanel.Size = New-Object System.Drawing.Size(205, 145)
    $cardPanel.Visible = $true
    $parent.Controls.Add($cardPanel)
    $mini = New-Object System.Windows.Forms.DataVisualization.Charting.Chart
    $miniArea = New-Object System.Windows.Forms.DataVisualization.Charting.ChartArea
    $mini.ChartAreas.Add($miniArea)
    $miniSeries = New-Object System.Windows.Forms.DataVisualization.Charting.Series
    $miniSeries.ChartType = [System.Windows.Forms.DataVisualization.Charting.SeriesChartType]::Line
    $miniSeries.XValueType = [System.Windows.Forms.DataVisualization.Charting.ChartValueType]::DateTime
    $miniSeries.MarkerStyle = [System.Windows.Forms.DataVisualization.Charting.MarkerStyle]::Circle
    $mini.Series.Add($miniSeries)
    $priceLabel = New-Object System.Windows.Forms.Label
    $deltaLabel = New-Object System.Windows.Forms.Label
    $updLabel = New-Object System.Windows.Forms.Label
    $dirLabel = New-Object System.Windows.Forms.Label
    $reloadButton = New-Object System.Windows.Forms.Button
    $info = @{
        Panel = $cardPanel; Price = $priceLabel; Delta = $deltaLabel; Chart = $mini
        Series = $miniSeries; Area = $miniArea; Base = 0.0; ReloadPending = $false
        LastReload = $null; Upd = $updLabel; Dir = $dirLabel; Reload = $reloadButton
    }
    $Global:StockCards = @{}
    $Global:StockCards[$Ticker] = $info
    $Global:CardChartTick = 0
    $Global:CardStaggerPos = 0
    $Global:CardStaggerDue = $true
    $Global:CardAutoLast = $null
    $lblCardCountdown = New-Object System.Windows.Forms.Label

    Update-StockCards -stocks @($script:TestStock)
    Assert-Gui ($miniSeries.Points.Count -ge 1) 'Kartu saham tidak memiliki titik series'
    Assert-Gui ([double]$info.Base -gt 0) 'Kartu saham tidak memiliki harga dasar'
    Assert-Gui ($deltaLabel.Text -ne 'Data 1 jam belum tersedia') 'Label kartu masih menyatakan data tidak tersedia'
    Write-Host 'PASS: Update-StockCards mengisi series dan label kartu'

    $dashboardText = [IO.File]::ReadAllText($dashboardPath)
    Assert-Gui ($dashboardText.Contains('$series.XValueType = [System.Windows.Forms.DataVisualization.Charting.ChartValueType]::DateTime')) 'Series grafik besar tidak deklaratif DateTime'
    Assert-Gui ($dashboardText.Contains('$miniSeries.XValueType = [System.Windows.Forms.DataVisualization.Charting.ChartValueType]::DateTime')) 'Series kartu tidak deklaratif DateTime'
    Write-Host 'PASS: Inisialisasi produksi deklaratif DateTime untuk kedua series'
    Write-Host 'GUI SMOKE RESULT: 5/5 PASS'
} finally {
    try { $chart.Dispose() } catch { }
    try { $mini.Dispose() } catch { }
    try { $dgvStocks.Dispose() } catch { }
    try { $parent.Dispose() } catch { }
    try { $cardPanel.Dispose() } catch { }
}
