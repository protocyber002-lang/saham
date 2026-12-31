$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot

function Get-WebQueueFunction([string]$FilePath, [string]$Name) {
    $tokens = $null
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($FilePath, [ref]$tokens, [ref]$errors)
    if ($errors.Count -gt 0) { throw ("Parser error in $FilePath") }
    $functions = $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)
    foreach ($functionAst in $functions) {
        if ($functionAst.Name -eq $Name) { return $functionAst.Extent.Text }
    }
    throw "Function $Name not found"
}

$dashboardPath = Join-Path $repoRoot 'Core/DashboardGUI.ps1'
foreach ($name in @('Get-OrderId', 'Collect-Orders', 'Process-WebQueue')) {
    Invoke-Expression (Get-WebQueueFunction $dashboardPath $name)
}

$tempRoot = Join-Path ([IO.Path]::GetTempPath()) ('saham-web-queue-' + [Guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $tempRoot -Force
$Global:QueuePath = Join-Path $tempRoot 'queue.json'
$pass = 0
$fail = 0

function Check-WebQueue($Name, $Condition) {
    if ($Condition) {
        $script:pass++
        Write-Host "PASS: $Name"
    } else {
        $script:fail++
        Write-Host "FAIL: $Name"
    }
}

function Reset-WebQueueTest {
    $Global:QueueOrders = @()
    $Global:ProcessedOrderIds = New-Object System.Collections.Generic.List[string]
    $Global:QueueSeenIds = New-Object System.Collections.Generic.List[string]
    $Global:ActiveProfileName = 'profile'
    $Global:GameState = [PSCustomObject]@{ Player = [PSCustomObject]@{ Money = 1000.0 } }
    $script:BuyCalls = 0
    $script:SellCalls = 0
    $script:BuyResult = $true
    $script:SellResult = 'OK'
    $script:QueueWriteResult = $true
    $script:ReceiptCalls = 0
}

function New-WebQueueOrder([string]$Id, [string]$Action, [string]$Profile) {
    return [PSCustomObject]@{
        Id = $Id
        Action = $Action
        Ticker = 'TEST'
        Qty = 1
        Profile = $Profile
        Time = '2026-01-01T00:00:00Z'
    }
}

function Enter-QueueLock { return $true }
function Log-Perf { param($Stage, $Ms) }
function Load-StocksData { return @([PSCustomObject]@{ Ticker = 'TEST'; Price = 100.0 }) }
function Read-JsonSafe {
    param($Path, $Default, $Validator)
    if ($Path -eq $Global:QueuePath) { return ,@($Global:QueueOrders) }
    return $Default
}
function Write-QueueSafe($Orders, [switch]$LockHeld) {
    if (-not $script:QueueWriteResult) { return $false }
    if ($null -eq $Orders) { $Global:QueueOrders = @() } else { $Global:QueueOrders = @($Orders) }
    return $true
}
function Add-Receipt { param($Id, $Status, $Message) $script:ReceiptCalls++ }
function Do-Buy([int]$Qty, [string]$TickerOverride = '') { $script:BuyCalls++; return $script:BuyResult }
function Do-WebSell([string]$Ticker, [int]$Qty) { $script:SellCalls++; return $script:SellResult }

try {
    Reset-WebQueueTest
    $Global:QueueOrders = @(New-WebQueueOrder 'order-0001' 'BUY' 'profile')
    $script:BuyResult = $false
    $null = Process-WebQueue -SkipSchedule
    Check-WebQueue 'Order beli yang gagal tetap di antrian' ($script:BuyCalls -eq 1 -and $Global:QueueOrders.Count -eq 1 -and $Global:ProcessedOrderIds.Count -eq 0)

    Reset-WebQueueTest
    $Global:QueueOrders = @(New-WebQueueOrder 'order-0002' 'BUY' 'profile')
    $null = Process-WebQueue -SkipSchedule
    Check-WebQueue 'Order beli sukses dibersihkan setelah eksekusi' ($script:BuyCalls -eq 1 -and $Global:QueueOrders.Count -eq 0 -and $Global:ProcessedOrderIds.Count -eq 0)

    Reset-WebQueueTest
    $Global:QueueOrders = @(New-WebQueueOrder 'order-0003' 'BUY' 'profile')
    $script:QueueWriteResult = $false
    $null = Process-WebQueue -SkipSchedule
    Check-WebQueue 'Kegagalan tulis mencegah eksekusi dan mempertahankan order' ($script:BuyCalls -eq 0 -and $Global:QueueOrders.Count -eq 1)

    Reset-WebQueueTest
    $Global:QueueOrders = @(
        New-WebQueueOrder 'order-0004' 'BUY' 'profile'
        New-WebQueueOrder 'order-0005' 'BUY' 'other-profile'
    )
    $null = Process-WebQueue -SkipSchedule
    Check-WebQueue 'Order profil lain tetap dipertahankan' ($script:BuyCalls -eq 1 -and $Global:QueueOrders.Count -eq 1 -and $Global:QueueOrders[0].Id -eq 'order-0005')

    Reset-WebQueueTest
    $Global:QueueOrders = @(New-WebQueueOrder 'order-0006' 'SELL' 'profile')
    $script:SellResult = 'Tidak punya saham'
    $null = Process-WebQueue -SkipSchedule
    Check-WebQueue 'Order jual gagal permanen dibersihkan dengan receipt' ($script:SellCalls -eq 1 -and $Global:QueueOrders.Count -eq 0 -and $script:ReceiptCalls -ge 1)
} finally {
    Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host ("WEB_QUEUE SMOKE RESULT: {0}/{1} PASS" -f $pass, ($pass + $fail))
if ($fail -gt 0) { exit 1 }
