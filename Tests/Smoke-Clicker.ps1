$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'Modules/Clicker.ps1')
$pass = 0
$fail = 0

function Check-Clicker($Name, $Condition) {
    if ($Condition) {
        $script:pass++
        Write-Host "PASS: $Name"
    } else {
        $script:fail++
        Write-Host "FAIL: $Name"
    }
}

function Near-ClickerValue([double]$Actual, [double]$Expected, [double]$Tolerance = 0.01) {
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

Check-Clicker 'Upgrade level 1 memakai base' (Near-ClickerValue (Get-ClickerUpgradeCost -Level 1 -Base 10 -Multiplier 1.15) 10)
Check-Clicker 'Upgrade level 2 memakai base x multiplier' (Near-ClickerValue (Get-ClickerUpgradeCost -Level 2 -Base 10 -Multiplier 1.15) 11.5)
Check-Clicker 'Upgrade level 77 sesuai default config' (Near-ClickerValue (Get-ClickerUpgradeCost -Level 77 -Base 10 -Multiplier 1.15) 410237.9817192228)
Check-Clicker 'Upgrade memakai nilai config khusus yang aman' (Near-ClickerValue (Get-ClickerUpgradeCost -Level 3 -Base 100 -Multiplier 1.1) 121)
Check-Clicker 'Multiplier berlebihan dibatasi ke default' (Near-ClickerValue (Get-ClickerUpgradeCost -Level 77 -Base 10 -Multiplier 2.15) 410237.9817192228)
Check-Clicker 'Auto rate memakai ClickerAutoPerLvl default' (Near-ClickerValue (Get-ClickerAutoRate -Level 77 -PerLevel 0.2) 15.4)
Check-Clicker 'Auto rate memakai nilai config khusus' (Near-ClickerValue (Get-ClickerAutoRate -Level 77 -PerLevel 0.5) 38.5)

$defaultConfigInfo = Get-ClickerConfigDiagnostic
Check-Clicker 'Diagnostik default tidak menandai override' (-not $defaultConfigInfo.IsOverride -and $defaultConfigInfo.Text -notlike '*OVERRIDE*')
$overrideConfigInfo = Get-ClickerConfigDiagnostic -Base 10 -Multiplier 1.1 -PerLevel 0.2
Check-Clicker 'Diagnostik menandai override dan nilai efektif' ($overrideConfigInfo.IsOverride -and -not $overrideConfigInfo.WasClamped -and $overrideConfigInfo.Text -like '*OVERRIDE work_config.json*' -and $overrideConfigInfo.Text -like '*1.1*')
$clampedConfigInfo = Get-ClickerConfigDiagnostic -Base 10 -Multiplier 2.15 -PerLevel 0.2
Check-Clicker 'Diagnostik menandai multiplier yang dibatasi' ($clampedConfigInfo.IsOverride -and $clampedConfigInfo.WasClamped -and $clampedConfigInfo.Text -like '*mul dibatasi ke 1.15*' -and $clampedConfigInfo.Text -like '*mul=1.15*')

$accumulated = 0.0
for ($i = 0; $i -lt 5; $i++) {
    $accumulated += Get-ClickerBatchGain -AutoRate 15.4 -Seconds 1.0 -Multiplier 2.0
}
Check-Clicker 'Lima akumulasi 1 detik sama dengan 5 detik' (Near-ClickerValue $accumulated 154)
Check-Clicker 'Auto rate nol tidak menambah saldo' ((Get-ClickerBatchGain -AutoRate 0 -Seconds 5 -Multiplier 2) -eq 0)

Invoke-Expression (Get-ClickerFunction (Join-Path $repoRoot 'Core/DashboardGUI.ps1') 'Flush-ClickerPendingGain')
$Global:GameState = [PSCustomObject]@{ Player = [PSCustomObject]@{ Money = 100.0 } }
$script:ClickerPendingGain = 25.0
$script:ClickerPendingSeconds = 5.0
$script:ledgerGain = 0.0
function Add-LedgerBuffered { param($Category, $Amount, $Detail) $script:ledgerGain += [double]$Amount }
Flush-ClickerPendingGain
Check-Clicker 'Flush menambahkan pending gain dan mereset akumulator' ($Global:GameState.Player.Money -eq 125 -and $script:ClickerPendingGain -eq 0 -and $script:ClickerPendingSeconds -eq 0 -and $script:ledgerGain -eq 25)

Invoke-Expression (Get-ClickerFunction (Join-Path $repoRoot 'Core/DashboardGUI.ps1') 'Load-StocksData')
$Global:StocksPath = 'unused-stocks.json'
$Global:StocksCache = $null
$Global:StocksCacheTime = [DateTime]::MinValue
$script:jsonReads = 0
function Read-JsonSafe { param($Path, $Default, $Validator) $script:jsonReads++; return @([PSCustomObject]@{ Ticker = 'SMOKE'; Price = 1.0 }) }
$null = Load-StocksData
$null = Load-StocksData
Check-Clicker 'Cache stocks.json menahan baca dalam 5 detik' ($script:jsonReads -eq 1)
$Global:StocksCacheTime = [DateTime]::Now.AddSeconds(-6)
$null = Load-StocksData
Check-Clicker 'Cache stocks.json dibaca ulang setelah 5 detik' ($script:jsonReads -eq 2)

$dashboardText = Get-Content -LiteralPath (Join-Path $repoRoot 'Core/DashboardGUI.ps1') -Raw
Check-Clicker 'Dashboard memakai helper rumus dan cache 5 detik' ($dashboardText.Contains('Get-ClickerUpgradeCost') -and $dashboardText.Contains('Get-ClickerAutoRate') -and $dashboardText.Contains('TotalMilliseconds -lt 5000'))
Check-Clicker 'Dashboard dan TUI menampilkan diagnostik konfigurasi' ($dashboardText.Contains('lblClickerConfig') -and (Get-Content -LiteralPath (Join-Path $repoRoot 'UI/Render.ps1') -Raw).Contains('Get-ClickerConfigDiagnostic'))

Invoke-Expression (Get-ClickerFunction (Join-Path $repoRoot 'UI/Input.ps1') 'Get-AutoClickerCost')
$Global:GameState = [PSCustomObject]@{ Sectors = [PSCustomObject]@{ Clicker = [PSCustomObject]@{ Level = 77 } } }
$Global:Config = @{ ClickerUpgradeBase = 10.0; ClickerUpgradeMul = 2.15; ClickerAutoPerLvl = 0.2 }
$tuiUpgradeCost = Get-AutoClickerCost
Check-Clicker 'TUI memakai batas multiplier yang sama' (Near-ClickerValue $tuiUpgradeCost 410237.9817192228)

Write-Host ("CLICKER SMOKE RESULT: {0}/{1} PASS" -f $pass, ($pass + $fail))
if ($fail -gt 0) { exit 1 }
