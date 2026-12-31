$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'Modules/Storage.ps1')
. (Join-Path $repoRoot 'Modules/DataStore.ps1')

function Get-AdminGuiFunction([string]$FilePath, [string]$Name) {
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

$adminPath = Join-Path $repoRoot 'Core/AdminGUI.ps1'
foreach ($name in @('Test-AdminStockRequestExists', 'Save-AdminStockRequest', 'Process-AdminStockRequestQueue', 'Start-AdminWaitTimer', 'Wait-AdminStockApplied', 'Wait-AdminStockGone')) {
    Invoke-Expression (Get-AdminGuiFunction $adminPath $name)
}

$tempRoot = Join-Path ([IO.Path]::GetTempPath()) ('saham-admin-async-' + [Guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $tempRoot -Force
$Global:AdminPendingStockRequests = New-Object System.Collections.Generic.List[object]
$Global:AdminWaitTimers = New-Object System.Collections.Generic.List[object]
$pass = 0
$fail = 0

class FakeAdminTimer {
    [int]$Interval
    [scriptblock]$Tick
    [bool]$Started
    [bool]$Disposed
    [void] Add_Tick([scriptblock]$Value) { $this.Tick = $Value }
    [void] Start() { $this.Started = $true }
    [void] Stop() { $this.Started = $false }
    [void] Dispose() { $this.Disposed = $true }
    [void] Fire() { if ($null -ne $this.Tick) { & $this.Tick } }
}

function New-Object {
    param([string]$TypeName)
    if ($TypeName -eq 'System.Windows.Forms.Timer') { return [FakeAdminTimer]::new() }
    if ($TypeName -like '*UTF8Encoding*') { return [Text.UTF8Encoding]::new($false) }
    throw "Unexpected New-Object type: $TypeName"
}

function Read-AdminStocksRaw { return @($Global:AdminStocks) }
function Check-AdminAsync($Name, $Condition) {
    if ($Condition) {
        $script:pass++
        Write-Host "PASS: $Name"
    } else {
        $script:fail++
        Write-Host "FAIL: $Name"
    }
}

try {
    $Global:AdminStocks = @([PSCustomObject]@{ Ticker = 'TEST' })
    $Global:AdminCallbackResult = $null
    Wait-AdminStockApplied -Check { param($s) $s.Ticker -eq 'TEST' } -Callback { param($applied) $Global:AdminCallbackResult = $applied } -MaxTries 2
    $timer = $Global:AdminWaitTimers[0]
    $timer.Fire()
    Check-AdminAsync 'Polling applied memanggil callback tanpa sleep' ($Global:AdminCallbackResult -eq $true -and $Global:AdminWaitTimers.Count -eq 0 -and $timer.Disposed)

    $Global:AdminStocks = @()
    $Global:AdminCallbackResult = $null
    Wait-AdminStockApplied -Check { param($s) $s.Ticker -eq 'MISSING' } -Callback { param($applied) $Global:AdminCallbackResult = $applied } -MaxTries 2
    $timer = $Global:AdminWaitTimers[0]
    $timer.Fire()
    $timer.Fire()
    Check-AdminAsync 'Polling timeout mengembalikan false' ($Global:AdminCallbackResult -eq $false -and $Global:AdminWaitTimers.Count -eq 0)

    $Global:AdminStocks = @([PSCustomObject]@{ Ticker = 'GONE' })
    $Global:AdminCallbackResult = $null
    Wait-AdminStockGone -Ticker 'GONE' -Callback { param($applied) $Global:AdminCallbackResult = $applied } -MaxTries 2
    $timer = $Global:AdminWaitTimers[0]
    $timer.Fire()
    $Global:AdminStocks = @()
    $timer.Fire()
    Check-AdminAsync 'Polling gone mendeteksi penghapusan saham' ($Global:AdminCallbackResult -eq $true -and $Global:AdminWaitTimers.Count -eq 0)

    $AdminStockReqPath = Join-Path $tempRoot 'stock_requests.json'
    [IO.File]::WriteAllText($AdminStockReqPath, '[]', [Text.UTF8Encoding]::new($false))
    $Global:AdminPendingStockRequests.Clear()
    $req = @{ Action = 'AddStock'; Ticker = 'QUEUE'; RequestedAt = '2026-01-01T00:00:00Z' }
    $held = [IO.File]::Open("$AdminStockReqPath.lock", [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
    try {
        $watch = [Diagnostics.Stopwatch]::StartNew()
        $accepted = Save-AdminStockRequest $req
        $watch.Stop()
        Check-AdminAsync 'Tulis request lock sibuk masuk antrean tanpa blocking' ($accepted -and $Global:AdminPendingStockRequests.Count -eq 1 -and $watch.Elapsed.TotalMilliseconds -lt 500)
        $null = Save-AdminStockRequest $req
        Check-AdminAsync 'Request duplikat tidak ditambah ke antrean' ($Global:AdminPendingStockRequests.Count -eq 1)
    } finally {
        $held.Dispose()
    }
    Process-AdminStockRequestQueue
    $items = @(Read-JsonSafe $AdminStockReqPath @())
    Check-AdminAsync 'Request tertunda ditulis setelah lock dilepas' ($Global:AdminPendingStockRequests.Count -eq 0 -and $items.Count -eq 1)
    Process-AdminStockRequestQueue
    $items = @(Read-JsonSafe $AdminStockReqPath @())
    Check-AdminAsync 'Retry tidak menggandakan request' ($items.Count -eq 1)
} finally {
    foreach ($timer in $Global:AdminWaitTimers) { try { $timer.Dispose() } catch { } }
    $Global:AdminWaitTimers.Clear()
    $Global:AdminPendingStockRequests.Clear()
    Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host ("ADMIN_ASYNC SMOKE RESULT: {0}/{1} PASS" -f $pass, ($pass + $fail))
if ($fail -gt 0) { exit 1 }
