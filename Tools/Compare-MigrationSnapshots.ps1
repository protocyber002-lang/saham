param(
    [string]$SourceRoot = 'D:\powershell\ClickTycoonIdle',
    [string]$BackupRoot = 'D:\powershell\Backups\ClickTycoonIdle-20261226-081102',
    [string]$RestoreRoot = 'D:\powershell\MigrationTest\Restored-20261226-081821',
    [string]$OutputPath = ''
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'Modules\Db.ps1')

$snapshotRoots = [ordered]@{
    Source = $SourceRoot
    Backup = $BackupRoot
    Restore = $RestoreRoot
}
$dataFiles = @(
    'stocks.json',
    'companies.json',
    'trades.json',
    'announcements.json',
    'dividend_pool.json',
    'dividend_payouts.json',
    'receipts.json',
    'queue.json',
    'ipo_requests.json',
    'stock_requests.json',
    'stock_votes.json',
    'house_market.json',
    'house_requests.json',
    'work_config.json',
    'devices.json',
    'save.json'
)
$tableNames = @(
    'profile_mirror',
    'companies',
    'trades',
    'announcements',
    'dividend_payouts',
    'receipts',
    'stock_history',
    'ledger'
)
$warnings = New-Object System.Collections.Generic.List[string]
$fatal = $false
$different = $false

function Get-ShortHash([string]$Hash) {
    if ($Hash -eq 'MISSING' -or $Hash -eq 'ERROR') { return $Hash }
    if ($Hash.Length -gt 12) { return $Hash.Substring(0, 12) }
    return $Hash
}

function Get-SnapshotFileHash([string]$Path) {
    if (-not (Test-Path -Path $Path)) { return 'MISSING' }
    try {
        return (Get-FileHash -Path $Path -Algorithm SHA256).Hash
    } catch {
        $script:warnings.Add("File hash gagal: $Path - $($_.Exception.Message)")
        $script:fatal = $true
        return 'ERROR'
    }
}

function Get-SnapshotDatabase([string]$Root, [string]$Label) {
    $dbPath = Join-Path -Path (Join-Path -Path $Root -ChildPath 'Data') -ChildPath 'game.db'
    $result = @{
        Label = $Label
        Path = $dbPath
        Exists = (Test-Path -Path $dbPath)
        Available = $false
        Integrity = $null
        TableCounts = @{}
        Error = $null
    }
    if (-not $result.Exists) { return [PSCustomObject]$result }

    $connection = $null
    try {
        $null = Import-DbAssembly
        $connection = New-Object System.Data.SQLite.SQLiteConnection
        $connection.ConnectionString = ("Data Source={0};Version=3;Read Only=True;" -f $dbPath)
        $connection.Open()
        $result.Available = $true
        $integrity = [string](Invoke-DbScalar -Connection $connection -Sql 'PRAGMA integrity_check;')
        $result.Integrity = $integrity.Trim()
        if ($result.Integrity -ne 'ok') {
            $script:warnings.Add("Integrity check tidak ok pada ${Label}: $($result.Integrity)")
            $script:fatal = $true
        }
        foreach ($table in $tableNames) {
            $tableSql = "SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name='$table';"
            $tableExists = [int](Invoke-DbScalar -Connection $connection -Sql $tableSql)
            if ($tableExists -eq 1) {
                $result.TableCounts[$table] = [int](Invoke-DbScalar -Connection $connection -Sql "SELECT COUNT(*) FROM $table;")
            } else {
                $result.TableCounts[$table] = $null
            }
        }
    } catch {
        $result.Error = $_.Exception.Message
        $script:warnings.Add("Database tidak dapat diaudit pada ${Label}: $($result.Error)")
        $script:fatal = $true
    } finally {
        if ($null -ne $connection) {
            try { $connection.Close() } catch { }
            try { $connection.Dispose() } catch { }
        }
    }
    return [PSCustomObject]$result
}

foreach ($label in $snapshotRoots.Keys) {
    $dataDir = Join-Path -Path $snapshotRoots[$label] -ChildPath 'Data'
    if (-not (Test-Path -Path $dataDir)) {
        $warnings.Add("Data directory tidak ditemukan pada ${label}: $dataDir")
        $fatal = $true
    }
}

$relativeFileList = New-Object System.Collections.Generic.List[string]
foreach ($name in $dataFiles) { $null = $relativeFileList.Add($name) }
foreach ($label in $snapshotRoots.Keys) {
    $profilesDir = Join-Path -Path (Join-Path -Path $snapshotRoots[$label] -ChildPath 'Data') -ChildPath 'profiles'
    if (Test-Path -Path $profilesDir) {
        $profileFiles = @(Get-ChildItem -Path $profilesDir -Filter '*.json' -File -ErrorAction SilentlyContinue)
        foreach ($file in $profileFiles) {
            $relative = Join-Path -Path 'profiles' -ChildPath $file.Name
            if (-not $relativeFileList.Contains($relative)) { $null = $relativeFileList.Add($relative) }
        }
    }
}
$relativeFiles = @($relativeFileList | Sort-Object)

$fileReports = @()
foreach ($relative in $relativeFiles) {
    $hashes = @{}
    foreach ($label in $snapshotRoots.Keys) {
        $dataDir = Join-Path -Path $snapshotRoots[$label] -ChildPath 'Data'
        $path = Join-Path -Path $dataDir -ChildPath $relative
        $hashes[$label] = Get-SnapshotFileHash -Path $path
    }
    $match = ($hashes['Source'] -eq $hashes['Backup'] -and $hashes['Source'] -eq $hashes['Restore'])
    if (-not $match) { $different = $true }
    $fileReports += [PSCustomObject]@{
        Path = $relative
        Source = $hashes['Source']
        Backup = $hashes['Backup']
        Restore = $hashes['Restore']
        Match = $match
    }
}

$databaseReports = @()
foreach ($label in $snapshotRoots.Keys) {
    $databaseReports += Get-SnapshotDatabase -Root $snapshotRoots[$label] -Label $label
}

$databaseTableReports = @()
foreach ($table in $tableNames) {
    $values = @{}
    foreach ($database in $databaseReports) {
        $label = $database.Label
        if (-not $database.Exists) {
            $values[$label] = 'MISSING'
        } elseif (-not $database.Available) {
            $values[$label] = 'ERROR'
        } elseif ($null -eq $database.TableCounts[$table]) {
            $values[$label] = 'NO_TABLE'
        } else {
            $values[$label] = [string]$database.TableCounts[$table]
        }
    }
    $match = ($values['Source'] -eq $values['Backup'] -and $values['Source'] -eq $values['Restore'])
    if (-not $match) { $different = $true }
    $databaseTableReports += [PSCustomObject]@{
        Table = $table
        Source = $values['Source']
        Backup = $values['Backup']
        Restore = $values['Restore']
        Match = $match
    }
}

$report = [ordered]@{
    Phase = 0
    Mode = 'READ_ONLY'
    GeneratedAtUtc = [DateTime]::UtcNow.ToString('o')
    Roots = $snapshotRoots
    Files = @($fileReports)
    Databases = @($databaseReports)
    DatabaseTables = @($databaseTableReports)
    Differences = $different
    Fatal = $fatal
    Warnings = @($warnings)
    BackupPerformed = $false
}

Write-Host '=== SNAPSHOT COMPARE: JSON -> SQLITE MIGRATION (READ-ONLY) ==='
foreach ($label in $snapshotRoots.Keys) {
    Write-Host ("{0}: {1}" -f $label, $snapshotRoots[$label])
}
Write-Host 'File comparison:'
foreach ($item in $fileReports) {
    $status = if ($item.Match) { 'OK' } else { 'DIFF' }
    Write-Host ("  [{0}] {1} | Source={2} Backup={3} Restore={4}" -f $status, $item.Path, (Get-ShortHash $item.Source), (Get-ShortHash $item.Backup), (Get-ShortHash $item.Restore))
}
Write-Host 'Database table comparison:'
foreach ($item in $databaseTableReports) {
    $status = if ($item.Match) { 'OK' } else { 'DIFF' }
    Write-Host ("  [{0}] {1}: Source={2} Backup={3} Restore={4}" -f $status, $item.Table, $item.Source, $item.Backup, $item.Restore)
}
Write-Host 'Database integrity:'
foreach ($database in $databaseReports) {
    if (-not $database.Exists) {
        Write-Host ("  {0}: game.db MISSING" -f $database.Label)
    } elseif (-not $database.Available) {
        Write-Host ("  {0}: UNAVAILABLE - {1}" -f $database.Label, $database.Error)
    } else {
        Write-Host ("  {0}: READ ONLY | integrity={1}" -f $database.Label, $database.Integrity)
    }
}
if ($warnings.Count -gt 0) {
    Write-Host 'Warnings:'
    foreach ($warning in $warnings) { Write-Host ("  - {0}" -f $warning) }
}
Write-Host 'Backup: BELUM dilakukan oleh tool ini. Tutup game dan backup Data sebelum Fase 1.'

if ($OutputPath) {
    $fullOutput = [System.IO.Path]::GetFullPath($OutputPath)
    if (Test-Path -Path $fullOutput) {
        Write-Host ("Report JSON tidak ditulis karena file sudah ada: {0}" -f $fullOutput) -ForegroundColor Red
        exit 2
    }
    $parent = Split-Path -Parent $fullOutput
    if ($parent -and -not (Test-Path -Path $parent)) { $null = New-Item -ItemType Directory -Path $parent -Force }
    $json = $report | ConvertTo-Json -Depth 8
    [System.IO.File]::WriteAllText($fullOutput, $json, (New-Object System.Text.UTF8Encoding($false)))
    Write-Host ("Report JSON: {0}" -f $fullOutput)
}

if ($fatal) { exit 2 }
if ($different) { exit 1 }
exit 0
