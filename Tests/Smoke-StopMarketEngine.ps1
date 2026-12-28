$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'Modules\MarketEngineControl.ps1')
. (Join-Path $repoRoot 'Tools\Stop-MarketEngine.ps1')
$tempRoot = Join-Path ([IO.Path]::GetTempPath()) ("stop-market-engine-" + [Guid]::NewGuid().ToString('N'))
$toolPath = Join-Path $repoRoot 'Tools\Stop-MarketEngine.ps1'
$powerShellPath = (Get-Process -Id $PID).Path
$passed = 0
$total = 0
$script:FakeProcess = $null
$script:FakeSidecarPath = $null
$script:FakeStopPath = $null
$script:FakeExitOnRequest = $false
$script:FakeReplaceIdentityOnPoll = $false
$script:FakePollCount = 0
$script:FakeOtherId = 0
$script:FakeOtherTicks = 0L

function Assert-StopToolSmoke([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}

function Pass-StopToolSmoke([string]$Message) {
    $script:passed++
    Write-Host ("PASS: {0}" -f $Message)
}

function Set-StopToolFake {
    param($Process, [string]$SidecarPath, [string]$StopPath, [bool]$ExitOnRequest, [bool]$ReplaceIdentity)

    $script:FakeProcess = $Process
    $script:FakeSidecarPath = $SidecarPath
    $script:FakeStopPath = $StopPath
    $script:FakeExitOnRequest = $ExitOnRequest
    $script:FakeReplaceIdentityOnPoll = $ReplaceIdentity
    $script:FakePollCount = 0
}

function Get-StopMarketEngineProcess {
    param([int]$ProcessId)

    $script:FakePollCount++
    if ($script:FakePollCount -gt 1) {
        if ($script:FakeReplaceIdentityOnPoll) {
            $script:FakeReplaceIdentityOnPoll = $false
            $null = Write-MarketEngineControlFile -Path $script:FakeSidecarPath -ProcessId $script:FakeOtherId -StartTimeTicks $script:FakeOtherTicks
        }
        if ($script:FakeExitOnRequest -and (Test-Path -LiteralPath $script:FakeStopPath)) { return $null }
    }
    return $script:FakeProcess
}

try {
    $null = New-Item -ItemType Directory -Path $tempRoot -Force
    $missingRoot = Join-Path $tempRoot 'missing'
    $null = New-Item -ItemType Directory -Path $missingRoot -Force
    $stdoutPath = Join-Path $tempRoot 'missing.stdout.txt'
    $stderrPath = Join-Path $tempRoot 'missing.stderr.txt'
    $arguments = '-NoLogo -NoProfile -File "{0}" -RootPath "{1}" -TimeoutSec 1' -f $toolPath, $missingRoot
    $missingProcess = Start-Process -FilePath $powerShellPath -ArgumentList $arguments -Wait -PassThru -NoNewWindow -RedirectStandardOutput $stdoutPath -RedirectStandardError $stderrPath
    Assert-StopToolSmoke ($missingProcess.ExitCode -eq 2) ("Missing Data harus exit=2, aktual=" + $missingProcess.ExitCode)
    Assert-StopToolSmoke (-not (Test-Path (Join-Path $missingRoot 'Data\game.db'))) 'Tool membuat game.db saat Data missing'
    $total++
    Pass-StopToolSmoke 'Eksekusi -File missing Data exit 2 dan tanpa game.db'

    $invalidRoot = Join-Path $tempRoot 'invalid'
    $invalidData = Join-Path $invalidRoot 'Data'
    $null = New-Item -ItemType Directory -Path $invalidData -Force
    $invalidProcess = [PSCustomObject]@{ Id = 54321; ProcessName = 'powershell'; StartTime = [DateTime]::UtcNow }
    $invalidTicks = $invalidProcess.StartTime.Ticks
    $invalidIdentity = ConvertTo-MarketEngineInstanceIdentity -ProcessId $invalidProcess.Id -StartTimeTicks ($invalidTicks + 1)
    $invalidSidecar = Join-Path $invalidData 'market_engine.pid'
    $invalidParts = $invalidIdentity -split '\|'
    $null = Write-MarketEngineControlFile -Path $invalidSidecar -ProcessId ([int]$invalidParts[0]) -StartTimeTicks ([long]$invalidParts[1])
    $invalidStopPath = Get-MarketEngineStopRequestPath -DataDirectory $invalidData -ProcessId $invalidProcess.Id -StartTimeTicks $invalidTicks
    Set-StopToolFake $invalidProcess $invalidSidecar $invalidStopPath $false $false
    $invalidCode = Invoke-StopMarketEngine -RootPath $invalidRoot -TimeoutSec 1
    Assert-StopToolSmoke ($invalidCode -eq 2) 'Identity StartTime tidak cocok harus exit=2'
    Assert-StopToolSmoke (-not (Test-Path -LiteralPath $invalidStopPath)) 'Stop request ditulis untuk identity yang tidak cocok'
    $total++
    Pass-StopToolSmoke 'StartTime tidak cocok ditolak tanpa stop request'

    $successRoot = Join-Path $tempRoot 'success'
    $successData = Join-Path $successRoot 'Data'
    $null = New-Item -ItemType Directory -Path $successData -Force
    $successProcess = [PSCustomObject]@{ Id = 54322; ProcessName = 'pwsh'; StartTime = [DateTime]::UtcNow }
    $successTicks = $successProcess.StartTime.Ticks
    $successSidecar = Join-Path $successData 'market_engine.pid'
    $successStopPath = Get-MarketEngineStopRequestPath -DataDirectory $successData -ProcessId $successProcess.Id -StartTimeTicks $successTicks
    $null = Write-MarketEngineControlFile -Path $successSidecar -ProcessId $successProcess.Id -StartTimeTicks $successTicks
    Set-StopToolFake $successProcess $successSidecar $successStopPath $true $false
    $successCode = Invoke-StopMarketEngine -RootPath $successRoot -TimeoutSec 2
    Assert-StopToolSmoke ($successCode -eq 0) ("Shutdown sukses harus exit=0, aktual=" + $successCode)
    Assert-StopToolSmoke ((-not (Test-Path -LiteralPath $successSidecar)) -and (-not (Test-Path -LiteralPath $successStopPath))) 'Control file sukses tidak dibersihkan'
    $total++
    Pass-StopToolSmoke 'Identity cocok exit 0 dan control file dibersihkan'

    $timeoutRoot = Join-Path $tempRoot 'timeout'
    $timeoutData = Join-Path $timeoutRoot 'Data'
    $null = New-Item -ItemType Directory -Path $timeoutData -Force
    $timeoutProcess = [PSCustomObject]@{ Id = 54323; ProcessName = 'powershell'; StartTime = [DateTime]::UtcNow }
    $timeoutTicks = $timeoutProcess.StartTime.Ticks
    $timeoutSidecar = Join-Path $timeoutData 'market_engine.pid'
    $timeoutStopPath = Get-MarketEngineStopRequestPath -DataDirectory $timeoutData -ProcessId $timeoutProcess.Id -StartTimeTicks $timeoutTicks
    $null = Write-MarketEngineControlFile -Path $timeoutSidecar -ProcessId $timeoutProcess.Id -StartTimeTicks $timeoutTicks
    Set-StopToolFake $timeoutProcess $timeoutSidecar $timeoutStopPath $false $false
    $timeoutCode = Invoke-StopMarketEngine -RootPath $timeoutRoot -TimeoutSec 1
    Assert-StopToolSmoke ($timeoutCode -eq 1) 'Proses yang tetap hidup harus exit=1'
    Assert-StopToolSmoke ((Test-Path -LiteralPath $timeoutSidecar) -and (Test-Path -LiteralPath $timeoutStopPath)) 'Timeout menghapus control file'
    $script:FakeExitOnRequest = $true
    $script:FakePollCount = 0
    $retryCode = Invoke-StopMarketEngine -RootPath $timeoutRoot -TimeoutSec 2
    Assert-StopToolSmoke ($retryCode -eq 0) 'Retry setelah proses berhenti harus exit=0'
    $total++
    Pass-StopToolSmoke 'Timeout exit 1 dan retry sukses exit 0'

    $changedRoot = Join-Path $tempRoot 'changed'
    $changedData = Join-Path $changedRoot 'Data'
    $null = New-Item -ItemType Directory -Path $changedData -Force
    $changedProcess = [PSCustomObject]@{ Id = 54324; ProcessName = 'powershell'; StartTime = [DateTime]::UtcNow }
    $changedTicks = $changedProcess.StartTime.Ticks
    $changedSidecar = Join-Path $changedData 'market_engine.pid'
    $changedStopPath = Get-MarketEngineStopRequestPath -DataDirectory $changedData -ProcessId $changedProcess.Id -StartTimeTicks $changedTicks
    $null = Write-MarketEngineControlFile -Path $changedSidecar -ProcessId $changedProcess.Id -StartTimeTicks $changedTicks
    $script:FakeOtherId = 54999
    $script:FakeOtherTicks = $changedTicks + 100L
    Set-StopToolFake $changedProcess $changedSidecar $changedStopPath $true $true
    $changedCode = Invoke-StopMarketEngine -RootPath $changedRoot -TimeoutSec 2
    $changedIdentity = Read-MarketEngineControlIdentity -Path $changedSidecar
    Assert-StopToolSmoke ($changedCode -eq 1) 'Identity berubah saat cleanup harus exit=1'
    Assert-StopToolSmoke ($changedIdentity -eq (ConvertTo-MarketEngineInstanceIdentity -ProcessId $script:FakeOtherId -StartTimeTicks $script:FakeOtherTicks)) 'File instance baru dihapus'
    $total++
    Pass-StopToolSmoke 'Identity baru saat cleanup dipertahankan dan ditandai REVIEW'

    Write-Host ("STOP_MARKET_ENGINE SMOKE RESULT: {0}/{1} PASS" -f $passed, $total)
} finally {
    Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
}
