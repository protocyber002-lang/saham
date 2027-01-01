# Strict-mode-safe: baca existence lewat Get-Variable (bukan $Global:... langsung)
# agar aman saat file ini di-dot-source ke script ber-StrictMode 2.0.
if ($null -eq (Get-Variable -Name 'UiJsonLockContexts' -Scope Global -ErrorAction SilentlyContinue)) { $Global:UiJsonLockContexts = @{} }
if ($null -eq (Get-Variable -Name 'UiJsonOperations' -Scope Global -ErrorAction SilentlyContinue)) { $Global:UiJsonOperations = New-Object System.Collections.Generic.List[object] }
if ($null -eq (Get-Variable -Name 'UiJsonOperationKeys' -Scope Global -ErrorAction SilentlyContinue)) { $Global:UiJsonOperationKeys = @{} }

function Enter-UiJsonLocks {
    param([string[]]$Paths, [switch]$Blocking, [int]$TimeoutMs = 3000)

    $owned = @{}
    $fullPaths = @()
    foreach ($path in @($Paths)) {
        if ([string]::IsNullOrWhiteSpace([string]$path)) { continue }
        $fullPath = [System.IO.Path]::GetFullPath([string]$path)
        if ($fullPaths -notcontains $fullPath) { $fullPaths += $fullPath }
    }
    $fullPaths = @($fullPaths | Sort-Object)
    $deadline = [DateTime]::UtcNow.AddMilliseconds($TimeoutMs)

    foreach ($fullPath in $fullPaths) {
        if ($null -ne (Get-UiJsonLockContext -Path $fullPath)) { continue }
        $stream = $null
        while ($true) {
            try {
                $stream = [System.IO.File]::Open($fullPath, [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
                break
            } catch {
                if (-not $Blocking -or [DateTime]::UtcNow -ge $deadline) {
                    Exit-UiJsonLocks $owned
                    return $null
                }
                Start-Sleep -Milliseconds 50
            }
        }
        $context = [PSCustomObject]@{
            Path = $fullPath
            Stream = $stream
            ThreadId = [System.Threading.Thread]::CurrentThread.ManagedThreadId
        }
        $Global:UiJsonLockContexts[$fullPath] = $context
        $owned[$fullPath] = $context
    }
    return $owned
}

function Exit-UiJsonLocks($Owned) {
    if ($null -eq $Owned) { return }
    foreach ($path in @($Owned.Keys)) {
        $context = $Owned[$path]
        if ($Global:UiJsonLockContexts.ContainsKey($path) -and [object]::ReferenceEquals($Global:UiJsonLockContexts[$path], $context)) {
            $null = $Global:UiJsonLockContexts.Remove($path)
        }
        try { $context.Stream.Dispose() } catch { }
    }
}

function Enqueue-UiJsonOperation {
    param([string]$Key, [string[]]$LockPaths, [scriptblock]$Operation, [scriptblock]$Callback, [switch]$RetryOnFalse)

    if ($Key -ne '' -and $Global:UiJsonOperationKeys.ContainsKey($Key)) { return }
    $item = [PSCustomObject]@{
        Key = $Key
        LockPaths = [string[]]$LockPaths
        Operation = $Operation
        Callback = $Callback
        RetryOnFalse = [bool]$RetryOnFalse
    }
    $null = $Global:UiJsonOperations.Add($item)
    if ($Key -ne '') { $Global:UiJsonOperationKeys[$Key] = $true }
}

function Remove-UiJsonOperation([string]$Key) {
    for ($i = $Global:UiJsonOperations.Count - 1; $i -ge 0; $i--) {
        if ($Global:UiJsonOperations[$i].Key -eq $Key) { $Global:UiJsonOperations.RemoveAt($i) }
    }
    if ($Key -ne '') { $null = $Global:UiJsonOperationKeys.Remove($Key) }
}

function Invoke-UiJsonOperation {
    param(
        [string]$Key = '',
        [string[]]$LockPaths = @(),
        [scriptblock]$Operation,
        [scriptblock]$Callback,
        [switch]$Blocking,
        [switch]$RetryOnFalse
    )

    if ($Key -ne '' -and $Global:UiJsonOperationKeys.ContainsKey($Key)) {
        if (-not $Blocking) { return [PSCustomObject]@{ Status = 'Pending'; Result = $null } }
        Remove-UiJsonOperation $Key
    }

    try { $owned = Enter-UiJsonLocks -Paths $LockPaths -Blocking:$Blocking } catch {
        return [PSCustomObject]@{ Status = 'Failed'; Result = $_.Exception.Message }
    }
    if ($null -eq $owned) {
        if (-not $Blocking) { Enqueue-UiJsonOperation -Key $Key -LockPaths $LockPaths -Operation $Operation -Callback $Callback -RetryOnFalse:$RetryOnFalse }
        return [PSCustomObject]@{ Status = 'Pending'; Result = $null }
    }

    $status = 'Completed'
    $result = $null
    try {
        try {
            $result = & $Operation
        } catch {
            $status = 'Failed'
            $result = $_.Exception.Message
        }
    } finally {
        Exit-UiJsonLocks $owned
    }
    if ($RetryOnFalse -and -not $Blocking -and $status -eq 'Completed' -and -not [bool]$result) {
        Enqueue-UiJsonOperation -Key $Key -LockPaths $LockPaths -Operation $Operation -Callback $Callback -RetryOnFalse
    }
    if ($status -eq 'Completed' -and $null -ne $Callback) {
        try { & $Callback $result } catch { }
    }
    return [PSCustomObject]@{ Status = $status; Result = $result }
}

function Process-UiJsonQueue {
    if ($Global:UiJsonOperations.Count -eq 0) { return }
    $item = $Global:UiJsonOperations[0]
    $Global:UiJsonOperations.RemoveAt(0)
    if ($item.Key -ne '') { $null = $Global:UiJsonOperationKeys.Remove($item.Key) }
    $null = Invoke-UiJsonOperation -Key $item.Key -LockPaths $item.LockPaths -Operation $item.Operation -Callback $item.Callback -RetryOnFalse:$item.RetryOnFalse
}

function Clear-UiJsonQueue {
    $Global:UiJsonOperations.Clear()
    $Global:UiJsonOperationKeys.Clear()
}
