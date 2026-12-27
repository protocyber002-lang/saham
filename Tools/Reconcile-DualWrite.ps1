param(
    [string]$RootPath = (Split-Path -Parent $PSScriptRoot),
    [string]$OutputPath = ''
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'Modules\Db.ps1')
. (Join-Path $repoRoot 'Modules\DualWriteReconcile.ps1')

$dataDir = Join-Path $RootPath 'Data'
$dbPath = Join-Path $dataDir 'game.db'
$warnings = New-Object System.Collections.Generic.List[string]
$checks = New-Object System.Collections.Generic.List[object]
$fatal = $false

function Add-DualWriteWarning([string]$Message) {
    $script:warnings.Add($Message)
}

function Test-DualWriteMirrorKeyColumn {
    param($Connection, [string]$Table)

    $columns = @(Invoke-DbQuery -Connection $Connection -Sql ("PRAGMA table_info(" + $Table + ");"))
    foreach ($column in $columns) {
        if ([string]$column.name -ieq 'MirrorKey') { return $true }
    }
    return $false
}

if (-not (Test-Path -LiteralPath $dataDir)) {
    Add-DualWriteWarning ("Data directory tidak ditemukan: {0}" -f $dataDir)
    $fatal = $true
}
if (-not (Test-Path -LiteralPath $dbPath)) {
    Add-DualWriteWarning ("SQLite game.db tidak ditemukan: {0}" -f $dbPath)
    $fatal = $true
}

$jsonData = @{}
if (-not $fatal) {
    foreach ($kind in @('announcements', 'trades')) {
        $path = Join-Path $dataDir ($kind + '.json')
        $read = Read-ReconJsonArray $path
        if (-not $read.Ok -or -not $read.IsArray) {
            Add-DualWriteWarning ("JSON array tidak dapat dibaca atau bentuk salah: {0}" -f ($kind + '.json'))
            $fatal = $true
        }
        else {
            $jsonData[$kind] = $read.Items
        }
    }
}

$dbData = @{}
$connection = $null
$mirrorKeyColumns = @{ announcements = $false; trades = $false }
if (-not $fatal) {
    try {
        $null = Import-DbAssembly
        $connection = New-Object System.Data.SQLite.SQLiteConnection
        $connection.ConnectionString = ("Data Source={0};Version=3;Read Only=True;" -f $dbPath)
        $connection.Open()
        $integrity = [string](Invoke-DbScalar -Connection $connection -Sql 'PRAGMA integrity_check;')
        if ($integrity.Trim() -ne 'ok') { throw 'SQLite integrity check tidak ok.' }
        $mirrorKeyColumns['announcements'] = Test-DualWriteMirrorKeyColumn -Connection $connection -Table 'announcements'
        $mirrorKeyColumns['trades'] = Test-DualWriteMirrorKeyColumn -Connection $connection -Table 'trades'
        if ($mirrorKeyColumns['announcements']) {
            $dbData['announcements'] = @(Invoke-DbQuery -Connection $connection -Sql 'SELECT id AS DbRowId, Time, Message, MirrorKey FROM announcements;')
        }
        else {
            $dbData['announcements'] = @(Invoke-DbQuery -Connection $connection -Sql 'SELECT id AS DbRowId, Time, Message FROM announcements;')
            Add-DualWriteWarning('Kolom MirrorKey announcements belum ada; baris DB diperlakukan sebagai legacy.')
        }
        if ($mirrorKeyColumns['trades']) {
            $dbData['trades'] = @(Invoke-DbQuery -Connection $connection -Sql 'SELECT id AS DbRowId, Ticker, Side, Qty, Price, Trader, Sec, Time, MirrorKey FROM trades;')
        }
        else {
            $dbData['trades'] = @(Invoke-DbQuery -Connection $connection -Sql 'SELECT id AS DbRowId, Ticker, Side, Qty, Price, Trader, Sec, Time FROM trades;')
            Add-DualWriteWarning('Kolom MirrorKey trades belum ada; baris DB diperlakukan sebagai legacy.')
        }
    } catch {
        Add-DualWriteWarning('SQLite read-only reconciliation gagal; periksa koneksi dan skema database.')
        $fatal = $true
    } finally {
        if ($null -ne $connection) {
            try { $connection.Close() } catch { }
            try { $connection.Dispose() } catch { }
        }
    }
}

if (-not $fatal) {
    foreach ($kind in @('announcements', 'trades')) {
        try {
            $result = Invoke-DualWriteReconciliation -JsonItems $jsonData[$kind] -DbItems $dbData[$kind] -Kind $kind -Cap $(if ($kind -eq 'trades') { 500 } else { 50 })
            if ([int]$result.ReadErrors -gt 0) { $fatal = $true }
            $checks.Add($result)
        } catch {
            Add-DualWriteWarning ("Reconciliation {0} gagal; record tidak ditulis atau diubah." -f $kind)
            $fatal = $true
        }
    }
}

$reviewCount = 0
$retentionCount = 0
$readErrorCount = 0
foreach ($check in $checks) {
    if ($check.Status -eq 'REVIEW') { $reviewCount++ }
    if ($check.Status -eq 'RETENTION_CANDIDATE') { $retentionCount++ }
    $readErrorCount += [int]$check.ReadErrors
}

$report = [ordered]@{
    Phase = 1
    Mode = 'READ_ONLY'
    GeneratedAtUtc = [DateTime]::UtcNow.ToString('o')
    RootPath = $RootPath
    MirrorKeyColumns = $mirrorKeyColumns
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

Write-Host '=== DUAL-WRITE RECONCILIATION (READ-ONLY) ==='
Write-Host ("Root: {0}" -f $RootPath)
foreach ($check in $checks) {
    Write-Host ("[{0}] {1}: JSON={2} DB={3} Matched={4} JsonOnly={5} DbOnly={6} ValueDiff={7} DuplicateMirrorKeys={8} ReadErrors={9}" -f $check.Status, $check.Check, $check.Json, $check.Db, $check.Matched, $check.JsonOnly, $check.DbOnly, $check.ValueDiff, $check.DuplicateMirrorKeys, $check.ReadErrors)
    Write-Host ("  Action: {0}" -f $check.RecommendedAction)
}
if ($warnings.Count -gt 0) {
    Write-Host 'Warnings:'
    foreach ($warning in $warnings) { Write-Host ("  - {0}" -f $warning) }
}
Write-Host ("Review checks: {0}; retention candidate checks: {1}; read errors: {2}" -f $reviewCount, $retentionCount, $readErrorCount)
Write-Host 'Backup: BELUM dilakukan oleh tool ini. Tutup game dan backup Data sebelum Fase 2.'

if ($OutputPath) {
    $fullOutput = [IO.Path]::GetFullPath($OutputPath)
    $dataFull = [IO.Path]::GetFullPath($dataDir).TrimEnd([IO.Path]::DirectorySeparatorChar, [IO.Path]::AltDirectorySeparatorChar)
    if ($fullOutput -ieq $dataFull -or $fullOutput.StartsWith($dataFull + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
        Write-Host 'Report JSON tidak boleh ditulis di dalam Data directory.' -ForegroundColor Red
        exit 2
    }
    if (Test-Path -LiteralPath $fullOutput) {
        Write-Host ("Report JSON tidak ditulis karena file sudah ada: {0}" -f $fullOutput) -ForegroundColor Red
        exit 2
    }
    $parent = Split-Path -Parent $fullOutput
    if ($parent -and -not (Test-Path -LiteralPath $parent)) { $null = New-Item -ItemType Directory -Path $parent -Force }
    $json = $report | ConvertTo-Json -Depth 10
    [IO.File]::WriteAllText($fullOutput, $json, (New-Object System.Text.UTF8Encoding($false)))
    Write-Host ("Report JSON: {0}" -f $fullOutput)
}

if ($fatal -or $readErrorCount -gt 0) { exit 2 }
if ($reviewCount -gt 0 -or $retentionCount -gt 0) { exit 1 }
exit 0
