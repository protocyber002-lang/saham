. (Join-Path $PSScriptRoot 'Storage.ps1')
. (Join-Path $PSScriptRoot 'Db.ps1')
. (Join-Path $PSScriptRoot 'DataStore.ps1')
. (Join-Path $PSScriptRoot 'DualWriteReconcile.ps1')

function Test-DualWriteEntryEqual {
    param($Left, $Right, [string]$Kind)

    if ($Kind -eq 'trades') {
        $leftKey = ConvertTo-ReconTradeKey $Left 'Exact'
        $rightKey = ConvertTo-ReconTradeKey $Right 'Exact'
    }
    else {
        $leftKey = ConvertTo-ReconAnnouncementKey $Left 'Exact'
        $rightKey = ConvertTo-ReconAnnouncementKey $Right 'Exact'
    }
    return ($null -ne $leftKey -and $null -ne $rightKey -and $leftKey -ceq $rightKey)
}

function Write-DualWriteJsonEntry {
    param(
        [string]$Path,
        [object]$Entry,
        [string]$Kind,
        [int]$Cap,
        [object]$Connection = $null
    )

    try {
        if ([string]::IsNullOrWhiteSpace($Path) -or $null -eq $Entry -or $Cap -lt 1) { return $false }
        $mirrorKey = Get-ReconField $Entry 'MirrorKey'
        if ($null -eq $mirrorKey) { return $false }
        if ($mirrorKey -is [System.Collections.IDictionary] -or $mirrorKey -is [System.Management.Automation.PSCustomObject] -or ($mirrorKey -is [System.Collections.IEnumerable] -and $mirrorKey -isnot [string])) { return $false }
        $entryMirrorKey = [string]$mirrorKey
        if ([string]::IsNullOrWhiteSpace($entryMirrorKey) -or $entryMirrorKey.Length -gt 128 -or $entryMirrorKey -ne $entryMirrorKey.Trim()) { return $false }
        if ($Kind -eq 'trades') {
            $naturalKey = ConvertTo-ReconTradeKey $Entry 'Exact'
        }
        elseif ($Kind -eq 'announcements') {
            $naturalKey = ConvertTo-ReconAnnouncementKey $Entry 'Exact'
        }
        else {
            return $false
        }
        if ($null -eq $naturalKey) { return $false }

        $jsonPath = $Path
        $result = Invoke-WithFileLock -Path "$jsonPath.lock" -TimeoutMs 2000 -ScriptBlock {
            $read = Read-ReconJsonArray $jsonPath
            if ($read.Error -eq 'MISSING') {
                if (Test-Path -LiteralPath "$jsonPath.bak") {
                    return [PSCustomObject]@{ Success = $false; Entry = $null }
                }
                $items = @()
            }
            elseif (-not $read.Ok -or -not $read.IsArray) {
                return [PSCustomObject]@{ Success = $false; Entry = $null }
            }
            else {
                $items = $read.Items
            }

            $list = New-Object System.Collections.Generic.List[object]
            foreach ($item in $items) { $list.Add($item) }
            $mirrorKeyText = $entryMirrorKey
            foreach ($item in $list) {
                $existingKey = Get-ReconField $item 'MirrorKey'
                if ($null -ne $existingKey -and ([string]$existingKey).Trim() -ieq $mirrorKeyText) {
                    if (-not (Test-DualWriteEntryEqual $item $Entry $Kind)) {
                        return [PSCustomObject]@{ Success = $false; Entry = $null }
                    }
                    return [PSCustomObject]@{ Success = $true; Entry = $item }
                }
            }

            $list.Add($Entry)
            while ($list.Count -gt $Cap) { $list.RemoveAt(0) }
            $jsonItems = $list.ToArray()
            $written = Write-JsonSafe -Path $jsonPath -Object $jsonItems -Depth 5 -LockHeld
            $resultEntry = $null
            if ($written) { $resultEntry = $Entry }
            return [PSCustomObject]@{ Success = [bool]$written; Entry = $resultEntry }
        }

        if ($null -eq $result -or -not [bool]$result.Success) { return $false }
        $mirrorEntry = $result.Entry
        try {
            if ($Kind -eq 'trades') {
                $null = Mirror-SeTrade $mirrorEntry -Connection $Connection
            }
            else {
                $null = Mirror-SeAnnouncement `
                    -TimeIso ([string](Get-ReconField $mirrorEntry 'Time')) `
                    -Message ([string](Get-ReconField $mirrorEntry 'Message')) `
                    -MirrorKey ([string](Get-ReconField $mirrorEntry 'MirrorKey')) `
                    -Connection $Connection
            }
        } catch { }
        return $true
    } catch {
        return $false
    }
}

function Write-DualWriteAnnouncement {
    param(
        [string]$Path,
        [string]$TimeIso,
        [string]$Message,
        [string]$MirrorKey = '',
        [int]$Cap = 50,
        [object]$Connection = $null
    )

    if ([string]::IsNullOrWhiteSpace($MirrorKey)) { $MirrorKey = [Guid]::NewGuid().ToString('N') }
    $MirrorKey = $MirrorKey.Trim()
    $entry = [PSCustomObject]@{
        Time = $TimeIso
        Message = $Message
        MirrorKey = $MirrorKey
    }
    return (Write-DualWriteJsonEntry -Path $Path -Entry $entry -Kind 'announcements' -Cap $Cap -Connection $Connection)
}
