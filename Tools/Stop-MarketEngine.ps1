[CmdletBinding()]
param(
    [string]$RootPath = (Split-Path -Parent $PSScriptRoot),
    [ValidateRange(1, 300)][int]$TimeoutSec = 15
)

$script:StopMarketEngineRepoRoot = Split-Path -Parent $PSScriptRoot

function Get-StopMarketEngineProcess {
    param([int]$ProcessId)

    try {
        return Get-Process -Id $ProcessId -ErrorAction Stop
    } catch {
        if ($_.FullyQualifiedErrorId -like '*ProcessNotFound*' -or
            $_.FullyQualifiedErrorId -like 'NoProcessFoundForGivenId*') {
            return $null
        }
        throw
    }
}

function Test-StopMarketEngineProcessIdentity {
    param($Process, [int]$ProcessId, [long]$StartTimeTicks)

    if ($null -eq $Process) { return $false }
    if (@('powershell', 'pwsh') -notcontains [string]$Process.ProcessName) { return $false }
    return ($Process.Id -eq $ProcessId -and $Process.StartTime.Ticks -eq $StartTimeTicks)
}

function Invoke-StopMarketEngine {
    param(
        [string]$RootPath,
        [ValidateRange(1, 300)][int]$TimeoutSec
    )

    try {
        $modulePath = Join-Path $script:StopMarketEngineRepoRoot 'Modules\MarketEngineControl.ps1'
        if (-not (Test-Path -LiteralPath $modulePath -PathType Leaf)) {
            Write-Host ("ERROR: Modul kontrol tidak ditemukan: {0}" -f $modulePath)
            return 2
        }
        . $modulePath

        $dataDir = Join-Path $RootPath 'Data'
        $pidPath = Join-Path $dataDir 'market_engine.pid'
        $identity = Read-MarketEngineControlIdentity -Path $pidPath
        if ([string]::IsNullOrEmpty($identity)) {
            Write-Host 'ERROR: market_engine.pid tidak ditemukan atau tidak valid; verifikasi Manual diperlukan.'
            return 2
        }

        $parts = $identity -split '\|'
        $processId = 0
        $startTimeTicks = 0L
        if ($parts.Count -ne 2 -or
            -not [int]::TryParse($parts[0], [ref]$processId) -or
            -not [long]::TryParse($parts[1], [ref]$startTimeTicks)) {
            Write-Host 'ERROR: Identitas MarketEngine tidak valid.'
            return 2
        }

        $process = Get-StopMarketEngineProcess -ProcessId $processId
        if (-not (Test-StopMarketEngineProcessIdentity -Process $process -ProcessId $processId -StartTimeTicks $startTimeTicks)) {
            Write-Host ('ERROR: PID {0} tidak ditemukan atau StartTime tidak cocok; stop request tidak ditulis.' -f $processId)
            return 2
        }

        $stopPath = Get-MarketEngineStopRequestPath -DataDirectory $dataDir -ProcessId $processId -StartTimeTicks $startTimeTicks
        if ([string]::IsNullOrEmpty($stopPath)) {
            Write-Host 'ERROR: Path stop request tidak dapat dibuat.'
            return 2
        }
        if (-not (Write-MarketEngineControlFile -Path $stopPath -ProcessId $processId -StartTimeTicks $startTimeTicks)) {
            Write-Host 'ERROR: Stop request gagal ditulis; tidak ada tindakan paksa.'
            return 2
        }
        Write-Host ("STOP_REQUEST_SENT: PID {0}" -f $processId)

        $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSec)
        while ($true) {
            $current = Get-StopMarketEngineProcess -ProcessId $processId
            if (-not (Test-StopMarketEngineProcessIdentity -Process $current -ProcessId $processId -StartTimeTicks $startTimeTicks)) {
                break
            }
            if ([DateTime]::UtcNow -ge $deadline) {
                Write-Host ("STILL_RUNNING: PID {0}; timeout tanpa tindakan paksa." -f $processId)
                return 1
            }
            Start-Sleep -Milliseconds 200
        }

        $sidecarIdentity = Read-MarketEngineControlIdentity -Path $pidPath
        $stopIdentity = Read-MarketEngineControlIdentity -Path $stopPath
        if (($null -ne $sidecarIdentity -and $sidecarIdentity -cne $identity) -or
            ($null -ne $stopIdentity -and $stopIdentity -cne $identity)) {
            Write-Host 'REVIEW: Identity control berubah selama shutdown; file instance lain tidak dihapus.'
            return 1
        }

        if ($null -ne $stopIdentity) {
            $null = Clear-MarketEngineControlFile -Path $stopPath -ProcessId $processId -StartTimeTicks $startTimeTicks
        }
        if ($null -ne $sidecarIdentity) {
            $null = Clear-MarketEngineControlFile -Path $pidPath -ProcessId $processId -StartTimeTicks $startTimeTicks
        }

        $sidecarExists = Test-Path -LiteralPath $pidPath -ErrorAction Stop
        $stopExists = Test-Path -LiteralPath $stopPath -ErrorAction Stop
        if ($sidecarExists -or $stopExists) {
            Write-Host 'REVIEW: File control masih ada setelah proses berhenti; verifikasi Manual diperlukan.'
            return 1
        }

        Write-Host ("STOPPED_CLEAN: PID {0}; MarketEngine berhenti dan control file dibersihkan." -f $processId)
        return 0
    } catch {
        Write-Host ("ERROR: {0}" -f $_.Exception.Message)
        return 2
    }
}

if ($MyInvocation.InvocationName -ne '.') {
    exit (Invoke-StopMarketEngine -RootPath $RootPath -TimeoutSec $TimeoutSec)
}
