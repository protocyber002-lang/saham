$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$pass = 0
$fail = 0

function Check-SqliteSafety($Name, $Condition) {
    if ($Condition) {
        $script:pass++
        Write-Host "PASS: $Name"
    } else {
        $script:fail++
        Write-Host "FAIL: $Name"
    }
}

function Get-SqliteSafetyFunction([string]$FilePath, [string]$Name) {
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

Invoke-Expression (Get-SqliteSafetyFunction (Join-Path $repoRoot 'Core/DashboardGUI.ps1') 'Save-GameData')
$script:writeResult = $false
$script:mirrorCalls = 0
function Write-JsonSafe { param($Path, $Object, [int]$Depth) return $script:writeResult }
function Mirror-SeProfile { param($Profile, $Money, $Holdings) $script:mirrorCalls++ }
$Global:GameState = [PSCustomObject]@{
    Meta = [PSCustomObject]@{ LastSaveUtc = '' }
    Player = [PSCustomObject]@{ Money = 100.0 }
    Portfolio = @{}
}
$Global:ProfilePath = 'unused-profile.json'
$Global:ActiveProfileName = 'smoke'
$result = Save-GameData
Check-SqliteSafety 'JSON gagal tidak memanggil mirror profil' (-not $result -and $script:mirrorCalls -eq 0)
$script:writeResult = $true
$result = Save-GameData
Check-SqliteSafety 'JSON berhasil baru memanggil mirror profil' ($result -and $script:mirrorCalls -eq 1)

Invoke-Expression (Get-SqliteSafetyFunction (Join-Path $repoRoot 'Core/MarketEngine.ps1') 'Save-MarketData')
$script:savedObject = $null
function Write-JsonSafe { param($Path, $Object, [int]$Depth) $script:savedObject = $Object; return $true }
function Write-Log { param($Message) }
$Global:StockDataPath = 'unused-stocks.json'
$stock = @{
    Ticker = 'SMOKE'
    History = @(@{ Time = [DateTime]::UtcNow; O = 1.0; H = 2.0; L = 0.5; C = 1.5; Price = 1.5 })
}
$stocks = @($stock)
$result = Save-MarketData $stocks
$saved = $script:savedObject
if ($saved -isnot [System.Array]) { $saved = @($saved) }
Check-SqliteSafety 'Save-MarketData mempertahankan History' ($result -and $saved.Count -eq 1 -and @($saved[0].History).Count -eq 1)
Check-SqliteSafety 'Save-MarketData menormalkan Time menjadi string' ($saved[0].History[0].Time -is [string])

Invoke-Expression (Get-SqliteSafetyFunction (Join-Path $repoRoot 'Core/ReloadGUI.ps1') 'Test-ReloadProcessTarget')
Invoke-Expression (Get-SqliteSafetyFunction (Join-Path $repoRoot 'Core/ReloadGUI.ps1') 'Stop-InstancesForce')
$script:processAlive = $true
$script:stopCalls = 0
$script:expectedTicks = [DateTime]::UtcNow.Ticks
function Get-Process {
    param($Id, $ErrorAction)
    if (-not $script:processAlive -or [int]$Id -ne 4242) { return $null }
    return [PSCustomObject]@{
        Id = 4242
        ProcessName = 'powershell'
        StartTime = [DateTime]::new($script:expectedTicks)
    }
}
function Get-CimInstance {
    param($ClassName, $Filter, $ErrorAction)
    return [PSCustomObject]@{ CommandLine = 'powershell.exe -File D:\game\Core\MarketEngine.ps1' }
}
function Get-InstancesFor { param($Key, $ScriptRel) return @([PSCustomObject]@{ ProcessId = 4242 }) }
function Write-ReloadLog { param($Message) }
function Stop-Process {
    param($Id, [switch]$Force, $ErrorAction)
    $script:stopCalls++
    $script:processAlive = $false
}
$script:ReloadInstanceStartTimes = @{ 4242 = $script:expectedTicks }
$result = Stop-InstancesForce 'Other' 'Core\MarketEngine.ps1'
Check-SqliteSafety 'force-stop dengan identitas lengkap diizinkan' ($result -and $script:stopCalls -eq 1)

$script:processAlive = $true
$script:stopCalls = 0
$script:ReloadInstanceStartTimes = @{ 4242 = ($script:expectedTicks - 1) }
$result = Stop-InstancesForce 'Other' 'Core\MarketEngine.ps1'
Check-SqliteSafety 'force-stop dengan StartTime berbeda dibatalkan' (-not $result -and $script:stopCalls -eq 0)

function Read-MarketEngineControlIdentity { param($Path) return "4242|$($script:expectedTicks - 1)" }
function ConvertTo-MarketEngineInstanceIdentity {
    param($ProcessId, [long]$StartTimeTicks)
    return "$ProcessId|$StartTimeTicks"
}
$Global:MePidPath = 'unused-market-engine.pid'
$script:processAlive = $true
$script:stopCalls = 0
$script:ReloadInstanceStartTimes = @{ 4242 = $script:expectedTicks }
$result = Stop-InstancesForce 'MarketEngine' 'Core\MarketEngine.ps1'
Check-SqliteSafety 'sidecar MarketEngine berbeda membatalkan force-stop' (-not $result -and $script:stopCalls -eq 0)

Write-Host ("SQLITE_SAFETY SMOKE RESULT: {0}/{1} PASS" -f $pass, ($pass + $fail))
if ($fail -gt 0) { exit 1 }
