$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$dashboardPath = Join-Path $repoRoot 'Core/DashboardGUI.ps1'
$tokens = $null
$errors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($dashboardPath, [ref]$tokens, [ref]$errors)
if ($errors.Count -gt 0) { throw $errors[0].Message }

function Get-BuildHouseFunction([string]$Name) {
    $functions = $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)
    foreach ($functionAst in $functions) {
        if ($functionAst.Name -eq $Name) { return $functionAst.Extent.Text }
    }
    throw "Function $Name not found"
}

foreach ($name in @('Get-BuildPurchasePlan', 'Format-BuildShortageMessage', 'Invoke-BuildAutoPurchase', 'Build-House')) {
    Invoke-Expression (Get-BuildHouseFunction $name)
}

$pass = 0
$fail = 0

function Check-BuildHouse($Name, $Condition) {
    if ($Condition) {
        $script:pass++
        Write-Host "PASS: $Name"
    } else {
        $script:fail++
        Write-Host "FAIL: $Name"
    }
}

function Near-BuildHouseValue([double]$Actual, [double]$Expected) {
    return [Math]::Abs($Actual - $Expected) -le 0.01
}

function Get-Cfg([string]$Key, [double]$Default) {
    if ($script:Config.ContainsKey($Key)) { return [double]$script:Config[$Key] }
    return $Default
}
function Get-TypeNeeds([string]$TypeName) { return $script:Needs }
function Get-Materials { return $Global:GameState.Materials }
function Get-Workers { return $Global:GameState.Workers }
function Get-FreeWorkers {
    $free = [int]$Global:GameState.Workers.Count - $script:BusyWorkers
    if ($free -lt 0) { $free = 0 }
    return $free
}
function Get-BusyWorkers { return $script:BusyWorkers }
function Get-WorkerRoster { return @($Global:GameState.Workers.Roster) }
function New-WorkerEntry([bool]$Veteran) {
    $script:WorkerSerial++
    return [PSCustomObject]@{ Id = ("worker{0}" -f $script:WorkerSerial); Name = 'Test Worker'; Level = 1; Hours = 0.0; Built = 0 }
}
function Get-Houses { return @($Global:GameState.Houses) }
function Add-PlayerMoney([double]$Delta, [string]$Category, [string]$Detail) {
    $Global:GameState.Player.Money += $Delta
    $script:MoneyCalls += [PSCustomObject]@{ Delta = $Delta; Category = $Category; Detail = $Detail }
}
function Add-WorkStat([string]$Key, [double]$Delta) {
    $script:StatCalls += [PSCustomObject]@{ Key = $Key; Delta = $Delta }
}
function Show-BuildNotice([string]$Message, [string]$Title) {
    $script:NoticeCalls++
    $script:LastNotice = $Message
}
function Confirm-BuildAutoBuy([string]$Message) {
    $script:ConfirmCalls++
    $script:LastConfirmation = $Message
    return $script:ConfirmResult
}
function Update-BuildUI { $script:UiCalls++ }
function Update-WorkStatsUI { $script:UiCalls++ }
function Update-AllUI { $script:UiCalls++ }

function Reset-BuildHouseTest {
    $script:Needs = [PSCustomObject]@{ Known = $true; Hebel = 790.0; Semen = 55.0; Pasir = 10.0; Work = 90.0; Min = 3 }
    $script:Config = @{ HebelPrice = 300.0; SemenPrice = 2000.0; PasirPrice = 15000.0; WorkerBaseCost = 25000.0; WorkerCostGrowth = 1.35 }
    $script:BusyWorkers = 0
    $script:ConfirmResult = $true
    $script:ConfirmCalls = 0
    $script:NoticeCalls = 0
    $script:MoneyCalls = @()
    $script:StatCalls = @()
    $script:UiCalls = 0
    $script:WorkerSerial = 0
    $script:LastConfirmation = ''
    $script:LastNotice = ''
    $Global:GameState = [PSCustomObject]@{
        Player = [PSCustomObject]@{ Money = 1000000.0 }
        Materials = [PSCustomObject]@{ Hebel = 0.0; Semen = 0.0; Pasir = 0.0 }
        Workers = [PSCustomObject]@{ Count = 0; Xp = 0.0; Roster = @() }
        Houses = @()
    }
}

Reset-BuildHouseTest
$plan = Get-BuildPurchasePlan -Needs $script:Needs -Materials $Global:GameState.Materials -FreeWorkers 0 -WorkerCount 0 -HebelPrice 300 -SemenPrice 2000 -PasirPrice 15000 -WorkerBaseCost 25000 -WorkerCostGrowth 1.35
$expectedWorkerCost = 25000 * ([Math]::Pow(1.35, 0) + [Math]::Pow(1.35, 1) + [Math]::Pow(1.35, 2))
$expectedTotal = 497000 + $expectedWorkerCost
Check-BuildHouse 'Rencana menghitung selisih bahan dan pekerja' ($plan.Hebel -eq 790 -and $plan.Semen -eq 55 -and $plan.Pasir -eq 10 -and $plan.Workers -eq 3)
$planMaterialOk = Near-BuildHouseValue $plan.MaterialCost 497000
$planWorkerOk = Near-BuildHouseValue $plan.WorkerCost $expectedWorkerCost
$planTotalOk = Near-BuildHouseValue $plan.TotalCost $expectedTotal
Check-BuildHouse 'Rencana menghitung biaya bahan dan rekrutmen berurutan' ($planMaterialOk -and $planWorkerOk -and $planTotalOk)
$message = Format-BuildShortageMessage $plan 'Type 21' 1000000
Check-BuildHouse 'Konfirmasi memuat seluruh selisih' ($message.Contains('Hebel kurang 790 pcs') -and $message.Contains('Semen kurang 55 sak') -and $message.Contains('Pasir kurang 10 meter kubik') -and $message.Contains('Pekerja kurang 3 orang') -and $message.Contains('Total auto-beli'))

Reset-BuildHouseTest
Build-House 'Type 21'
$moneyAfterOk = Near-BuildHouseValue $Global:GameState.Player.Money (1000000 - $expectedTotal)
$moneyDeltaOk = Near-BuildHouseValue $script:MoneyCalls[0].Delta (-$expectedTotal)
Check-BuildHouse 'Auto-beli lengkap memotong cash tepat total selisih' ($moneyAfterOk -and $script:MoneyCalls.Count -eq 1 -and $moneyDeltaOk)
Check-BuildHouse 'Auto-beli lengkap menambah pekerja dan roster' ($Global:GameState.Workers.Count -eq 3 -and @($Global:GameState.Workers.Roster).Count -eq 3)
$houseCostOk = Near-BuildHouseValue $Global:GameState.Houses[0].Cost 497000
Check-BuildHouse 'Auto-beli lengkap tetap membuat rumah' ($Global:GameState.Houses.Count -eq 1 -and $Global:GameState.Houses[0].Workers -eq 3 -and $houseCostOk)
Check-BuildHouse 'Bahan hasil auto-beli dikonsumsi sesuai kebutuhan' ($Global:GameState.Materials.Hebel -eq 0 -and $Global:GameState.Materials.Semen -eq 0 -and $Global:GameState.Materials.Pasir -eq 0)

Reset-BuildHouseTest
$Global:GameState.Materials.Hebel = 100
$Global:GameState.Materials.Semen = 100
$Global:GameState.Materials.Pasir = 20
$Global:GameState.Workers.Count = 2
$Global:GameState.Workers.Roster = @([PSCustomObject]@{ Id = 'a' }, [PSCustomObject]@{ Id = 'b' })
$script:BusyWorkers = 1
Build-House 'Type 21'
$partialWorkerCost = 25000 * ([Math]::Pow(1.35, 2) + [Math]::Pow(1.35, 3))
$partialTotal = 207000 + $partialWorkerCost
$partialMoneyOk = Near-BuildHouseValue $Global:GameState.Player.Money (1000000 - $partialTotal)
Check-BuildHouse 'Selisih parsial hanya memotong kebutuhan yang kurang' ($partialMoneyOk -and $script:MoneyCalls.Count -eq 1)
Check-BuildHouse 'Stok berlebih tetap tersisa setelah pembangunan' ($Global:GameState.Materials.Hebel -eq 0 -and $Global:GameState.Materials.Semen -eq 45 -and $Global:GameState.Materials.Pasir -eq 10)
Check-BuildHouse 'Konfirmasi parsial tidak menampilkan bahan yang sudah cukup' ($script:LastConfirmation.Contains('Hebel kurang 690 pcs') -and -not $script:LastConfirmation.Contains('Semen kurang') -and -not $script:LastConfirmation.Contains('Pasir kurang') -and $script:LastConfirmation.Contains('Pekerja kurang 2 orang'))

Reset-BuildHouseTest
$script:ConfirmResult = $false
Build-House 'Type 21'
Check-BuildHouse 'Pembatalan konfirmasi tidak mengubah cash, stok, pekerja, atau rumah' ($Global:GameState.Player.Money -eq 1000000 -and $Global:GameState.Materials.Hebel -eq 0 -and $Global:GameState.Workers.Count -eq 0 -and $Global:GameState.Houses.Count -eq 0 -and $script:MoneyCalls.Count -eq 0)

Reset-BuildHouseTest
$Global:GameState.Player.Money = 1000
Build-House 'Type 21'
Check-BuildHouse 'Cash tidak cukup menampilkan notice tanpa pembelian' ($script:NoticeCalls -eq 1 -and $script:ConfirmCalls -eq 0 -and $Global:GameState.Player.Money -eq 1000 -and $Global:GameState.Workers.Count -eq 0 -and $Global:GameState.Houses.Count -eq 0 -and $script:MoneyCalls.Count -eq 0)

Reset-BuildHouseTest
$Global:GameState.Materials.Hebel = 790
$Global:GameState.Materials.Semen = 55
$Global:GameState.Materials.Pasir = 10
$Global:GameState.Workers.Count = 3
$Global:GameState.Workers.Roster = @([PSCustomObject]@{ Id = 'a' }, [PSCustomObject]@{ Id = 'b' }, [PSCustomObject]@{ Id = 'c' })
Build-House 'Type 21'
Check-BuildHouse 'Tanpa selisih pembangunan langsung tanpa konfirmasi atau potongan cash' ($script:ConfirmCalls -eq 0 -and $script:MoneyCalls.Count -eq 0 -and $Global:GameState.Player.Money -eq 1000000 -and $Global:GameState.Houses.Count -eq 1)

$dashboardText = Get-Content -LiteralPath $dashboardPath -Raw
Check-BuildHouse 'Semua tombol bangun tetap aktif' ($dashboardText.Contains('$pair[0].Enabled = $true') -and -not $dashboardText.Contains('$pair[0].Enabled = $ok'))

Write-Host ("BUILD_HOUSE SMOKE RESULT: {0}/{1} PASS" -f $pass, ($pass + $fail))
if ($fail -gt 0) { exit 1 }
