# Storage.ps1 - Fondasi I/O JSON aman utk semua file data (Fase A)
# Pola: tulis atomik (.tmp + replace) + retry, baca dgn fallback .bak,
# kunci file singkat utk read-modify-write antar-proses.

function Write-JsonSafe {
    param([string]$Path, $Object, [int]$Depth = 5, [switch]$LockHeld)

    if (-not $LockHeld) {
        $jsonPath = $Path
        $jsonObject = $Object
        $jsonDepth = $Depth
        $writeLocked = {
            Write-JsonSafe -Path $jsonPath -Object $jsonObject -Depth $jsonDepth -LockHeld
        }.GetNewClosure()
        $result = Invoke-WithFileLock -Path "$Path.lock" -TimeoutMs 3000 -ScriptBlock $writeLocked
        if ($null -eq $result) { return $false }
        return [bool]$result
    }

    for ($i = 0; $i -lt 10; $i++) {
        $tmp = $null
        try {
            $json = ConvertTo-Json -InputObject $Object -Depth $Depth -Compress
            $token = [Guid]::NewGuid().ToString('N')
            $tmp = "$Path.$PID.$token.tmp"
            [System.IO.File]::WriteAllText($tmp, $json, (New-Object System.Text.UTF8Encoding($false)))
            if (Test-Path -LiteralPath $Path -PathType Leaf) {
                [System.IO.File]::Replace($tmp, $Path, "$Path.bak")
            } else {
                [System.IO.File]::Move($tmp, $Path)
            }
            return $true
        } catch {
            Start-Sleep -Milliseconds 100
        } finally {
            if ($null -ne $tmp -and (Test-Path -LiteralPath $tmp)) {
                try { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue } catch { }
            }
        }
    }
    return $false
}

function Read-JsonSafe {
    param([string]$Path, $Default = $null, $Validator = $null)
    if ([string]::IsNullOrWhiteSpace($Path)) { return ,$Default }

    $primaryContent = $false
    if (Test-Path -LiteralPath $Path -PathType Leaf) {
        try {
            $rawPrimary = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
            $primaryContent = -not [string]::IsNullOrWhiteSpace($rawPrimary)
        } catch { $primaryContent = $false }
    }
    $returnDefault = -not $primaryContent
    $candidates = @($Path, "$Path.bak")

    for ($candidateIndex = 0; $candidateIndex -lt $candidates.Count; $candidateIndex++) {
        $candidate = $candidates[$candidateIndex]
        if (-not (Test-Path -LiteralPath $candidate -PathType Leaf)) { continue }
        $raw = ""
        try { $raw = [System.IO.File]::ReadAllText($candidate, [System.Text.Encoding]::UTF8) } catch { continue }
        if ([string]::IsNullOrWhiteSpace($raw)) { continue }
        try {
            $clean = $raw -replace "^\uFEFF", ""
            $parsed = ConvertFrom-Json -InputObject $clean
            if ($null -eq $parsed -and $clean.Trim() -eq "[]") { $parsed = @() }
            if ($null -ne $Validator -and -not (& $Validator $parsed)) { $parsed = $null }
            if ($null -ne $parsed) { return ,$parsed }
        } catch { }
        if ($candidateIndex -eq 0) { $returnDefault = $false }
    }

    if ($returnDefault) { return ,$Default }
    return ,$null
}

function Invoke-WithFileLock {
    param([string]$Path, [scriptblock]$ScriptBlock, [int]$TimeoutMs = 2000)
    $stream = $null
    $fullPath = [System.IO.Path]::GetFullPath($Path)
    $deadline = [DateTime]::UtcNow.AddMilliseconds($TimeoutMs)
    while ($true) {
        try {
            $stream = [System.IO.File]::Open($fullPath, [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
            break
        } catch {
            if ([DateTime]::UtcNow -ge $deadline) { return $null }
            Start-Sleep -Milliseconds 50
        }
    }
    try { return (& $ScriptBlock) } finally { if ($null -ne $stream) { $stream.Dispose() } }
}
