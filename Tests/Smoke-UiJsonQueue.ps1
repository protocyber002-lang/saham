$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'Modules/Storage.ps1')
. (Join-Path $repoRoot 'Modules/UiJsonQueue.ps1')
$tempRoot = Join-Path ([IO.Path]::GetTempPath()) ('saham-ui-json-' + [Guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $tempRoot -Force
$pass = 0
$fail = 0

function Check-UiJson($Name, $Condition) {
    if ($Condition) {
        $script:pass++
        Write-Host "PASS: $Name"
    } else {
        $script:fail++
        Write-Host "FAIL: $Name"
    }
}

function Reset-UiJsonTest {
    Clear-UiJsonQueue
    $Global:UiJsonLockContexts.Clear()
    $Global:TestOperationRuns = 0
    $Global:TestNestedRuns = 0
}

try {
    Reset-UiJsonTest
    $lockPath = Join-Path $tempRoot 'deferred.json.lock'
    $held = [IO.File]::Open($lockPath, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
    try {
        $watch = [Diagnostics.Stopwatch]::StartNew()
        $result = Invoke-UiJsonOperation -Key 'deferred' -LockPaths @($lockPath) -Operation { $Global:TestOperationRuns++ }
        $watch.Stop()
        Check-UiJson 'Lock sibuk mengembalikan Pending tanpa menunggu' ($result.Status -eq 'Pending' -and $watch.Elapsed.TotalMilliseconds -lt 500)
        Check-UiJson 'Operasi tidak dieksekusi parsial saat lock sibuk' ($Global:TestOperationRuns -eq 0 -and $Global:UiJsonOperations.Count -eq 1)
        $null = Invoke-UiJsonOperation -Key 'deferred' -LockPaths @($lockPath) -Operation { $Global:TestOperationRuns++ }
        Check-UiJson 'Key yang sama tidak membuat antrean duplikat' ($Global:UiJsonOperations.Count -eq 1)
    } finally {
        $held.Dispose()
    }
    Process-UiJsonQueue
    Check-UiJson 'Operasi tertunda dijalankan setelah lock dilepas' ($Global:TestOperationRuns -eq 1 -and $Global:UiJsonOperations.Count -eq 0)

    Reset-UiJsonTest
    $reentrantPath = Join-Path $tempRoot 'reentrant.json.lock'
    $Global:TestReentrantPath = $reentrantPath
    $result = Invoke-UiJsonOperation -Key 'reentrant' -LockPaths @($reentrantPath) -Operation {
        $nested = Invoke-WithFileLock -Path $Global:TestReentrantPath -TimeoutMs 100 -ScriptBlock { $Global:TestNestedRuns++ }
        return $nested
    }.GetNewClosure()
    Check-UiJson 'Lock yang sama dapat dipakai ulang tanpa deadlock' ($result.Status -eq 'Completed' -and $Global:TestNestedRuns -eq 1 -and $Global:UiJsonLockContexts.Count -eq 0)

    Reset-UiJsonTest
    $jsonPath = Join-Path $tempRoot 'reentrant.json'
    $Global:TestJsonPath = $jsonPath
    $result = Invoke-UiJsonOperation -Key 'reentrant-write' -LockPaths @("$jsonPath.lock") -Operation {
        Write-JsonSafe -Path $Global:TestJsonPath -Object @{ Value = 3 } -Depth 5
    }.GetNewClosure()
    $written = Read-JsonSafe $jsonPath $null
    Check-UiJson 'Write JSON memakai konteks lock tanpa wait tambahan' ($result.Status -eq 'Completed' -and [bool]$result.Result -and $written.Value -eq 3)

    Reset-UiJsonTest
    $firstLock = Join-Path $tempRoot 'first.json.lock'
    $secondLock = Join-Path $tempRoot 'second.json.lock'
    $heldSecond = [IO.File]::Open($secondLock, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
    try {
        $result = Invoke-UiJsonOperation -Key 'multiple' -LockPaths @($firstLock, $secondLock) -Operation { $Global:TestOperationRuns++ }
        $probe = $null
        try { $probe = [IO.File]::Open($firstLock, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None) } catch { }
        Check-UiJson 'Lock pertama dilepaskan bila lock kedua sibuk' ($result.Status -eq 'Pending' -and $null -ne $probe)
        if ($null -ne $probe) { $probe.Dispose() }
    } finally {
        $heldSecond.Dispose()
    }
    Process-UiJsonQueue
    Check-UiJson 'Operasi multi-lock tetap dijalankan setelah semua lock tersedia' ($Global:TestOperationRuns -eq 1 -and $Global:UiJsonLockContexts.Count -eq 0)

    Reset-UiJsonTest
    $writePath = Join-Path $tempRoot 'nonblocking.json'
    [IO.File]::WriteAllText($writePath, '{"Value":1}', (New-Object Text.UTF8Encoding($false)))
    $heldWrite = [IO.File]::Open("$writePath.lock", [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
    try {
        $watch = [Diagnostics.Stopwatch]::StartNew()
        $ok = Write-JsonSafe -Path $writePath -Object @{ Value = 2 } -Depth 5 -NonBlocking
        $watch.Stop()
        $raw = [IO.File]::ReadAllText($writePath)
        Check-UiJson 'Write non-blocking gagal cepat dan tidak mengubah JSON' (-not $ok -and $watch.Elapsed.TotalMilliseconds -lt 500 -and $raw -eq '{"Value":1}')
    } finally {
        $heldWrite.Dispose()
    }
    $ok = Write-JsonSafe -Path $writePath -Object @{ Value = 2 } -Depth 5 -NonBlocking
    $written = Read-JsonSafe $writePath $null
    Check-UiJson 'Write non-blocking berhasil setelah lock dilepas' ($ok -and $written.Value -eq 2)

    Reset-UiJsonTest
    $Global:TestOperationRuns = 0
    $result = Invoke-UiJsonOperation -Key 'retry-false' -Operation {
        $Global:TestOperationRuns++
        if ($Global:TestOperationRuns -eq 1) { return $false }
        return $true
    } -RetryOnFalse
    Check-UiJson 'Hasil false masuk antrean retry tanpa blocking' ($result.Status -eq 'Completed' -and -not [bool]$result.Result -and $Global:UiJsonOperations.Count -eq 1)
    Process-UiJsonQueue
    Check-UiJson 'Retry berhasil menghapus item setelah hasil true' ($Global:TestOperationRuns -eq 2 -and $Global:UiJsonOperations.Count -eq 0)

    Reset-UiJsonTest
    $failurePath = Join-Path $tempRoot 'failure.json.lock'
    $result = Invoke-UiJsonOperation -Key 'failure' -LockPaths @($failurePath) -Operation { throw 'smoke failure' }
    Check-UiJson 'Exception operasi dilepaskan dan konteks dibersihkan' ($result.Status -eq 'Failed' -and $Global:UiJsonLockContexts.Count -eq 0)
} finally {
    Clear-UiJsonQueue
    $Global:UiJsonLockContexts.Clear()
    Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host ("UI_JSON_QUEUE SMOKE RESULT: {0}/{1} PASS" -f $pass, ($pass + $fail))
if ($fail -gt 0) { exit 1 }
