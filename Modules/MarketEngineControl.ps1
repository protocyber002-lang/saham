function ConvertTo-MarketEngineInstanceIdentity {
    param([int]$ProcessId, [long]$StartTimeTicks)

    if ($ProcessId -le 0 -or $StartTimeTicks -le 0) { return $null }
    return ([string]$ProcessId + "|" + [string]$StartTimeTicks)
}

function Get-MarketEngineStopRequestPath {
    param([string]$DataDirectory, [int]$ProcessId, [long]$StartTimeTicks)

    $identity = ConvertTo-MarketEngineInstanceIdentity -ProcessId $ProcessId -StartTimeTicks $StartTimeTicks
    if ([string]::IsNullOrWhiteSpace($DataDirectory) -or [string]::IsNullOrEmpty($identity)) { return $null }
    $suffix = $identity.Replace('|', '.')
    return Join-Path $DataDirectory ("market_engine.stop." + $suffix)
}

function Read-MarketEngineControlIdentity {
    param([string]$Path)

    if ([string]::IsNullOrWhiteSpace($Path)) { return $null }
    try {
        if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
        $raw = [System.IO.File]::ReadAllText($Path).Trim()
        $parts = $raw -split '\|'
        if ($parts.Count -ne 2) { return $null }
        $processId = 0
        $startTimeTicks = 0L
        if (-not [int]::TryParse($parts[0], [ref]$processId) -or
            -not [long]::TryParse($parts[1], [ref]$startTimeTicks)) {
            return $null
        }
        return ConvertTo-MarketEngineInstanceIdentity -ProcessId $processId -StartTimeTicks $startTimeTicks
    } catch {
        return $null
    }
}

function Write-MarketEngineControlFile {
    param([string]$Path, [int]$ProcessId, [long]$StartTimeTicks)

    $identity = ConvertTo-MarketEngineInstanceIdentity -ProcessId $ProcessId -StartTimeTicks $StartTimeTicks
    if ([string]::IsNullOrWhiteSpace($Path) -or [string]::IsNullOrEmpty($identity)) { return $false }

    $token = [Guid]::NewGuid().ToString('N')
    $tempPath = $Path + "." + $token + ".tmp"
    $backupPath = $Path + "." + $token + ".bak"
    try {
        $utf8 = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText($tempPath, $identity, $utf8)
        if (Test-Path -LiteralPath $Path) {
            [System.IO.File]::Replace($tempPath, $Path, $backupPath)
        } else {
            [System.IO.File]::Move($tempPath, $Path)
        }
        return $true
    } catch {
        return $false
    } finally {
        if (Test-Path -LiteralPath $tempPath) {
            try { Remove-Item -LiteralPath $tempPath -Force -ErrorAction SilentlyContinue } catch {}
        }
        if (Test-Path -LiteralPath $backupPath) {
            try { Remove-Item -LiteralPath $backupPath -Force -ErrorAction SilentlyContinue } catch {}
        }
    }
}

function Test-MarketEngineStopRequested {
    param([string]$Path, [int]$ProcessId, [long]$StartTimeTicks)

    $expected = ConvertTo-MarketEngineInstanceIdentity -ProcessId $ProcessId -StartTimeTicks $StartTimeTicks
    if ([string]::IsNullOrEmpty($expected)) { return $false }
    $actual = Read-MarketEngineControlIdentity -Path $Path
    return ($null -ne $actual -and $actual -ceq $expected)
}

function Clear-MarketEngineControlFile {
    param([string]$Path, [int]$ProcessId, [long]$StartTimeTicks)

    $expected = ConvertTo-MarketEngineInstanceIdentity -ProcessId $ProcessId -StartTimeTicks $StartTimeTicks
    if ([string]::IsNullOrEmpty($expected)) { return $false }
    if (-not (Test-Path -LiteralPath $Path)) { return $true }

    $actual = Read-MarketEngineControlIdentity -Path $Path
    if ($null -eq $actual -or $actual -cne $expected) { return $false }
    try {
        Remove-Item -LiteralPath $Path -Force -ErrorAction Stop
        return $true
    } catch {
        return $false
    }
}
