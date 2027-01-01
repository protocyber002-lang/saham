$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'Modules/Clicker.ps1')
$pass = 0
$fail = 0

function Check-ClickerTab($Name, $Condition) {
    if ($Condition) {
        $script:pass++
        Write-Host "PASS: $Name"
    } else {
        $script:fail++
        Write-Host "FAIL: $Name"
    }
}

function Near-ClickerTabValue([double]$Actual, [double]$Expected, [double]$Tolerance = 0.001) {
    return [Math]::Abs($Actual - $Expected) -le $Tolerance
}

function Get-ClickerFunction([string]$FilePath, [string]$Name) {
    $tokens = $null
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($FilePath, [ref]$tokens, [ref]$errors)
    if ($errors.Count -gt 0) { throw ("Parser error in $FilePath") }
    $functions = $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)
    foreach ($functionAst in $functions) {
        if ($functionAst.Name -eq $Name) { return $functionAst.Extent.Text }
    }
    throw "Function $Name not found in $FilePath"
}

function Add-LedgerBuffered { param($Category, $Amount, $Detail) $script:testLedgerGain += [double]$Amount }

$dashboardPath = Join-Path $repoRoot 'Core/DashboardGUI.ps1'
foreach ($functionName in @('Flush-ClickerPendingGain', 'Add-ClickerPendingInterval', 'Add-ClickerAwayInterval', 'Sync-ClickerTabIncome', 'Test-DashboardSlowTick')) {
    Invoke-Expression (Get-ClickerFunction $dashboardPath $functionName)
}

function Reset-ClickerTabTest {
    param([double]$Rate = 10.0, $Flags = @{})
    $Global:GameState = [PSCustomObject]@{
        Player = [PSCustomObject]@{ Money = 0.0 }
        Sectors = [PSCustomObject]@{ Clicker = [PSCustomObject]@{ AutoRate = $Rate } }
        Flags = $Flags
    }
    $script:ClickerPendingGain = 0.0
    $script:ClickerPendingSeconds = 0.0
    $script:ClickerIncomeInitialized = $false
    $script:ClickerIncomeClosed = $false
    $script:ClickerTabSyncBusy = $false
    $script:ClickerMainTabActive = $false
    $script:ClickerLastIncomeUtc = [DateTime]::MinValue
    $script:ClickerActiveSnapshot = $null
    $script:ClickerAwayStartedUtc = $null
    $script:ClickerAwaySnapshot = $null
    $script:ClickerAwayBankedGain = 0.0
    $script:DashboardLastTickUtc = [DateTime]::MinValue
    $script:DashboardSlowTickElapsed = 0.0
    $script:testLedgerGain = 0.0
}

$t0 = [DateTime]::Parse('2025-01-01T00:00:00Z', [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)

Reset-ClickerTabTest -Rate 10
Sync-ClickerTabIncome -NowUtc $t0 -IsMainTabSelected $true
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(2) -IsMainTabSelected $true
Check-ClickerTab 'Akumulasi aktif memakai elapsed UTC' (Near-ClickerTabValue $script:ClickerPendingGain 20 -and $Global:GameState.Player.Money -eq 0)
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(2) -IsMainTabSelected $false
Check-ClickerTab 'Pindah tab menyimpan pending gain' (Near-ClickerTabValue $Global:GameState.Player.Money 20 -and $script:ClickerPendingGain -eq 0 -and -not $script:ClickerMainTabActive)
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(7) -IsMainTabSelected $false
Check-ClickerTab 'Tab lain tidak langsung menambah cash autoclick' (Near-ClickerTabValue $Global:GameState.Player.Money 20 -and $script:ClickerPendingGain -eq 0)
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(12) -IsMainTabSelected $true
Check-ClickerTab 'Kembali ke tab utama membayar durasi ditinggalkan' (Near-ClickerTabValue $Global:GameState.Player.Money 120 -and $script:ClickerMainTabActive -and $null -eq $script:ClickerAwayStartedUtc)
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(13) -IsMainTabSelected $true
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(13) -IsMainTabSelected $false
Check-ClickerTab 'Pending aktif tetap dibayar saat pindah lagi' (Near-ClickerTabValue $Global:GameState.Player.Money 130)

Reset-ClickerTabTest -Rate 2
Sync-ClickerTabIncome -NowUtc $t0 -IsMainTabSelected $true
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(1) -IsMainTabSelected $true
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(1) -IsMainTabSelected $false
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(4) -IsMainTabSelected $true
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(4) -IsMainTabSelected $false
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(6) -IsMainTabSelected $true
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(6) -IsMainTabSelected $false
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(6) -IsMainTabSelected $false -Finalize
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(20) -IsMainTabSelected $true
Check-ClickerTab 'Perpindahan cepat dan finalize tidak menghitung ganda' (Near-ClickerTabValue $Global:GameState.Player.Money 12 -and $script:ClickerIncomeClosed)

Reset-ClickerTabTest -Rate 5
Sync-ClickerTabIncome -NowUtc $t0 -IsMainTabSelected $true
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(3) -IsMainTabSelected $true
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(3) -IsMainTabSelected $true
Flush-ClickerPendingGain
Check-ClickerTab 'Save aktif membayar sekali dan mereset pending' (Near-ClickerTabValue $Global:GameState.Player.Money 15 -and $script:ClickerPendingGain -eq 0)
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(5) -IsMainTabSelected $true
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(5) -IsMainTabSelected $true
Flush-ClickerPendingGain
Check-ClickerTab 'Save berulang tidak menghitung interval yang sama' (Near-ClickerTabValue $Global:GameState.Player.Money 25)

Reset-ClickerTabTest -Rate 4
Sync-ClickerTabIncome -NowUtc $t0 -IsMainTabSelected $true
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(1) -IsMainTabSelected $false
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(4) -IsMainTabSelected $false
Check-ClickerTab 'Save saat tab lain tidak membayar premature' (Near-ClickerTabValue $Global:GameState.Player.Money 4)
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(4) -IsMainTabSelected $false -Finalize
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(10) -IsMainTabSelected $true
Flush-ClickerPendingGain
Check-ClickerTab 'Close saat tab lain membayar durasi away sekali' (Near-ClickerTabValue $Global:GameState.Player.Money 16 -and $script:ClickerIncomeClosed)

Reset-ClickerTabTest -Rate 3
Sync-ClickerTabIncome -NowUtc $t0 -IsMainTabSelected $true
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(2) -IsMainTabSelected $true
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(2) -IsMainTabSelected $true -Finalize
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(8) -IsMainTabSelected $true
Check-ClickerTab 'Close saat tab utama tidak menambah setelah finalize' (Near-ClickerTabValue $Global:GameState.Player.Money 6 -and $script:ClickerIncomeClosed)

Reset-ClickerTabTest -Rate 7
Sync-ClickerTabIncome -NowUtc $t0 -IsMainTabSelected $false
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(5) -IsMainTabSelected $false
Check-ClickerTab 'Initial state di tab lain tetap paused' (Near-ClickerTabValue $Global:GameState.Player.Money 0)
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(5) -IsMainTabSelected $true
Check-ClickerTab 'Initial state di tab lain dibayar saat kembali' (Near-ClickerTabValue $Global:GameState.Player.Money 35)

Reset-ClickerTabTest -Rate 0
Sync-ClickerTabIncome -NowUtc $t0 -IsMainTabSelected $true
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(5) -IsMainTabSelected $true
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(5) -IsMainTabSelected $false
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(10) -IsMainTabSelected $true
Check-ClickerTab 'Auto rate nol tidak menambah saldo' (Near-ClickerTabValue $Global:GameState.Player.Money 0 -and $script:ClickerPendingGain -eq 0)

$buffFlags = @{ StockBuffUntil = $t0.AddSeconds(3).ToString('o'); StockBuffMult = 2.0 }
Reset-ClickerTabTest -Rate 10 -Flags $buffFlags
Sync-ClickerTabIncome -NowUtc $t0 -IsMainTabSelected $true
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(1) -IsMainTabSelected $false
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(6) -IsMainTabSelected $true
Check-ClickerTab 'Buff away dihentikan tepat saat expired' (Near-ClickerTabValue $Global:GameState.Player.Money 90)

$buffFlags = [PSCustomObject]@{ StockBuffUntil = $t0.AddSeconds(4).ToString('o'); StockBuffMult = 2.0 }
Reset-ClickerTabTest -Rate 10 -Flags $buffFlags
Sync-ClickerTabIncome -NowUtc $t0 -IsMainTabSelected $true
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(6) -IsMainTabSelected $true
Check-ClickerTab 'Buff aktif dihitung sampai expiration' (Near-ClickerTabValue $script:ClickerPendingGain 100)

Reset-ClickerTabTest -Rate 10
Sync-ClickerTabIncome -NowUtc $t0 -IsMainTabSelected $true
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(2) -IsMainTabSelected $true
$Global:GameState.Sectors.Clicker.AutoRate = 20
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(2) -IsMainTabSelected $true
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(4) -IsMainTabSelected $true
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(4) -IsMainTabSelected $false
Check-ClickerTab 'Perubahan rate tidak diterapkan mundur' (Near-ClickerTabValue $Global:GameState.Player.Money 60)

Reset-ClickerTabTest -Rate 10
Sync-ClickerTabIncome -NowUtc $t0 -IsMainTabSelected $true
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(1) -IsMainTabSelected $false
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(3) -IsMainTabSelected $false
$Global:GameState.Sectors.Clicker.AutoRate = 20
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(3) -IsMainTabSelected $false
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(5) -IsMainTabSelected $false
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(5) -IsMainTabSelected $true
Check-ClickerTab 'Perubahan rate saat away memakai snapshot tiap segmen' (Near-ClickerTabValue $Global:GameState.Player.Money 70 -and $script:ClickerAwayBankedGain -eq 0)

Reset-ClickerTabTest -Rate 4
Sync-ClickerTabIncome -NowUtc $t0 -IsMainTabSelected $true
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(1) -IsMainTabSelected $false
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(4) -IsMainTabSelected $false
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(8) -IsMainTabSelected $true
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(8) -IsMainTabSelected $true
Check-ClickerTab 'Save saat away lalu kembali tidak menghitung ganda' (Near-ClickerTabValue $Global:GameState.Player.Money 32)

Reset-ClickerTabTest -Rate 4
Sync-ClickerTabIncome -NowUtc $t0 -IsMainTabSelected $true
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(1) -IsMainTabSelected $true
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(1) -IsMainTabSelected $false
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(4) -IsMainTabSelected $false
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(4) -IsMainTabSelected $false -CreditBanked
Check-ClickerTab 'Save -CreditBanked saat away membayar banked sekaligus' (Near-ClickerTabValue $Global:GameState.Player.Money 16 -and Near-ClickerTabValue $script:ClickerAwayBankedGain 0)
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(6) -IsMainTabSelected $false -CreditBanked
Check-ClickerTab 'Credit-banked berulang lanjut dari titik terakhir (tanpa dobel)' (Near-ClickerTabValue $Global:GameState.Player.Money 24)
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(6) -IsMainTabSelected $false
Sync-ClickerTabIncome -NowUtc $t0.AddSeconds(10) -IsMainTabSelected $true
Check-ClickerTab 'Kembali ke tab utama setelah credit-banked tetap tepat' (Near-ClickerTabValue $Global:GameState.Player.Money 40 -and $script:ClickerMainTabActive -and Near-ClickerTabValue $script:ClickerAwayBankedGain 0)

Reset-ClickerTabTest
$script:DashboardLastTickUtc = $t0
$script:DashboardSlowTickElapsed = 0.0
$script:ClickerPendingSeconds = 0.0
$slowFirst = Test-DashboardSlowTick -NowUtc $t0.AddSeconds(3)
Flush-ClickerPendingGain
$slowSecond = Test-DashboardSlowTick -NowUtc $t0.AddSeconds(5)
$slowThird = Test-DashboardSlowTick -NowUtc $t0.AddSeconds(6)
Check-ClickerTab 'Slow tick independen dari pending clicker' (-not $slowFirst -and $slowSecond -and -not $slowThird -and $script:ClickerPendingSeconds -eq 0)
$script:DashboardLastTickUtc = $t0
$script:DashboardSlowTickElapsed = 0.0
$slowStall = Test-DashboardSlowTick -NowUtc $t0.AddSeconds(12)
$slowAfterStall = Test-DashboardSlowTick -NowUtc $t0.AddSeconds(13)
Check-ClickerTab 'Slow tick memakai elapsed UTC saat GUI stall' ($slowStall -and -not $slowAfterStall)

$dashboardText = Get-Content -LiteralPath $dashboardPath -Raw
Check-ClickerTab 'Dashboard wiring tab dan finalize tersedia' ($dashboardText.Contains('$tabControl.Add_SelectedIndexChanged') -and $dashboardText.Contains('Sync-ClickerTabIncome -NowUtc ([DateTime]::UtcNow) -IsMainTabSelected (Test-DashboardMainTabSelected) -Finalize'))
Check-ClickerTab 'Slow tick tidak lagi bergantung pending seconds' (-not $dashboardText.Contains('$script:ClickerPendingSeconds -ge 5.0') -and $dashboardText.Contains('Test-DashboardSlowTick -NowUtc $nowUtc'))

Write-Host ("CLICKER_TABS SMOKE RESULT: {0}/{1} PASS" -f $pass, ($pass + $fail))
if ($fail -gt 0) { exit 1 }
