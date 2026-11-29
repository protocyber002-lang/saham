# Storage.ps1 - Fondasi I/O JSON aman utk semua file data (Fase A)
# Pola: tulis atomik (.tmp + Move-Item) + retry, baca dgn fallback .bak,
# kunci file singkat utk read-modify-write antar-proses.

function Write-JsonSafe {
    param([string]$Path, $Object, [int]$Depth = 5)
    for ($i = 0; $i -lt 10; $i++) {
        try {
            $json = ConvertTo-Json -InputObject $Object -Depth $Depth -Compress
            $tmp = "$Path.tmp"
            [System.IO.File]::WriteAllText($tmp, $json, (New-Object System.Text.UTF8Encoding($false)))
            # -ErrorAction Stop: di Windows PowerShell 5.1 gagal Move-Item/Copy-Item
            # bersifat non-terminating (tidak tertangkap try/catch) sehingga retry
            # tidak jalan dan fungsi mengaku sukses padahal tulisan gagal.
            if (Test-Path $Path) { Copy-Item $Path "$Path.bak" -Force -ErrorAction Stop }
            Move-Item $tmp $Path -Force -ErrorAction Stop
            return $true
        } catch { Start-Sleep -Milliseconds 100 }
    }
    return $false
}

function Read-JsonSafe {
    param([string]$Path, $Default = $null, $Validator = $null)
    if (-not (Test-Path $Path)) { return ,$Default }
    $raw = ""
    try { $raw = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8) } catch { $raw = "" }
    if ([string]::IsNullOrWhiteSpace($raw)) { return ,$Default }
    $parsed = $null
    try {
        $clean = $raw -replace "^\uFEFF", ""
        $parsed = ConvertFrom-Json -InputObject $clean
        if ($null -eq $parsed -and $clean.Trim() -eq "[]") { $parsed = @() }
        if ($null -ne $Validator -and -not (& $Validator $parsed)) { $parsed = $null }
    } catch { $parsed = $null }
    if ($null -ne $parsed) { return ,$parsed }
    $bakPath = "$Path.bak"
    if (Test-Path $bakPath) {
        try {
            $rawBak = [System.IO.File]::ReadAllText($bakPath, [System.Text.Encoding]::UTF8)
            if (-not [string]::IsNullOrWhiteSpace($rawBak)) {
                $cleanBak = $rawBak -replace "^\uFEFF", ""
                $parsed = ConvertFrom-Json -InputObject $cleanBak
                if ($null -eq $parsed -and $cleanBak.Trim() -eq "[]") { $parsed = @() }
                if ($null -ne $Validator -and -not (& $Validator $parsed)) { $parsed = $null }
                if ($null -ne $parsed) { return ,$parsed }
            }
        } catch { }
    }
    return ,$null
}

function Invoke-WithFileLock {
    param([string]$Path, [scriptblock]$ScriptBlock, [int]$TimeoutMs = 2000)
    $stream = $null
    $deadline = [DateTime]::UtcNow.AddMilliseconds($TimeoutMs)
    while ($true) {
        try {
            $stream = [System.IO.File]::Open($Path, [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
            break
        } catch {
            if ([DateTime]::UtcNow -ge $deadline) { return $null }
            Start-Sleep -Milliseconds 50
        }
    }
    try { return (& $ScriptBlock) } finally { if ($null -ne $stream) { $stream.Dispose() } }
}
