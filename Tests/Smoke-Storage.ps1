$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'Modules/Storage.ps1')
$smokeRoot = Join-Path ([IO.Path]::GetTempPath()) ('saham-storage-' + [Guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $smokeRoot -Force
$path = Join-Path $smokeRoot 'data.json'
$pass = 0
$fail = 0

function Check-Storage($Name, $Condition) {
    if ($Condition) {
        $script:pass++
        Write-Host "PASS: $Name"
    } else {
        $script:fail++
        Write-Host "FAIL: $Name"
    }
}

function Run-StorageCheck([string]$Name, [scriptblock]$Body) {
    try {
        $result = & $Body
        Check-Storage $Name ([bool]$result)
    } catch {
        Check-Storage $Name $false
        Write-Host ("  " + $_.Exception.Message)
    }
}

function Test-StorageConcurrent {
    param([string]$ModulePath, [string]$JsonPath)
    $runspaces = @()
    $powershells = @()
    $handles = @()
    try {
        for ($i = 0; $i -lt 4; $i++) {
            $rs = [runspacefactory]::CreateRunspace()
            $rs.Open()
            $ps = [powershell]::Create()
            $ps.Runspace = $rs
            $writer = {
                param($ModulePath, $JsonPath, $Value)
                . $ModulePath
                $result = Invoke-WithFileLock -Path "$JsonPath.lock" -TimeoutMs 10000 -ScriptBlock {
                    $items = Read-JsonSafe $JsonPath $null
                    if ($null -eq $items) { $items = @() }
                    elseif ($items -isnot [System.Array]) { $items = @($items) }
                    $items += $Value
                    Write-JsonSafe -Path $JsonPath -Object $items -Depth 5 -LockHeld
                }
                if ($null -eq $result -or -not [bool]$result) { throw 'write failed' }
            }
            $null = $ps.AddScript($writer).AddArgument($ModulePath).AddArgument($JsonPath).AddArgument($i)
            $runspaces += $rs
            $powershells += $ps
            $handles += $ps.BeginInvoke()
        }
        for ($i = 0; $i -lt $handles.Count; $i++) {
            if (-not $handles[$i].AsyncWaitHandle.WaitOne(15000)) { throw 'concurrent writer timeout' }
            $null = $powershells[$i].EndInvoke($handles[$i])
        }
        $items = Read-JsonSafe $JsonPath $null
        if ($null -eq $items) { return $false }
        if ($items -isnot [System.Array]) { $items = @($items) }
        $values = @($items | ForEach-Object { [int]$_ } | Sort-Object)
        return ($items.Count -eq 4 -and ($values -join ',') -eq '0,1,2,3')
    } finally {
        for ($i = 0; $i -lt $powershells.Count; $i++) { try { $powershells[$i].Dispose() } catch { } }
        for ($i = 0; $i -lt $runspaces.Count; $i++) {
            try { $runspaces[$i].Close() } catch { }
            try { $runspaces[$i].Dispose() } catch { }
        }
    }
}

try {
    Run-StorageCheck 'write dan read pertama' {
        $ok = Write-JsonSafe $path @{ Value = 1 } 5
        $read = Read-JsonSafe $path $null
        return ($ok -and $read.Value -eq 1)
    }
    Run-StorageCheck 'replace atomik dan backup' {
        $ok = Write-JsonSafe $path @{ Value = 2 } 5
        $current = Read-JsonSafe $path $null
        $backup = Read-JsonSafe "$path.bak" $null
        return ($ok -and $current.Value -eq 2 -and $backup.Value -eq 1)
    }
    Run-StorageCheck 'primary missing menggunakan backup' {
        Copy-Item -LiteralPath $path -Destination "$path.bak" -Force
        Remove-Item -LiteralPath $path -Force
        $read = Read-JsonSafe $path $null
        return ($null -ne $read -and $read.Value -eq 2)
    }
    Run-StorageCheck 'primary kosong menggunakan backup' {
        [IO.File]::WriteAllText($path, '')
        $read = Read-JsonSafe $path $null
        return ($null -ne $read -and $read.Value -eq 2)
    }
    Run-StorageCheck 'primary korup menggunakan backup' {
        [IO.File]::WriteAllText($path, '{bad json')
        $read = Read-JsonSafe $path $null
        return ($null -ne $read -and $read.Value -eq 2)
    }
    Run-StorageCheck 'LockHeld tidak deadlock' {
        $jsonPath = $path
        $lockedScript = {
            Write-JsonSafe -Path $jsonPath -Object @{ Value = 3 } -Depth 5 -LockHeld
        }.GetNewClosure()
        $locked = Invoke-WithFileLock -Path "$path.lock" -TimeoutMs 1000 -ScriptBlock $lockedScript
        $read = Read-JsonSafe $path $null
        return ([bool]$locked -and $read.Value -eq 3)
    }
    Run-StorageCheck 'empat writer konkuren tidak kehilangan update' {
        Test-StorageConcurrent -ModulePath (Join-Path $repoRoot 'Modules/Storage.ps1') -JsonPath (Join-Path $smokeRoot 'concurrent.json')
    }
} finally {
    Remove-Item -LiteralPath $smokeRoot -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host ("STORAGE SMOKE RESULT: {0}/{1} PASS" -f $pass, ($pass + $fail))
if ($fail -gt 0) { exit 1 }
