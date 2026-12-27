param(
    [string]$RootPath = (Split-Path -Parent $PSScriptRoot),
    [string]$OutputPath = '',
    [DateTime]$ReferenceUtc = [DateTime]::UtcNow
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'Modules\Db.ps1')
. (Join-Path $repoRoot 'Modules\MigrationReconcile.ps1')

$dataDir = Join-Path $RootPath 'Data'
$dbPath = Join-Path $dataDir 'game.db'
$warnings = New-Object System.Collections.Generic.List[string]
$checks = New-Object System.Collections.Generic.List[object]
$fatal = $false

if ($ReferenceUtc.Kind -eq [DateTimeKind]::Unspecified) {
    $ReferenceUtc = [DateTime]::SpecifyKind($ReferenceUtc, [DateTimeKind]::Utc)
} else {
    $ReferenceUtc = $ReferenceUtc.ToUniversalTime()
}

function Add-ReconWarning([string]$Message) {
    $script:warnings.Add($Message)
}

function Get-ReconUpperText($Value) {
    if ($null -eq $Value) { return '' }
    return ([string]$Value).ToUpperInvariant()
}

function New-ReconStatusRecord($Item, [string]$KeyField, [string]$Locator, [string]$LocatorType, [int]$Index, [string]$Side, [switch]$RequireTime, [switch]$AllowEmptyStatus) {
    $identity = Get-ReconField $Item $KeyField
    $status = Get-ReconField $Item 'Status'
    $time = Get-ReconField $Item 'Time'
    $key = Get-ReconUpperText $identity
    $value = Get-ReconUpperText $status
    $timeKey = ConvertTo-ReconTimeKey $time
    $recordError = $false
    if ($key.Length -eq 0) { $recordError = $true }
    if (-not $AllowEmptyStatus -and $value.Length -eq 0) { $recordError = $true }
    if ($RequireTime -and $null -eq $timeKey) { $recordError = $true }
    if ($null -ne $time -and $null -eq $timeKey) { $recordError = $true }
    if ([string]::IsNullOrWhiteSpace([string]$Locator)) {
        $Locator = [string]$Index
        $recordError = $true
    }
    return New-ReconRecord $key $value $Locator $LocatorType ([string]$status) $timeKey $recordError
}

function New-ReconMultisetRecord($Item, [string]$Kind, [string]$Mode, [string]$Locator, [string]$LocatorType, [int]$Index, [string]$Side) {
    if ($Kind -eq 'trades') {
        $key = ConvertTo-ReconTradeKey $Item $Mode
    } else {
        $key = ConvertTo-ReconAnnouncementKey $Item $Mode
    }
    $recordError = ($null -eq $key)
    if ($recordError) { $key = '' }
    if ([string]::IsNullOrWhiteSpace([string]$Locator)) {
        $Locator = [string]$Index
        $recordError = $true
    }
    $timeKey = ConvertTo-ReconTimeKey (Get-ReconField $Item 'Time')
    return New-ReconRecord $key '' $Locator $LocatorType '' $timeKey $recordError
}

function Add-ReconAssessment($Item, [string]$Assessment) {
    $null = $Item | Add-Member -NotePropertyName Assessment -NotePropertyValue $Assessment -Force
    return $Item
}

function Get-ReconStatusCounts($Items) {
    $counts = @{}
    foreach ($item in $Items) {
        $status = Get-ReconUpperText $item.Status
        if ($status.Length -eq 0) { $status = '(KOSONG)' }
        if ($counts.ContainsKey($status)) {
            $counts[$status] = [int]$counts[$status] + 1
        } else {
            $counts[$status] = 1
        }
    }
    return $counts
}

function Get-ReconMultisetStatus($Comparison, [int]$Cap) {
    if ($Comparison.ReadErrors -gt 0) { return 'FATAL' }
    $hasJsonOnly = $Comparison.JsonNotInDb -gt 0
    $hasDbOnly = $Comparison.DbNotInJson -gt 0
    if ($hasJsonOnly) { return 'REVIEW' }
    if ($hasDbOnly) {
        if ($Comparison.JsonCount -ge $Cap) { return 'RETENTION_CANDIDATE' }
        return 'REVIEW'
    }
    return 'OK'
}

function Get-ReconMultisetAction($Comparison, [int]$Cap, [string]$Entity) {
    $actions = New-Object System.Collections.Generic.List[string]
    if ($Comparison.JsonNotInDb -gt 0) {
        $actions.Add("Tinjau record $Entity hanya di JSON secara lokal sebagai kandidat mirror gap; jangan hapus JSON.")
    }
    if ($Comparison.DbNotInJson -gt 0) {
        if ($Comparison.JsonCount -ge $Cap) {
            $actions.Add("Record $Entity hanya di DB berpotensi retensi JSON (cap $Cap); verifikasi sebelum arsip atau pembersihan.")
        } else {
            $actions.Add("Tinjau record $Entity hanya di DB; retensi cap $Cap belum cukup untuk menjelaskan perbedaan.")
        }
    }
    if ($actions.Count -eq 0) { $actions.Add('Tidak ada tindakan; JSON dan DB cocok pada mode ini.') }
    return ($actions -join ' ')
}

function Get-ReconKeyedStatus($Comparison) {
    if ($Comparison.ReadErrors -gt 0) { return 'FATAL' }
    if ($Comparison.JsonOnly -gt 0 -or $Comparison.DbOnly -gt 0 -or $Comparison.ValueDiff -gt 0) { return 'REVIEW' }
    return 'OK'
}

if (-not (Test-Path -Path $dataDir)) {
    Add-ReconWarning "Data directory tidak ditemukan: $dataDir"
    $fatal = $true
}
if (-not (Test-Path -Path $dbPath)) {
    Add-ReconWarning "SQLite game.db tidak ditemukan: $dbPath"
    $fatal = $true
}

$jsonData = @{}
$requiredJson = @('companies', 'trades', 'announcements', 'dividend_payouts', 'receipts', 'stocks')
if (-not $fatal) {
    foreach ($name in $requiredJson) {
        $path = Join-Path -Path $dataDir -ChildPath ($name + '.json')
        $read = Read-ReconJsonArray $path
        if (-not $read.Ok -or -not $read.IsArray) {
            Add-ReconWarning "JSON array tidak dapat dibaca atau bentuk salah: $name.json - $($read.Error)"
            $fatal = $true
        } else {
            $jsonData[$name] = $read.Items
        }
    }
}

$profileFiles = @()
if (-not $fatal) {
    $profilesDir = Join-Path -Path $dataDir -ChildPath 'profiles'
    if (-not (Test-Path -Path $profilesDir)) {
        Add-ReconWarning "Profiles directory tidak ditemukan: $profilesDir"
        $fatal = $true
    } else {
        $profileFiles = @(Get-ChildItem -Path $profilesDir -Filter '*.json' -File -ErrorAction SilentlyContinue | Sort-Object Name)
    }
}

$dbData = @{}
$connection = $null
if (-not $fatal) {
    try {
        $null = Import-DbAssembly
        $connection = New-Object System.Data.SQLite.SQLiteConnection
        $connection.ConnectionString = ("Data Source={0};Version=3;Read Only=True;" -f $dbPath)
        $connection.Open()
        $dbData['profiles'] = @(Invoke-DbQuery -Connection $connection -Sql 'SELECT rowid AS DbRowId, Profile, Money FROM profile_mirror;')
        $dbData['companies'] = @(Invoke-DbQuery -Connection $connection -Sql 'SELECT rowid AS DbRowId, Ticker, Status FROM companies;')
        $dbData['trades'] = @(Invoke-DbQuery -Connection $connection -Sql 'SELECT id AS DbRowId, Ticker, Side, Qty, Price, Trader, Sec, Time FROM trades;')
        $dbData['announcements'] = @(Invoke-DbQuery -Connection $connection -Sql 'SELECT id AS DbRowId, Time, Message FROM announcements;')
        $dbData['dividend_payouts'] = @(Invoke-DbQuery -Connection $connection -Sql 'SELECT rowid AS DbRowId, Id, Status, Time FROM dividend_payouts;')
        $dbData['receipts'] = @(Invoke-DbQuery -Connection $connection -Sql 'SELECT rowid AS DbRowId, Id, Status, Time FROM receipts;')
        $historySummary = @(Invoke-DbQuery -Connection $connection -Sql 'SELECT COUNT(*) AS Rows, MIN(TimeIso) AS FirstTime, MAX(TimeIso) AS LastTime FROM stock_history;') | Select-Object -First 1
        $cutoff = $ReferenceUtc.AddDays(-3).ToString('o')
        $historyRetention = [int](Invoke-DbScalar -Connection $connection -Sql 'SELECT COUNT(*) FROM stock_history WHERE julianday(TimeIso) < julianday(@cutoff);' -Params @{ cutoff = $cutoff })
        $ledgerRows = [int](Invoke-DbScalar -Connection $connection -Sql 'SELECT COUNT(*) FROM ledger;')
        $integrity = [string](Invoke-DbScalar -Connection $connection -Sql 'PRAGMA integrity_check;')
        if ($integrity.Trim() -ne 'ok') {
            Add-ReconWarning "Integrity check SQLite tidak ok: $integrity"
            $fatal = $true
        }
    } catch {
        Add-ReconWarning "SQLite read-only audit gagal: $($_.Exception.Message)"
        $fatal = $true
    } finally {
        if ($null -ne $connection) {
            try { $connection.Close() } catch { }
            try { $connection.Dispose() } catch { }
        }
    }
}

if (-not $fatal) {
    $jsonProfileRecords = New-Object System.Collections.Generic.List[object]
    $dbProfileRecords = New-Object System.Collections.Generic.List[object]
    for ($i = 0; $i -lt $profileFiles.Count; $i++) {
        $file = $profileFiles[$i]
        $read = Read-ReconJsonArray $file.FullName
        $recordError = $false
        $key = ''
        $moneyKey = $null
        if (-not $read.Ok -or $read.IsArray -or $read.Items.Count -ne 1) {
            $recordError = $true
            Add-ReconWarning "Profil JSON indeks $i tidak dapat dibaca sebagai satu objek."
        } else {
            $profile = $read.Items[0]
            $player = Get-ReconField $profile 'Player'
            $money = Get-ReconField $player 'Money'
            $moneyKey = ConvertTo-ReconMoneyKey $money
            $key = Get-ReconUpperText ([IO.Path]::GetFileNameWithoutExtension($file.Name))
            if ($key.Length -eq 0 -or $null -eq $moneyKey) { $recordError = $true }
        }
        if ($recordError) { $key = ''; $moneyKey = '' }
        $jsonProfileRecords.Add((New-ReconRecord $key $moneyKey ([string]$i) 'JsonIndex' '' '' $recordError))
    }
    for ($i = 0; $i -lt $dbData['profiles'].Count; $i++) {
        $row = $dbData['profiles'][$i]
        $key = Get-ReconUpperText (Get-ReconField $row 'Profile')
        $moneyKey = ConvertTo-ReconMoneyKey (Get-ReconField $row 'Money')
        $locator = Get-ReconField $row 'DbRowId'
        $recordError = ($key.Length -eq 0 -or $null -eq $moneyKey -or [string]::IsNullOrWhiteSpace([string]$locator))
        if ([string]::IsNullOrWhiteSpace([string]$locator)) { $locator = [string]$i }
        $dbProfileRecords.Add((New-ReconRecord $key $moneyKey ([string]$locator) 'DbRowId' '' '' $recordError))
    }
    $profileComparison = Compare-ReconKeyed $jsonProfileRecords $dbProfileRecords
    if ($profileComparison.ReadErrors -gt 0) { $fatal = $true }
    $profileStatus = Get-ReconKeyedStatus $profileComparison
    $profileAction = 'Tidak ada tindakan; profil JSON dan mirror cocok.'
    if ($profileStatus -ne 'OK') {
        $profileAction = 'Tinjau profil dan mirror secara lokal; jangan sinkronkan saldo atau hapus record otomatis.'
    }
    $checks.Add([PSCustomObject]@{
        Check = 'profiles'
        Json = $profileComparison.JsonCount
        Db = $profileComparison.DbCount
        Matched = $profileComparison.Matched
        MissingInDb = $profileComparison.JsonOnly
        ExtraInDb = $profileComparison.DbOnly
        MoneyMismatch = $profileComparison.ValueDiff
        ReadErrors = $profileComparison.ReadErrors
        Status = $profileStatus
        RecommendedAction = $profileAction
        JsonOnlyItems = $profileComparison.JsonOnlyItems
        DbOnlyItems = $profileComparison.DbOnlyItems
        ValueDiffItems = $profileComparison.ValueDiffItems
    })

    $jsonCompanyRecords = New-Object System.Collections.Generic.List[object]
    $dbCompanyRecords = New-Object System.Collections.Generic.List[object]
    for ($i = 0; $i -lt $jsonData['companies'].Count; $i++) {
        $jsonCompanyRecords.Add((New-ReconStatusRecord $jsonData['companies'][$i] 'Ticker' ([string]$i) 'JsonIndex' $i 'Json' -AllowEmptyStatus))
    }
    for ($i = 0; $i -lt $dbData['companies'].Count; $i++) {
        $row = $dbData['companies'][$i]
        $dbCompanyRecords.Add((New-ReconStatusRecord $row 'Ticker' ([string](Get-ReconField $row 'DbRowId')) 'DbRowId' $i 'Db' -AllowEmptyStatus))
    }
    $companyComparison = Compare-ReconKeyed $jsonCompanyRecords $dbCompanyRecords
    if ($companyComparison.ReadErrors -gt 0) { $fatal = $true }
    $companyStatus = Get-ReconKeyedStatus $companyComparison
    $companyAction = 'Tidak ada tindakan; companies JSON dan mirror cocok.'
    if ($companyStatus -ne 'OK') {
        $companyAction = 'Verifikasi ticker/status secara lokal; DB-only berpotensi stale mirror dan jangan dihapus otomatis.'
    }
    $checks.Add([PSCustomObject]@{
        Check = 'companies'
        Json = $companyComparison.JsonCount
        Db = $companyComparison.DbCount
        Matched = $companyComparison.Matched
        JsonOnly = $companyComparison.JsonOnly
        DbOnly = $companyComparison.DbOnly
        StatusDiff = $companyComparison.ValueDiff
        ReadErrors = $companyComparison.ReadErrors
        Status = $companyStatus
        RecommendedAction = $companyAction
        JsonOnlyItems = $companyComparison.JsonOnlyItems
        DbOnlyItems = $companyComparison.DbOnlyItems
        ValueDiffItems = $companyComparison.ValueDiffItems
    })

    $tradeModes = @('Exact', 'NoTime', 'NoSec', 'BusinessOnly')
    $tradeModeResults = New-Object System.Collections.Generic.List[object]
    $primaryTrade = $null
    $primaryTradeJsonRecords = $null
    $primaryTradeDbRecords = $null
    $tradeFatal = $false
    $tradeModeConsistent = $true
    $tradeSignature = $null
    foreach ($mode in $tradeModes) {
        $jsonRecords = New-Object System.Collections.Generic.List[object]
        $dbRecords = New-Object System.Collections.Generic.List[object]
        for ($i = 0; $i -lt $jsonData['trades'].Count; $i++) {
            $jsonRecords.Add((New-ReconMultisetRecord $jsonData['trades'][$i] 'trades' $mode ([string]$i) 'JsonIndex' $i 'Json'))
        }
        for ($i = 0; $i -lt $dbData['trades'].Count; $i++) {
            $row = $dbData['trades'][$i]
            $dbRecords.Add((New-ReconMultisetRecord $row 'trades' $mode ([string](Get-ReconField $row 'DbRowId')) 'DbRowId' $i 'Db'))
        }
        $comparison = Compare-ReconMultiset $jsonRecords $dbRecords
        if ($comparison.ReadErrors -gt 0) { $tradeFatal = $true }
        $signature = "$($comparison.Matched)|$($comparison.JsonNotInDb)|$($comparison.DbNotInJson)"
        if ($null -eq $tradeSignature) { $tradeSignature = $signature } elseif ($tradeSignature -ne $signature) { $tradeModeConsistent = $false }
        $status = Get-ReconMultisetStatus $comparison 500
        $modeItem = [PSCustomObject]@{
            Mode = $mode
            Json = $comparison.JsonCount
            Db = $comparison.DbCount
            Matched = $comparison.Matched
            JsonNotInDb = $comparison.JsonNotInDb
            DbNotInJson = $comparison.DbNotInJson
            ReadErrors = $comparison.ReadErrors
            Status = $status
        }
        $tradeModeResults.Add($modeItem)
        if ($mode -eq 'BusinessOnly') {
            $primaryTrade = $comparison
            $primaryTradeJsonRecords = $jsonRecords
            $primaryTradeDbRecords = $dbRecords
        }
    }
    if ($tradeFatal) { $fatal = $true }
    $tradeStatus = 'OK'
    if ($tradeFatal) {
        $tradeStatus = 'FATAL'
    } elseif (-not $tradeModeConsistent -or $primaryTrade.JsonNotInDb -gt 0 -or ($primaryTrade.DbNotInJson -gt 0 -and $primaryTrade.JsonCount -lt 500)) {
        $tradeStatus = 'REVIEW'
    } elseif ($primaryTrade.DbNotInJson -gt 0) {
        $tradeStatus = 'RETENTION_CANDIDATE'
    }
    $oldestTradeJsonTime = Get-ReconOldestTimeKey $primaryTradeJsonRecords
    $primaryTradeDbByLocator = @{}
    foreach ($record in $primaryTradeDbRecords) {
        $primaryTradeDbByLocator[[string]$record.Locator] = $record
    }
    $tradeRetentionCandidates = 0
    $tradeAction = Get-ReconMultisetAction $primaryTrade 500 'trade'
    if (-not $tradeModeConsistent) { $tradeAction += ' Perbedaan antar mode kunci perlu ditinjau.' }
    foreach ($item in $primaryTrade.JsonOnlyItems) { $null = Add-ReconAssessment $item 'MIRROR_GAP_CANDIDATE' }
    foreach ($item in $primaryTrade.DbOnlyItems) {
        $sourceRecord = $primaryTradeDbByLocator[[string]$item.Locator]
        $assessment = Get-ReconCapAssessment $sourceRecord $primaryTrade.JsonCount 500 $oldestTradeJsonTime
        if ($assessment -eq 'RETENTION_CANDIDATE_CAP') { $tradeRetentionCandidates++ }
        $null = Add-ReconAssessment $item $assessment
    }
    $tradeStatus = Get-ReconRetentionStatus $tradeStatus $primaryTrade.DbNotInJson $tradeRetentionCandidates $tradeFatal
    $checks.Add([PSCustomObject]@{
        Check = 'trades'
        PrimaryMode = 'BusinessOnly'
        Json = $primaryTrade.JsonCount
        Db = $primaryTrade.DbCount
        Matched = $primaryTrade.Matched
        JsonNotInDb = $primaryTrade.JsonNotInDb
        DbNotInJson = $primaryTrade.DbNotInJson
        ReadErrors = $primaryTrade.ReadErrors
        RetentionCandidateItems = $tradeRetentionCandidates
        ModeConsistent = $tradeModeConsistent
        Modes = $tradeModeResults.ToArray()
        Status = $tradeStatus
        RecommendedAction = $tradeAction
        JsonOnlyItems = $primaryTrade.JsonOnlyItems
        DbOnlyItems = $primaryTrade.DbOnlyItems
    })

    $announcementModes = @('Exact', 'MessageOnly', 'TimeOnly')
    $announcementModeResults = New-Object System.Collections.Generic.List[object]
    $primaryAnnouncement = $null
    $primaryAnnouncementJsonRecords = $null
    $primaryAnnouncementDbRecords = $null
    $announcementFatal = $false
    $announcementModeConsistent = $true
    $announcementSignature = $null
    foreach ($mode in $announcementModes) {
        $jsonRecords = New-Object System.Collections.Generic.List[object]
        $dbRecords = New-Object System.Collections.Generic.List[object]
        for ($i = 0; $i -lt $jsonData['announcements'].Count; $i++) {
            $jsonRecords.Add((New-ReconMultisetRecord $jsonData['announcements'][$i] 'announcements' $mode ([string]$i) 'JsonIndex' $i 'Json'))
        }
        for ($i = 0; $i -lt $dbData['announcements'].Count; $i++) {
            $row = $dbData['announcements'][$i]
            $dbRecords.Add((New-ReconMultisetRecord $row 'announcements' $mode ([string](Get-ReconField $row 'DbRowId')) 'DbRowId' $i 'Db'))
        }
        $comparison = Compare-ReconMultiset $jsonRecords $dbRecords
        if ($comparison.ReadErrors -gt 0) { $announcementFatal = $true }
        $signature = "$($comparison.Matched)|$($comparison.JsonNotInDb)|$($comparison.DbNotInJson)"
        if ($null -eq $announcementSignature) { $announcementSignature = $signature } elseif ($announcementSignature -ne $signature) { $announcementModeConsistent = $false }
        $status = Get-ReconMultisetStatus $comparison 50
        $announcementModeResults.Add([PSCustomObject]@{
            Mode = $mode
            Json = $comparison.JsonCount
            Db = $comparison.DbCount
            Matched = $comparison.Matched
            JsonNotInDb = $comparison.JsonNotInDb
            DbNotInJson = $comparison.DbNotInJson
            ReadErrors = $comparison.ReadErrors
            Status = $status
        })
        if ($mode -eq 'MessageOnly') {
            $primaryAnnouncement = $comparison
            $primaryAnnouncementJsonRecords = $jsonRecords
            $primaryAnnouncementDbRecords = $dbRecords
        }
    }
    if ($announcementFatal) { $fatal = $true }
    $announcementStatus = 'OK'
    if ($announcementFatal) {
        $announcementStatus = 'FATAL'
    } elseif (-not $announcementModeConsistent -or $primaryAnnouncement.JsonNotInDb -gt 0 -or ($primaryAnnouncement.DbNotInJson -gt 0 -and $primaryAnnouncement.JsonCount -lt 50)) {
        $announcementStatus = 'REVIEW'
    } elseif ($primaryAnnouncement.DbNotInJson -gt 0) {
        $announcementStatus = 'RETENTION_CANDIDATE'
    }
    $oldestAnnouncementJsonTime = Get-ReconOldestTimeKey $primaryAnnouncementJsonRecords
    $primaryAnnouncementDbByLocator = @{}
    foreach ($record in $primaryAnnouncementDbRecords) {
        $primaryAnnouncementDbByLocator[[string]$record.Locator] = $record
    }
    $announcementRetentionCandidates = 0
    $announcementAction = Get-ReconMultisetAction $primaryAnnouncement 50 'announcement'
    if (-not $announcementModeConsistent) { $announcementAction += ' Perbedaan antar mode kunci perlu ditinjau.' }
    foreach ($item in $primaryAnnouncement.JsonOnlyItems) { $null = Add-ReconAssessment $item 'MIRROR_GAP_CANDIDATE' }
    foreach ($item in $primaryAnnouncement.DbOnlyItems) {
        $sourceRecord = $primaryAnnouncementDbByLocator[[string]$item.Locator]
        $assessment = Get-ReconCapAssessment $sourceRecord $primaryAnnouncement.JsonCount 50 $oldestAnnouncementJsonTime
        if ($assessment -eq 'RETENTION_CANDIDATE_CAP') { $announcementRetentionCandidates++ }
        $null = Add-ReconAssessment $item $assessment
    }
    $announcementStatus = Get-ReconRetentionStatus $announcementStatus $primaryAnnouncement.DbNotInJson $announcementRetentionCandidates $announcementFatal
    $checks.Add([PSCustomObject]@{
        Check = 'announcements'
        PrimaryMode = 'MessageOnly'
        Json = $primaryAnnouncement.JsonCount
        Db = $primaryAnnouncement.DbCount
        Matched = $primaryAnnouncement.Matched
        JsonNotInDb = $primaryAnnouncement.JsonNotInDb
        DbNotInJson = $primaryAnnouncement.DbNotInJson
        ReadErrors = $primaryAnnouncement.ReadErrors
        RetentionCandidateItems = $announcementRetentionCandidates
        ModeConsistent = $announcementModeConsistent
        Modes = $announcementModeResults.ToArray()
        Status = $announcementStatus
        RecommendedAction = $announcementAction
        JsonOnlyItems = $primaryAnnouncement.JsonOnlyItems
        DbOnlyItems = $primaryAnnouncement.DbOnlyItems
    })

    $jsonPayoutRecords = New-Object System.Collections.Generic.List[object]
    $dbPayoutRecords = New-Object System.Collections.Generic.List[object]
    for ($i = 0; $i -lt $jsonData['dividend_payouts'].Count; $i++) {
        $jsonPayoutRecords.Add((New-ReconStatusRecord $jsonData['dividend_payouts'][$i] 'Id' ([string]$i) 'JsonIndex' $i 'Json'))
    }
    for ($i = 0; $i -lt $dbData['dividend_payouts'].Count; $i++) {
        $row = $dbData['dividend_payouts'][$i]
        $dbPayoutRecords.Add((New-ReconStatusRecord $row 'Id' ([string](Get-ReconField $row 'DbRowId')) 'DbRowId' $i 'Db'))
    }
    $payoutComparison = Compare-ReconKeyed $jsonPayoutRecords $dbPayoutRecords
    if ($payoutComparison.ReadErrors -gt 0) { $fatal = $true }
    $jsonPending = 0
    $dbPending = 0
    foreach ($record in $jsonPayoutRecords) { if ($record.ValueKey -eq 'MENUNGGU') { $jsonPending++ } }
    foreach ($record in $dbPayoutRecords) { if ($record.ValueKey -eq 'MENUNGGU') { $dbPending++ } }
    $dbOnlyByStatus = Get-ReconStatusCounts $payoutComparison.DbOnlyItems
    $dbOnlyMenunggu = 0
    $dbOnlyLunas = 0
    $dbOnlyOther = 0
    foreach ($item in $payoutComparison.DbOnlyItems) {
        $status = Get-ReconUpperText $item.Status
        if ($status -eq 'MENUNGGU') {
            $dbOnlyMenunggu++
            $assessment = 'REVIEW'
        } elseif ($status -eq 'LUNAS') {
            $dbOnlyLunas++
            $assessment = 'EXPECTED_RETENTION'
        } else {
            $dbOnlyOther++
            $assessment = 'REVIEW'
        }
        $null = Add-ReconAssessment $item $assessment
    }
    foreach ($item in $payoutComparison.JsonOnlyItems) { $null = Add-ReconAssessment $item 'MIRROR_GAP_CANDIDATE' }
    foreach ($item in $payoutComparison.ValueDiffItems) { $null = Add-ReconAssessment $item 'REVIEW' }
    $payoutStatus = 'OK'
    if ($payoutComparison.ReadErrors -gt 0) {
        $payoutStatus = 'FATAL'
    } elseif ($payoutComparison.JsonOnly -gt 0 -or $payoutComparison.ValueDiff -gt 0 -or $dbOnlyMenunggu -gt 0 -or $dbOnlyOther -gt 0) {
        $payoutStatus = 'REVIEW'
    } elseif ($dbOnlyLunas -gt 0) {
        $payoutStatus = 'RETENTION_CANDIDATE'
    }
    $payoutAction = 'Tidak ada tindakan; dividend payouts JSON dan mirror cocok.'
    if ($payoutStatus -ne 'OK') {
        $payoutAction = 'Tinjau payout DB-only berstatus Menunggu secara lokal; jangan ubah status atau hapus otomatis. Lunas DB-only kemungkinan retensi JSON.'
    }
    $checks.Add([PSCustomObject]@{
        Check = 'dividend_payouts'
        Json = $payoutComparison.JsonCount
        Db = $payoutComparison.DbCount
        Matched = $payoutComparison.Matched
        JsonOnly = $payoutComparison.JsonOnly
        DbOnly = $payoutComparison.DbOnly
        StatusDiff = $payoutComparison.ValueDiff
        JsonPending = $jsonPending
        DbPending = $dbPending
        DbOnlyMenunggu = $dbOnlyMenunggu
        DbOnlyLunas = $dbOnlyLunas
        DbOnlyOther = $dbOnlyOther
        DbOnlyByStatus = $dbOnlyByStatus
        ReadErrors = $payoutComparison.ReadErrors
        Status = $payoutStatus
        RecommendedAction = $payoutAction
        JsonOnlyItems = $payoutComparison.JsonOnlyItems
        DbOnlyItems = $payoutComparison.DbOnlyItems
        ValueDiffItems = $payoutComparison.ValueDiffItems
    })

    $jsonReceiptRecords = New-Object System.Collections.Generic.List[object]
    $dbReceiptRecords = New-Object System.Collections.Generic.List[object]
    $dbReceiptByLocator = @{}
    for ($i = 0; $i -lt $jsonData['receipts'].Count; $i++) {
        $jsonReceiptRecords.Add((New-ReconStatusRecord $jsonData['receipts'][$i] 'Id' ([string]$i) 'JsonIndex' $i 'Json' -RequireTime))
    }
    for ($i = 0; $i -lt $dbData['receipts'].Count; $i++) {
        $row = $dbData['receipts'][$i]
        $record = New-ReconStatusRecord $row 'Id' ([string](Get-ReconField $row 'DbRowId')) 'DbRowId' $i 'Db' -RequireTime
        $dbReceiptRecords.Add($record)
        $dbReceiptByLocator[[string]$record.Locator] = $record
    }
    $receiptComparison = Compare-ReconKeyed $jsonReceiptRecords $dbReceiptRecords
    if ($receiptComparison.ReadErrors -gt 0) { $fatal = $true }
    $dbOnlyRetention = 0
    $dbOnlyReview = 0
    $dbOnlyUnknown = 0
    $retentionTicks = [TimeSpan]::FromMinutes(15).Ticks
    $referenceTicks = $ReferenceUtc.Ticks
    foreach ($item in $receiptComparison.DbOnlyItems) {
        $record = $null
        if ($dbReceiptByLocator.ContainsKey([string]$item.Locator)) { $record = $dbReceiptByLocator[[string]$item.Locator] }
        $assessment = 'REVIEW'
        if ($null -eq $record -or $record.TimeKey -eq '') {
            $assessment = 'REVIEW_UNKNOWN_TIME'
            $dbOnlyUnknown++
            $dbOnlyReview++
        } else {
            $recordTicks = [long]$record.TimeKey
            if ($referenceTicks - $recordTicks -gt $retentionTicks) {
                $assessment = 'RETENTION_CANDIDATE_AGE'
                $dbOnlyRetention++
            } else {
                $dbOnlyReview++
            }
        }
        $null = Add-ReconAssessment $item $assessment
    }
    foreach ($item in $receiptComparison.JsonOnlyItems) { $null = Add-ReconAssessment $item 'MIRROR_GAP_CANDIDATE' }
    foreach ($item in $receiptComparison.ValueDiffItems) { $null = Add-ReconAssessment $item 'REVIEW' }
    $receiptStatus = 'OK'
    if ($receiptComparison.ReadErrors -gt 0) {
        $receiptStatus = 'FATAL'
    } elseif ($receiptComparison.JsonOnly -gt 0 -or $receiptComparison.ValueDiff -gt 0 -or $dbOnlyReview -gt 0) {
        $receiptStatus = 'REVIEW'
    } elseif ($dbOnlyRetention -gt 0) {
        $receiptStatus = 'RETENTION_CANDIDATE'
    }
    $receiptAction = 'Tidak ada tindakan; receipts JSON dan mirror cocok.'
    if ($receiptStatus -ne 'OK') {
        $receiptAction = 'Tinjau kuitansi DB-only yang masih dalam 15 menit atau waktu tidak valid; kuitansi lebih tua dari 15 menit kemungkinan retensi.'
    }
    $checks.Add([PSCustomObject]@{
        Check = 'receipts'
        Json = $receiptComparison.JsonCount
        Db = $receiptComparison.DbCount
        Matched = $receiptComparison.Matched
        JsonOnly = $receiptComparison.JsonOnly
        DbOnly = $receiptComparison.DbOnly
        StatusDiff = $receiptComparison.ValueDiff
        DbOnlyRetentionCandidate = $dbOnlyRetention
        DbOnlyReview = $dbOnlyReview
        DbOnlyUnknownTime = $dbOnlyUnknown
        ReadErrors = $receiptComparison.ReadErrors
        Status = $receiptStatus
        RecommendedAction = $receiptAction
        JsonOnlyItems = $receiptComparison.JsonOnlyItems
        DbOnlyItems = $receiptComparison.DbOnlyItems
        ValueDiffItems = $receiptComparison.ValueDiffItems
    })

    $jsonHistoryPoints = 0
    for ($i = 0; $i -lt $jsonData['stocks'].Count; $i++) {
        $history = Get-ReconField $jsonData['stocks'][$i] 'History'
        if ($null -eq $history) { continue }
        if ($history -is [System.Collections.IEnumerable] -and $history -isnot [string]) {
            foreach ($point in $history) { $jsonHistoryPoints++ }
        } else {
            $jsonHistoryPoints++
        }
    }
    $checks.Add([PSCustomObject]@{
        Check = 'stock_history'
        JsonHistoryPoints = $jsonHistoryPoints
        DbRows = $historySummary.Rows
        FirstTime = $historySummary.FirstTime
        LastTime = $historySummary.LastTime
        RetentionCandidateRowsAtReference = $historyRetention
        ReferenceUtc = $ReferenceUtc.ToString('o')
        Status = 'INFO'
        RecommendedAction = 'Gunakan jumlah dan kandidat retensi sebagai baseline; perbedaan baseline sebelumnya belum dibuktikan oleh tool ini.'
    })
    $checks.Add([PSCustomObject]@{
        Check = 'ledger'
        DbRows = $ledgerRows
        Status = 'INFO'
        RecommendedAction = 'Ledger native SQLite; tidak memiliki padanan JSON dalam reconciliation ini.'
    })
}

$reviewCount = 0
$retentionCount = 0
$readErrorCount = 0
foreach ($check in $checks) {
    if ($check.Status -eq 'REVIEW') { $reviewCount++ }
    if ($check.Status -eq 'RETENTION_CANDIDATE') { $retentionCount++ }
    if ($check.PSObject.Properties['ReadErrors'] -and [int]$check.ReadErrors -gt 0) { $readErrorCount += [int]$check.ReadErrors }
}

$report = [ordered]@{
    Phase = 0
    Mode = 'READ_ONLY'
    GeneratedAtUtc = [DateTime]::UtcNow.ToString('o')
    RootPath = $RootPath
    ReferenceUtc = $ReferenceUtc.ToString('o')
    Checks = $checks.ToArray()
    Warnings = $warnings.ToArray()
    Summary = [ordered]@{
        ReviewChecks = $reviewCount
        RetentionCandidateChecks = $retentionCount
        ReadErrors = $readErrorCount
        Fatal = $fatal
        BackupPerformed = $false
    }
}

Write-Host '=== RECONCILIATION MIGRASI JSON -> SQLITE (READ-ONLY) ==='
Write-Host ("Root: {0}" -f $RootPath)
Write-Host ("Reference UTC: {0}" -f $ReferenceUtc.ToString('o'))
foreach ($check in $checks) {
    if ($check.Check -eq 'trades' -or $check.Check -eq 'announcements') {
        Write-Host ("[{0}] {1} ({2}): JSON={3} DB={4} Matched={5} JsonOnly={6} DbOnly={7} ModeConsistent={8}" -f $check.Status, $check.Check, $check.PrimaryMode, $check.Json, $check.Db, $check.Matched, $check.JsonNotInDb, $check.DbNotInJson, $check.ModeConsistent)
        foreach ($mode in $check.Modes) {
            Write-Host ("  [{0}] {1}: Matched={2} JsonOnly={3} DbOnly={4} ReadErrors={5}" -f $mode.Status, $mode.Mode, $mode.Matched, $mode.JsonNotInDb, $mode.DbNotInJson, $mode.ReadErrors)
        }
    } elseif ($check.Check -eq 'stock_history') {
        Write-Host ("[INFO] stock_history: JSON history={0} DB rows={1} Retention candidates={2}" -f $check.JsonHistoryPoints, $check.DbRows, $check.RetentionCandidateRowsAtReference)
    } elseif ($check.Check -eq 'ledger') {
        Write-Host ("[INFO] ledger: DB rows={0}" -f $check.DbRows)
    } else {
        $diffText = ''
        if ($check.PSObject.Properties['JsonOnly']) { $diffText = " JsonOnly=$($check.JsonOnly) DbOnly=$($check.DbOnly) StatusDiff=$($check.StatusDiff)" }
        if ($check.PSObject.Properties['MissingInDb']) { $diffText = " MissingInDb=$($check.MissingInDb) ExtraInDb=$($check.ExtraInDb) MoneyMismatch=$($check.MoneyMismatch)" }
        Write-Host ("[{0}] {1}: JSON={2} DB={3} Matched={4}{5} ReadErrors={6}" -f $check.Status, $check.Check, $check.Json, $check.Db, $check.Matched, $diffText, $check.ReadErrors)
    }
    Write-Host ("  Action: {0}" -f $check.RecommendedAction)
}
if ($warnings.Count -gt 0) {
    Write-Host 'Warnings:'
    foreach ($warning in $warnings) { Write-Host ("  - {0}" -f $warning) }
}
Write-Host ("Review checks: {0}; retention candidate checks: {1}; read errors: {2}" -f $reviewCount, $retentionCount, $readErrorCount)
Write-Host 'Backup: BELUM dilakukan oleh tool ini. Tutup game dan backup Data sebelum Fase 1.'

if ($OutputPath) {
    $fullOutput = [IO.Path]::GetFullPath($OutputPath)
    $dataFull = [IO.Path]::GetFullPath($dataDir)
    if ($fullOutput.StartsWith($dataFull + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
        Write-Host 'Report JSON tidak boleh ditulis di dalam Data directory.' -ForegroundColor Red
        exit 2
    }
    if (Test-Path -Path $fullOutput) {
        Write-Host ("Report JSON tidak ditulis karena file sudah ada: {0}" -f $fullOutput) -ForegroundColor Red
        exit 2
    }
    $parent = Split-Path -Parent $fullOutput
    if ($parent -and -not (Test-Path -Path $parent)) { $null = New-Item -ItemType Directory -Path $parent -Force }
    $json = $report | ConvertTo-Json -Depth 10
    [IO.File]::WriteAllText($fullOutput, $json, (New-Object System.Text.UTF8Encoding($false)))
    Write-Host ("Report JSON: {0}" -f $fullOutput)
}

if ($fatal -or $readErrorCount -gt 0) { exit 2 }
if ($reviewCount -gt 0 -or $retentionCount -gt 0) { exit 1 }
exit 0
