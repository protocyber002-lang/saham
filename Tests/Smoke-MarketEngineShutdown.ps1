$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'Modules\MarketEngineControl.ps1')
$tempRoot = Join-Path ([IO.Path]::GetTempPath()) ("market-engine-shutdown-" + [Guid]::NewGuid().ToString('N'))
$passed = 0
$total = 0
$runspace = $null
$powerShell = $null
$runspaceHandle = $null

function Assert-ShutdownSmoke([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}

function Pass-ShutdownSmoke([string]$Message) {
    $script:passed++
    Write-Host ("PASS: {0}" -f $Message)
}

try {
    $null = New-Item -ItemType Directory -Path $tempRoot -Force
    $pidA = 41001
    $ticksA = 123456789L
    $pidB = 41002
    $ticksB = 987654321L
    $pathA = Get-MarketEngineStopRequestPath -DataDirectory $tempRoot -ProcessId $pidA -StartTimeTicks $ticksA
    $pathB = Get-MarketEngineStopRequestPath -DataDirectory $tempRoot -ProcessId $pidB -StartTimeTicks $ticksB

    Assert-ShutdownSmoke ($null -ne $pathA -and $pathA -ne $pathB) 'Path stop request tidak unik per identity'
    $total++
    Pass-ShutdownSmoke 'Path stop request unik per identity'

    $written = Write-MarketEngineControlFile -Path $pathA -ProcessId $pidA -StartTimeTicks $ticksA
    $identityA = Read-MarketEngineControlIdentity -Path $pathA
    Assert-ShutdownSmoke ($written -and $identityA -eq "$pidA|$ticksA") 'Tulis identitas pertama gagal'
    Assert-ShutdownSmoke (Test-MarketEngineStopRequested -Path $pathA -ProcessId $pidA -StartTimeTicks $ticksA) 'Identity matching tidak terdeteksi'
    $total++
    Pass-ShutdownSmoke 'Identity matching terdeteksi'

    [IO.File]::WriteAllText($pathA, 'stale')
    $written = Write-MarketEngineControlFile -Path $pathA -ProcessId $pidA -StartTimeTicks $ticksA
    Assert-ShutdownSmoke ($written -and [IO.File]::ReadAllText($pathA) -eq "$pidA|$ticksA") 'Replace atomik tidak menulis identitas baru'
    $leftovers = @(Get-ChildItem -LiteralPath $tempRoot -Filter '*.tmp' -ErrorAction SilentlyContinue)
    $leftovers += @(Get-ChildItem -LiteralPath $tempRoot -Filter '*.bak' -ErrorAction SilentlyContinue)
    Assert-ShutdownSmoke ($leftovers.Count -eq 0) 'File temporary/backup tertinggal'
    $total++
    Pass-ShutdownSmoke 'Tulis atomik mengganti isi tanpa file sisa'

    $writtenB = Write-MarketEngineControlFile -Path $pathB -ProcessId $pidB -StartTimeTicks $ticksB
    Assert-ShutdownSmoke ($writtenB -and -not (Test-MarketEngineStopRequested -Path $pathB -ProcessId $pidA -StartTimeTicks $ticksA)) 'Stale identity dapat menghentikan instance baru'
    $total++
    Pass-ShutdownSmoke 'Stale identity tidak menghentikan instance baru'

    $wrongClear = Clear-MarketEngineControlFile -Path $pathB -ProcessId $pidA -StartTimeTicks $ticksA
    Assert-ShutdownSmoke (-not $wrongClear -and (Test-Path -LiteralPath $pathB)) 'Cleanup salah identity menghapus file instance lain'
    $rightClear = Clear-MarketEngineControlFile -Path $pathB -ProcessId $pidB -StartTimeTicks $ticksB
    Assert-ShutdownSmoke ($rightClear -and -not (Test-Path -LiteralPath $pathB)) 'Cleanup identity benar tidak menghapus file'
    $total++
    Pass-ShutdownSmoke 'Cleanup kondisional melindungi file instance lain'

    $pidSidecar = Join-Path $tempRoot 'market_engine.pid'
    $null = Write-MarketEngineControlFile -Path $pidSidecar -ProcessId $pidA -StartTimeTicks $ticksA
    $null = Clear-MarketEngineControlFile -Path $pidSidecar -ProcessId $pidB -StartTimeTicks $ticksB
    Assert-ShutdownSmoke (Test-Path -LiteralPath $pidSidecar) 'Sidecar instance lain terhapus'
    $null = Clear-MarketEngineControlFile -Path $pidSidecar -ProcessId $pidA -StartTimeTicks $ticksA
    Assert-ShutdownSmoke (-not (Test-Path -LiteralPath $pidSidecar)) 'Sidecar identity benar tidak dibersihkan'
    $total++
    Pass-ShutdownSmoke 'Sidecar dibersihkan hanya untuk identity yang cocok'

    $invalidPath = Join-Path $tempRoot 'invalid.stop'
    [IO.File]::WriteAllText($invalidPath, 'tidak-valid')
    Assert-ShutdownSmoke (-not (Test-MarketEngineStopRequested -Path $invalidPath -ProcessId $pidA -StartTimeTicks $ticksA)) 'Isi invalid diterima sebagai stop request'
    Assert-ShutdownSmoke (-not (Clear-MarketEngineControlFile -Path $invalidPath -ProcessId $pidA -StartTimeTicks $ticksA) -and (Test-Path -LiteralPath $invalidPath)) 'File invalid dihapus otomatis'
    $total++
    Pass-ShutdownSmoke 'Kontrol file invalid ditolak tanpa penghapusan'

    $currentTicks = (Get-Process -Id $PID).StartTime.Ticks
    $hiddenPath = Get-MarketEngineStopRequestPath -DataDirectory $tempRoot -ProcessId $PID -StartTimeTicks $currentTicks
    $runspace = [runspacefactory]::CreateRunspace()
    $runspace.Open()
    $powerShell = [powershell]::Create()
    $powerShell.Runspace = $runspace
    $loopScript = 'param($ModulePath, $StopPath, $StartTicks) . $ModulePath; while ($true) { if (Test-MarketEngineStopRequested -Path $StopPath -ProcessId $PID -StartTimeTicks $StartTicks) { break }; Start-Sleep -Milliseconds 50 }'
    $null = $powerShell.AddScript($loopScript).AddArgument((Join-Path $repoRoot 'Modules\MarketEngineControl.ps1')).AddArgument($hiddenPath).AddArgument($currentTicks)
    $runspaceHandle = $powerShell.BeginInvoke()
    Start-Sleep -Milliseconds 200
    Assert-ShutdownSmoke (-not $runspaceHandle.IsCompleted) 'Loop hidden berhenti sebelum stop request'
    $null = Write-MarketEngineControlFile -Path $hiddenPath -ProcessId $PID -StartTimeTicks $currentTicks
    Assert-ShutdownSmoke ($runspaceHandle.AsyncWaitHandle.WaitOne(5000)) 'Stop request tidak menghentikan loop hidden dalam 5 detik'
    $null = $powerShell.EndInvoke($runspaceHandle)
    $total++
    Pass-ShutdownSmoke 'Loop hidden berhenti melalui stop file tanpa console'

    Write-Host ("MARKET_ENGINE_SHUTDOWN SMOKE RESULT: {0}/{1} PASS" -f $passed, $total)
} finally {
    if ($null -ne $powerShell -and $null -ne $runspaceHandle -and $runspaceHandle.IsCompleted) {
        try { $null = $powerShell.EndInvoke($runspaceHandle) } catch {}
    }
    if ($null -ne $powerShell) { try { $powerShell.Dispose() } catch {} }
    if ($null -ne $runspace) {
        try { $runspace.Close() } catch {}
        try { $runspace.Dispose() } catch {}
    }
    Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
}
