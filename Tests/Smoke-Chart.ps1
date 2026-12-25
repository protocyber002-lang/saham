param(
    [int]$WorkerTimeoutSeconds = 15,
    [switch]$WaitRealDelay,
    [switch]$SkipDatabase
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$pass = 0
$fail = 0
$skip = 0
$tempRoots = @()

function Check($name, $cond) {
    if ($cond) {
        Write-Host ("PASS: " + $name) -ForegroundColor Green
        $script:pass++
    } else {
        Write-Host ("FAIL: " + $name) -ForegroundColor Red
        $script:fail++
    }
}

function Skip-Check($name) {
    Write-Host ("SKIP: " + $name) -ForegroundColor Yellow
    $script:skip++
}

function Assert-Smoke {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw $Message }
}

function New-ChartSmokeRoot {
    param(
        [string]$Root,
        [string]$Ticker,
        [double]$OldPrice,
        [double]$FreshPrice
    )
    $dataDir = Join-Path $Root 'Data'
    $modulesDir = Join-Path $Root 'Modules'
    $coreDir = Join-Path $Root 'Core'
    $null = New-Item -ItemType Directory -Path $dataDir -Force
    $null = New-Item -ItemType Directory -Path $modulesDir -Force
    $null = New-Item -ItemType Directory -Path $coreDir -Force
    foreach ($module in @('Storage.ps1', 'Db.ps1', 'DataStore.ps1')) {
        Copy-Item -LiteralPath (Join-Path (Join-Path $repoRoot 'Modules') $module) -Destination (Join-Path $modulesDir $module) -Force
    }
    Copy-Item -LiteralPath (Join-Path (Join-Path $repoRoot 'Core') 'HistoryWorker.ps1') -Destination (Join-Path $coreDir 'HistoryWorker.ps1') -Force
    $sqliteSource = Join-Path (Join-Path $repoRoot 'Lib') 'SQLite'
    if (Test-Path $sqliteSource) {
        $libDest = Join-Path $Root 'Lib'
        $null = New-Item -ItemType Directory -Path $libDest -Force
        Copy-Item -Path $sqliteSource -Destination $libDest -Recurse -Force
    }
    $oldIso = [DateTime]::Now.AddMinutes(-5).ToString('o')
    $freshIso = [DateTime]::Now.AddSeconds(-5).ToString('o')
    $history = @(
        [PSCustomObject]@{ Time = $oldIso; O = $OldPrice; H = ($OldPrice + 5.0); L = ($OldPrice - 5.0); C = $OldPrice; Price = $OldPrice },
        [PSCustomObject]@{ Time = $freshIso; O = $FreshPrice; H = ($FreshPrice + 5.0); L = ($FreshPrice - 5.0); C = $FreshPrice; Price = $FreshPrice }
    )
    $stock = [PSCustomObject]@{ Ticker = $Ticker; Price = $FreshPrice; History = $history }
    $json = ConvertTo-Json -InputObject @($stock) -Depth 6
    [System.IO.File]::WriteAllText((Join-Path $dataDir 'stocks.json'), $json, (New-Object System.Text.UTF8Encoding($false)))
    return $Root
}

function Reset-ChartScenario {
    param([string]$Root, [string]$Ticker)
    $Global:RootPath = $Root
    $Global:StocksPath = Join-Path (Join-Path $Root 'Data') 'stocks.json'
    $Global:StocksCache = $null
    $Global:StocksCacheTime = [DateTime]::MinValue
    $Global:GameDbPath = Join-Path (Join-Path $Root 'Data') 'game.db'
    $script:GameDb = $null
    $script:GameDbFailed = $false
    $script:HistCache = @{}
    $script:HistRefreshQ = New-Object System.Collections.Generic.List[string]
    $script:HistRefreshActive = @{}
    $script:HistRefreshJob = $null
    $script:HistRefreshBatch = @()
    $script:HistRefreshRetryAt = $null
    $script:ChartHistDisplay = @{}
    $script:ChartHistPending = @{}
    $script:ChartForceDraw = $false
    $stock = Load-StocksData | Where-Object { [string]$_.Ticker -eq $Ticker } | Select-Object -First 1
    Assert-Smoke ($null -ne $stock) ("Saham uji $Ticker tidak terbaca dari JSON isolated")
    return $stock
}

function Invoke-ChartScenario {
    param(
        [string]$Root,
        [string]$Ticker,
        [double]$ExpectedOldPrice,
        [double]$ExpectedFreshPrice,
        [bool]$RealDelay,
        [string]$Label
    )
    $stock = Reset-ChartScenario -Root $Root -Ticker $Ticker
    try {
        Enqueue-HistoryRefresh $Ticker
        Process-HistRefreshQ
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        while ($sw.Elapsed.TotalSeconds -lt $WorkerTimeoutSeconds) {
            Process-HistRefreshQ
            if ($script:HistCache.ContainsKey($Ticker)) {
                $cachedPoints = @($script:HistCache[$Ticker].Data)
                if ($cachedPoints.Count -gt 0) { break }
            }
            Start-Sleep -Milliseconds 100
        }
        $sw.Stop()
        Assert-Smoke ($script:HistCache.ContainsKey($Ticker)) ("Worker tidak mengisi cache dalam $WorkerTimeoutSeconds detik")
        $cachedPoints = @($script:HistCache[$Ticker].Data)
        Assert-Smoke ($cachedPoints.Count -ge 2) ("Worker mengisi cache tanpa riwayat yang cukup: $($cachedPoints.Count) titik")
        $live = @(Get-HistoryFor $stock)
        Assert-Smoke ($live.Count -ge 2) ("Cache live tidak terbaca oleh Get-HistoryFor: $($live.Count) titik")
        Assert-Smoke ([Math]::Abs([double]$live[0].Price - $ExpectedOldPrice) -lt 0.001) ("Titik lama tidak sesuai sumber $Label")
        Assert-Smoke ([Math]::Abs([double]$live[1].Price - $ExpectedFreshPrice) -lt 0.001) ("Titik baru tidak sesuai sumber $Label")

        $first = @(Get-ChartHistoryFor $stock)
        Assert-Smoke ($first.Count -eq 1) ("Seed titik lama harus satu titik, aktual: $($first.Count)")
        Assert-Smoke ([Math]::Abs([double]$first[0].Price - $ExpectedOldPrice) -lt 0.001) ("Seed grafik tidak memakai titik lama")
        Assert-Smoke ($script:ChartHistPending.ContainsKey($Ticker)) ("Snapshot tertunda tidak dibuat")
        $pending = $script:ChartHistPending[$Ticker]
        $delaySeconds = ($pending.VisibleAt - [DateTime]::Now).TotalSeconds
        Assert-Smoke ($delaySeconds -ge 55.0 -and $delaySeconds -le 65.0) ("Jeda snapshot bukan sekitar 60 detik: $delaySeconds")

        $third = [PSCustomObject]@{ Time = [DateTime]::Now.ToString('o'); O = 999.0; H = 999.0; L = 999.0; C = 999.0; Price = 999.0 }
        $script:HistCache[$Ticker] = @{ At = [DateTime]::Now; Data = @($live[0], $live[1], $third) }
        $beforeDelay = @(Get-ChartHistoryFor $stock)
        Assert-Smoke ($beforeDelay.Count -eq 1) ("Data baru bocor sebelum jeda 60 detik")
        $script:ChartForceDraw = $false

        $promoted = $false
        if ($RealDelay) {
            $deadline = [DateTime]::Now.AddSeconds(70.0)
            while ([DateTime]::Now -lt $deadline -and -not $promoted) {
                Process-HistRefreshQ
                $discard = @(Get-ChartHistoryFor $stock)
                $currentDisplay = @($script:ChartHistDisplay[$Ticker].Data)
                if ($currentDisplay.Count -ge 2) { $promoted = $true }
                elseif ([DateTime]::Now -lt $deadline) { Start-Sleep -Seconds 1 }
            }
        } else {
            $script:ChartHistPending[$Ticker].VisibleAt = [DateTime]::Now.AddSeconds(-1.0)
            $discard = @(Get-ChartHistoryFor $stock)
            $currentDisplay = @($script:ChartHistDisplay[$Ticker].Data)
            $promoted = ($currentDisplay.Count -ge 2)
        }
        Assert-Smoke $promoted ("Snapshot tidak dipromosikan setelah jeda")
        $display = @($script:ChartHistDisplay[$Ticker].Data)
        Assert-Smoke ($display.Count -eq 2) ("Snapshot setelah jeda harus dua titik, aktual: $($display.Count)")
        Assert-Smoke ([Math]::Abs([double]$display[1].Price - $ExpectedFreshPrice) -lt 0.001) ("Snapshot setelah jeda tidak memakai data yang benar")
        Assert-Smoke ([bool]$script:ChartForceDraw) ("ChartForceDraw tidak diinvalidasi saat snapshot tampil")

        $script:HistCache[$Ticker] = @{ At = [DateTime]::Now; Data = @($third) }
        $held = @(Get-ChartHistoryFor $stock)
        Assert-Smoke ($held.Count -eq 2) ("Data live mengganti tampilan tertunda terlalu cepat")
        Write-Host ("PASS: $Label - worker, cache, seed, jeda, dan invalidasi grafik")
    } finally {
        Stop-HistoryRefreshWorker
        try { Close-GameDb } catch { }
    }
}

Write-Host ("PowerShell: " + $PSVersionTable.PSVersion.ToString())
$tokens = $null
$errors = $null
$dashboardPath = Join-Path (Join-Path $repoRoot 'Core') 'DashboardGUI.ps1'
$ast = [System.Management.Automation.Language.Parser]::ParseFile($dashboardPath, [ref]$tokens, [ref]$errors)
if (@($errors).Count -gt 0) {
    Check "Parser DashboardGUI.ps1" $false
    Write-Host "SMOKE RESULT: $pass/$($pass + $fail) PASS ($skip skipped)" -ForegroundColor Red
    exit 1
}
Check 'Parser DashboardGUI.ps1' $true
$functionNames = @('Enqueue-HistoryRefresh', 'Get-HistoryFor', 'Restore-HistoryFromMain', 'Process-HistRefreshQ', 'Stop-HistoryRefreshWorker', 'Fetch-HistoryPts', 'Load-StocksData', 'Get-HistPointTime', 'Get-ChartWindowCutoff', 'Get-OldChartPoints', 'Get-ChartHistoryFor')
$functions = $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)
foreach ($function in $functions) {
    if ($functionNames -contains $function.Name) { Invoke-Expression $function.Extent.Text }
}
$updateChart = $functions | Where-Object { $_.Name -eq 'Update-Chart' } | Select-Object -First 1
$updateCards = $functions | Where-Object { $_.Name -eq 'Update-StockCards' } | Select-Object -First 1
Check 'Grafik besar dan kartu sama-sama memakai Get-ChartHistoryFor' ($null -ne $updateChart -and $null -ne $updateCards -and $updateChart.Extent.Text.Contains('Get-ChartHistoryFor') -and $updateCards.Extent.Text.Contains('Get-ChartHistoryFor'))

$jsonRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("saham-chart-json-" + [Guid]::NewGuid().ToString('N'))
$tempRoots += $jsonRoot
$null = New-ChartSmokeRoot -Root $jsonRoot -Ticker 'SMOKECHART' -OldPrice 100.0 -FreshPrice 110.0
. (Join-Path (Join-Path $jsonRoot 'Modules') 'Storage.ps1')
. (Join-Path (Join-Path $jsonRoot 'Modules') 'Db.ps1')
. (Join-Path (Join-Path $jsonRoot 'Modules') 'DataStore.ps1')
$utcExpected = [DateTime]::UtcNow.AddMinutes(-5)
$utcPoint = [PSCustomObject]@{ Time = $utcExpected.ToString('o'); Price = 100.0 }
$utcParsed = Get-HistPointTime $utcPoint $null
$utcTimeOk = ($null -ne $utcParsed -and $utcParsed.Kind -eq [DateTimeKind]::Local -and [Math]::Abs(($utcParsed.ToUniversalTime() - $utcExpected).TotalSeconds) -lt 1.0)
Check 'Timestamp UTC dinormalisasi ke waktu lokal untuk renderer' $utcTimeOk
$windowLatestUtc = [DateTime]::UtcNow.AddMinutes(-90)
$windowOldPoints = @(
    [PSCustomObject]@{ Time = [DateTime]::UtcNow.AddHours(-2).ToString('o'); Price = 100.0 },
    [PSCustomObject]@{ Time = $windowLatestUtc.ToString('o'); Price = 110.0 }
)
$windowCutoff = Get-ChartWindowCutoff $windowOldPoints ([DateTime]::Now) 1.0
$windowExpected = $windowLatestUtc.ToLocalTime().AddMinutes(-1.0)
Check 'Window chart memakai data terbaru saat timeframe lebih kecil dari umur data' ([Math]::Abs(($windowCutoff - $windowExpected).TotalSeconds) -lt 2.0)
$windowCurrentPoint = [PSCustomObject]@{ Time = [DateTime]::Now.AddSeconds(-30).ToString('o'); Price = 110.0 }
$windowCurrentCutoff = Get-ChartWindowCutoff @($windowCurrentPoint) ([DateTime]::Now) 1.0
Check 'Window chart tetap memakai cutoff sekarang saat data masih segar' ([Math]::Abs(($windowCurrentCutoff - [DateTime]::Now.AddMinutes(-1.0)).TotalSeconds) -lt 2.0)
try {
    Invoke-ChartScenario -Root $jsonRoot -Ticker 'SMOKECHART' -ExpectedOldPrice 100.0 -ExpectedFreshPrice 110.0 -RealDelay:$WaitRealDelay -Label 'JSON fallback'
    Check 'Skenario JSON fallback worker-to-chart' $true
} catch {
    Check ("Skenario JSON fallback worker-to-chart - " + $_.Exception.Message) $false
}

$dbProviderAvailable = $false
if ($SkipDatabase) {
    Skip-Check 'Skenario SQLite stock_history (dilewati oleh -SkipDatabase)'
} else {
    try {
        . (Join-Path (Join-Path $repoRoot 'Modules') 'Db.ps1')
        $null = Import-DbAssembly
        $dbProviderAvailable = $true
    } catch {
        Skip-Check ("Skenario SQLite stock_history - provider tidak tersedia: " + $_.Exception.Message)
    }
}

if ($dbProviderAvailable) {
    $dbRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("saham-chart-db-" + [Guid]::NewGuid().ToString('N'))
    $tempRoots += $dbRoot
    $db = $null
    $dbSetupOk = $false
    try {
        $null = New-ChartSmokeRoot -Root $dbRoot -Ticker 'SMOKECHARTDB' -OldPrice 100.0 -FreshPrice 110.0
        . (Join-Path (Join-Path $dbRoot 'Modules') 'Storage.ps1')
        . (Join-Path (Join-Path $dbRoot 'Modules') 'Db.ps1')
        . (Join-Path (Join-Path $dbRoot 'Modules') 'DataStore.ps1')
        $dbPath = Join-Path (Join-Path $dbRoot 'Data') 'game.db'
        $db = Open-Db -Path $dbPath
        $null = Invoke-DbExec -Connection $db -Sql "CREATE TABLE stock_history (Ticker TEXT NOT NULL, MinuteKey TEXT NOT NULL, TimeIso TEXT NOT NULL, O REAL NOT NULL, H REAL NOT NULL, L REAL NOT NULL, C REAL NOT NULL, PRIMARY KEY (Ticker, MinuteKey));"
        $oldIso = [DateTime]::Now.AddMinutes(-5).ToString('o')
        $freshIso = [DateTime]::Now.AddSeconds(-5).ToString('o')
        $null = Invoke-DbExec -Connection $db -Sql "INSERT INTO stock_history (Ticker, MinuteKey, TimeIso, O, H, L, C) VALUES (@ticker, @minute, @time, @o, @h, @l, @c);" -Params @{ ticker = 'SMOKECHARTDB'; minute = 'smoke-old'; time = $oldIso; o = 200.0; h = 205.0; l = 195.0; c = 200.0 }
        $null = Invoke-DbExec -Connection $db -Sql "INSERT INTO stock_history (Ticker, MinuteKey, TimeIso, O, H, L, C) VALUES (@ticker, @minute, @time, @o, @h, @l, @c);" -Params @{ ticker = 'SMOKECHARTDB'; minute = 'smoke-fresh'; time = $freshIso; o = 210.0; h = 215.0; l = 205.0; c = 210.0 }
        Close-Db -Connection $db
        $db = $null
        $dbSetupOk = $true
    } catch {
        if ($null -ne $db) { try { Close-Db -Connection $db } catch { } }
        Check ("Setup SQLite isolated - " + $_.Exception.Message) $false
    }
    if ($dbSetupOk) {
        try {
            Invoke-ChartScenario -Root $dbRoot -Ticker 'SMOKECHARTDB' -ExpectedOldPrice 200.0 -ExpectedFreshPrice 210.0 -RealDelay:$WaitRealDelay -Label 'SQLite stock_history'
            Check 'Skenario SQLite stock_history worker-to-chart' $true
        } catch {
            Check ("Skenario SQLite stock_history worker-to-chart - " + $_.Exception.Message) $false
        }
    }
}

foreach ($root in $tempRoots) {
    try { Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue } catch { }
}
Write-Host ""
Write-Host ("SMOKE RESULT: $pass/$($pass + $fail) PASS ($skip skipped)") -ForegroundColor $(if ($fail -eq 0) { 'Green' } else { 'Red' })
exit $fail
