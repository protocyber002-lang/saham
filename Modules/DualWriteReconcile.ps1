. (Join-Path $PSScriptRoot 'MigrationReconcile.ps1')

function Add-DualWriteItems {
    param($List, $Items)

    if ($null -eq $Items) { return }
    if ($Items -is [System.Collections.IEnumerable] -and $Items -isnot [string] -and $Items -isnot [System.Collections.IDictionary]) {
        foreach ($item in $Items) { $List.Add($item) }
    }
    else {
        $List.Add($Items)
    }
}

function New-DualWriteRecord {
    param($Item, [string]$Kind, [string]$Locator, [string]$LocatorType, [int]$Index)

    $naturalKey = $null
    if ($Kind -eq 'trades') {
        $naturalKey = ConvertTo-ReconTradeKey $Item 'Exact'
    }
    elseif ($Kind -eq 'announcements') {
        $naturalKey = ConvertTo-ReconAnnouncementKey $Item 'Exact'
    }
    else {
        throw ("Jenis dual-write tidak dikenal: $Kind")
    }

    $recordError = ($null -eq $naturalKey)
    if ($recordError) { $naturalKey = '' }
    if ([string]::IsNullOrWhiteSpace([string]$Locator)) {
        $Locator = [string]$Index
        $recordError = $true
    }

    $mirrorKey = Get-ReconField $Item 'MirrorKey'
    $mirrorKeyText = ''
    if ($null -ne $mirrorKey) {
        if ($mirrorKey -is [System.Collections.IDictionary] -or $mirrorKey -is [System.Management.Automation.PSCustomObject] -or ($mirrorKey -is [System.Collections.IEnumerable] -and $mirrorKey -isnot [string])) {
            $recordError = $true
        }
        else {
            $mirrorKeyText = ([string]$mirrorKey).Trim()
            if ([string]::IsNullOrWhiteSpace($mirrorKeyText) -or $mirrorKeyText.Length -gt 128) { $recordError = $true }
        }
    }

    $key = ''
    $valueKey = ''
    if (-not $recordError) {
        $valueKey = $naturalKey
        if ($mirrorKeyText.Length -gt 0) { $key = 'mirror:' + $mirrorKeyText.ToUpperInvariant() }
        else { $key = 'natural:' + $naturalKey }
    }

    $timeKey = ConvertTo-ReconTimeKey (Get-ReconField $Item 'Time')
    return New-ReconRecord $key $valueKey $Locator $LocatorType '' $timeKey $recordError
}

function Get-DuplicateMirrorKeyCount($Items) {
    $seen = @{}
    $duplicates = 0
    $itemList = New-Object System.Collections.Generic.List[object]
    Add-DualWriteItems -List $itemList -Items $Items
    foreach ($item in $itemList) {
        $key = Get-ReconField $item 'MirrorKey'
        if ($null -eq $key) { continue }
        $text = ([string]$key).Trim()
        if ([string]::IsNullOrWhiteSpace($text)) { continue }
        $normalized = $text.ToUpperInvariant()
        if ($seen.ContainsKey($normalized)) { $duplicates++ }
        else { $seen[$normalized] = $true }
    }
    return $duplicates
}

function Invoke-DualWriteReconciliation {
    param($JsonItems, $DbItems, [string]$Kind, [int]$Cap)

    if ($Cap -lt 1) { throw 'Cap retensi harus lebih dari nol.' }
    $jsonItemsList = New-Object System.Collections.Generic.List[object]
    $dbItemsList = New-Object System.Collections.Generic.List[object]
    Add-DualWriteItems -List $jsonItemsList -Items $JsonItems
    Add-DualWriteItems -List $dbItemsList -Items $DbItems

    $jsonRecords = New-Object System.Collections.Generic.List[object]
    $dbRecords = New-Object System.Collections.Generic.List[object]
    for ($i = 0; $i -lt $jsonItemsList.Count; $i++) {
        $jsonRecords.Add((New-DualWriteRecord $jsonItemsList[$i] $Kind ([string]$i) 'JsonIndex' $i))
    }
    for ($i = 0; $i -lt $dbItemsList.Count; $i++) {
        $locator = Get-ReconField $dbItemsList[$i] 'DbRowId'
        $dbRecords.Add((New-DualWriteRecord $dbItemsList[$i] $Kind ([string]$locator) 'DbRowId' $i))
    }

    $keyedJsonRecords = New-Object System.Collections.Generic.List[object]
    $keyedDbRecords = New-Object System.Collections.Generic.List[object]
    $naturalJsonRecords = New-Object System.Collections.Generic.List[object]
    $naturalDbRecords = New-Object System.Collections.Generic.List[object]
    foreach ($record in $jsonRecords) {
        $recordKey = [string]$record.Key
        if (-not $record.Error -and $recordKey.StartsWith('mirror:')) { $keyedJsonRecords.Add($record) }
        else { $naturalJsonRecords.Add($record) }
    }
    foreach ($record in $dbRecords) {
        $recordKey = [string]$record.Key
        if (-not $record.Error -and $recordKey.StartsWith('mirror:')) { $keyedDbRecords.Add($record) }
        else { $naturalDbRecords.Add($record) }
    }

    $keyedComparison = Compare-ReconKeyed $keyedJsonRecords $keyedDbRecords
    $naturalComparison = Compare-ReconMultiset $naturalJsonRecords $naturalDbRecords
    $jsonOnlyItems = New-Object System.Collections.Generic.List[object]
    $dbOnlyItems = New-Object System.Collections.Generic.List[object]
    foreach ($item in $keyedComparison.JsonOnlyItems) { $jsonOnlyItems.Add($item) }
    foreach ($item in $naturalComparison.JsonOnlyItems) { $jsonOnlyItems.Add($item) }
    foreach ($item in $keyedComparison.DbOnlyItems) { $dbOnlyItems.Add($item) }
    foreach ($item in $naturalComparison.DbOnlyItems) { $dbOnlyItems.Add($item) }
    $comparison = [PSCustomObject]@{
        JsonCount = $keyedComparison.JsonCount + $naturalComparison.JsonCount
        DbCount = $keyedComparison.DbCount + $naturalComparison.DbCount
        Matched = $keyedComparison.Matched + $naturalComparison.Matched
        JsonOnly = $keyedComparison.JsonOnly + $naturalComparison.JsonNotInDb
        DbOnly = $keyedComparison.DbOnly + $naturalComparison.DbNotInJson
        ValueDiff = $keyedComparison.ValueDiff
        ReadErrors = $keyedComparison.ReadErrors + $naturalComparison.ReadErrors
        JsonOnlyItems = $jsonOnlyItems.ToArray()
        DbOnlyItems = $dbOnlyItems.ToArray()
        ValueDiffItems = $keyedComparison.ValueDiffItems
    }
    $duplicateCount = (Get-DuplicateMirrorKeyCount $jsonItemsList) + (Get-DuplicateMirrorKeyCount $dbItemsList)
    $oldestJsonTime = Get-ReconOldestTimeKey $jsonRecords
    $dbByLocator = @{}
    foreach ($record in $dbRecords) { $dbByLocator[[string]$record.Locator] = $record }

    $retentionCandidates = 0
    foreach ($item in $comparison.DbOnlyItems) {
        $source = $null
        $locator = [string]$item.Locator
        if ($dbByLocator.ContainsKey($locator)) { $source = $dbByLocator[$locator] }
        $assessment = 'REVIEW'
        if ($null -ne $source -and -not $source.Error) {
            $assessment = Get-ReconCapAssessment $source $comparison.JsonCount $Cap $oldestJsonTime
        }
        if ($assessment -eq 'RETENTION_CANDIDATE_CAP') { $retentionCandidates++ }
        $null = $item | Add-Member -NotePropertyName Assessment -NotePropertyValue $assessment -Force
    }
    foreach ($item in $comparison.JsonOnlyItems) {
        $null = $item | Add-Member -NotePropertyName Assessment -NotePropertyValue 'MIRROR_GAP_CANDIDATE' -Force
    }
    foreach ($item in $comparison.ValueDiffItems) {
        $null = $item | Add-Member -NotePropertyName Assessment -NotePropertyValue 'REVIEW' -Force
    }

    $baseStatus = 'OK'
    if ($comparison.JsonOnly -gt 0 -or $comparison.ValueDiff -gt 0 -or $duplicateCount -gt 0 -or ($comparison.DbOnly -gt 0 -and $comparison.JsonCount -lt $Cap)) {
        $baseStatus = 'REVIEW'
    }
    elseif ($comparison.DbOnly -gt 0) {
        $baseStatus = 'RETENTION_CANDIDATE'
    }
    $status = Get-ReconRetentionStatus $baseStatus $comparison.DbOnly $retentionCandidates ($comparison.ReadErrors -gt 0)

    $actions = New-Object System.Collections.Generic.List[string]
    if ($comparison.ReadErrors -gt 0) { $actions.Add('Record invalid atau read error terdeteksi; perbaiki sumber sebelum melanjutkan.') }
    if ($comparison.JsonOnly -gt 0) { $actions.Add('Record hanya di JSON berpotensi mirror gap; jangan hapus JSON.') }
    if ($comparison.DbOnly -gt 0) {
        if ($comparison.JsonCount -ge $Cap) { $actions.Add('Record hanya di DB perlu diverifikasi terhadap retensi JSON.') }
        else { $actions.Add('Record hanya di DB dan cap retensi JSON belum tercapai.') }
    }
    if ($comparison.ValueDiff -gt 0) { $actions.Add('MirrorKey yang sama memiliki payload berbeda; jangan timpa sumber.') }
    if ($duplicateCount -gt 0) { $actions.Add('MirrorKey duplikat terdeteksi; verifikasi idempotency penulisan.') }
    if ($actions.Count -eq 0) { $actions.Add('JSON dan DB cocok pada reconciliation dual-write.') }

    return [PSCustomObject]@{
        Check = $Kind
        Json = $comparison.JsonCount
        Db = $comparison.DbCount
        Matched = $comparison.Matched
        JsonOnly = $comparison.JsonOnly
        DbOnly = $comparison.DbOnly
        ValueDiff = $comparison.ValueDiff
        DuplicateMirrorKeys = $duplicateCount
        RetentionCandidateItems = $retentionCandidates
        ReadErrors = $comparison.ReadErrors
        Status = $status
        RecommendedAction = ($actions -join ' ')
        JsonOnlyItems = $comparison.JsonOnlyItems
        DbOnlyItems = $comparison.DbOnlyItems
        ValueDiffItems = $comparison.ValueDiffItems
    }
}
