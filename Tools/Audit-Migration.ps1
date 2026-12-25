param(
    [string]$RootPath = (Split-Path -Parent $PSScriptRoot),
    [string]$OutputPath = "",
    [switch]$AllowMissingData
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'Modules\Storage.ps1')
. (Join-Path $repoRoot 'Modules\Db.ps1')

$dataDir = Join-Path $RootPath 'Data'
$dbPath = Join-Path $dataDir 'game.db'
$warnings = New-Object System.Collections.Generic.List[string]
$jsonResults = New-Object System.Collections.Generic.List[object]
$checks = New-Object System.Collections.Generic.List[object]
$sqliteCounts = @{}
$sqliteTables = @()
$fatal = $false
$dataExists = Test-Path $dataDir
$dbExists = Test-Path $dbPath
$dbAvailable = $false
$connection = $null
$profileMoneySum = 0.0
$profileCount = 0
$stockHistoryPoints = 0
$stockHistoryPresent = $false

function Get-AuditField($Obj, [string]$Name) {
    if ($null -eq $Obj) { return $null }
    if ($Obj -is [System.Collections.IDictionary]) { return $Obj[$Name] }
    $property = $Obj.PSObject.Properties[$Name]
    if ($null -eq $property) { return $null }
    return $property.Value
}

function Convert-AuditNumber($Value) {
    if ($null -eq $Value) { return 0.0 }
    try { return [double]$Value } catch { }
    try { return [double]::Parse([string]$Value, [System.Globalization.CultureInfo]::InvariantCulture) } catch { }
    return 0.0
}

function Add-AuditWarning([string]$Message) {
    $warnings.Add($Message)
}

if (-not $dataExists -and -not $AllowMissingData) {
    Add-AuditWarning "Data directory tidak ditemukan: $dataDir"
    $fatal = $true
}

$profilesDir = Join-Path $dataDir 'profiles'
$profileFiles = @()
if (Test-Path $profilesDir) {
    $profileFiles = @(Get-ChildItem -Path $profilesDir -Filter '*.json' -File -ErrorAction SilentlyContinue)
}
foreach ($file in $profileFiles) {
    $profileCount++
    try {
        $profile = Read-JsonSafe $file.FullName $null
        if ($null -eq $profile) {
            Add-AuditWarning ("Profil tidak dapat dibaca: " + $file.Name)
            $fatal = $true
            continue
        }
        $player = Get-AuditField $profile 'Player'
        $profileMoneySum += Convert-AuditNumber (Get-AuditField $player 'Money')
    } catch {
        Add-AuditWarning ("Profil gagal diaudit: " + $file.Name + " - " + $_.Exception.Message)
        $fatal = $true
    }
}
$jsonResults.Add([PSCustomObject]@{
    Name = 'profiles'; Path = 'profiles'; Exists = (Test-Path $profilesDir)
    Entries = $profileCount; HistoryPoints = 0; HistoryPresent = $false
    SizeBytes = 0; Status = 'OK'
})

$fileDefinitions = @(
    @{ Name = 'stocks'; Path = 'stocks.json' },
    @{ Name = 'companies'; Path = 'companies.json' },
    @{ Name = 'trades'; Path = 'trades.json' },
    @{ Name = 'announcements'; Path = 'announcements.json' },
    @{ Name = 'dividend_pool'; Path = 'dividend_pool.json' },
    @{ Name = 'dividend_payouts'; Path = 'dividend_payouts.json' },
    @{ Name = 'receipts'; Path = 'receipts.json' },
    @{ Name = 'queue'; Path = 'queue.json' },
    @{ Name = 'ipo_requests'; Path = 'ipo_requests.json' },
    @{ Name = 'stock_requests'; Path = 'stock_requests.json' },
    @{ Name = 'stock_votes'; Path = 'stock_votes.json' },
    @{ Name = 'house_market'; Path = 'house_market.json' },
    @{ Name = 'house_requests'; Path = 'house_requests.json' },
    @{ Name = 'work_config'; Path = 'work_config.json' },
    @{ Name = 'devices'; Path = 'devices.json' },
    @{ Name = 'save'; Path = 'save.json' }
)
$jsonByName = @{}
foreach ($definition in $fileDefinitions) {
    $path = Join-Path $dataDir $definition.Path
    $exists = Test-Path $path
    $item = [PSCustomObject]@{
        Name = $definition.Name; Path = $definition.Path; Exists = $exists
        Entries = 0; HistoryPoints = 0; HistoryPresent = $false
        SizeBytes = 0; Status = 'MISSING'
    }
    if ($exists) {
        try {
            $item.SizeBytes = (Get-Item $path).Length
            $parsed = Read-JsonSafe $path $null
            if ($null -eq $parsed) {
                $item.Status = 'READ_ERROR'
                Add-AuditWarning ("JSON tidak dapat dibaca: " + $definition.Path)
                $fatal = $true
            } else {
                $item.Entries = @($parsed).Count
                $item.Status = 'OK'
                if ($definition.Name -eq 'stocks') {
                    foreach ($stock in @($parsed)) {
                        $history = Get-AuditField $stock 'History'
                        if ($null -ne $history) {
                            $stockHistoryPresent = $true
                            $stockHistoryPoints += @($history).Count
                        }
                    }
                    $item.HistoryPoints = $stockHistoryPoints
                    $item.HistoryPresent = $stockHistoryPresent
                }
            }
        } catch {
            $item.Status = 'READ_ERROR'
            Add-AuditWarning ("JSON gagal diaudit: " + $definition.Path + " - " + $_.Exception.Message)
            $fatal = $true
        }
    }
    $jsonResults.Add($item)
    $jsonByName[$definition.Name] = $item
}

if ($dbExists) {
    try {
        $null = Import-DbAssembly
        $connection = New-Object System.Data.SQLite.SQLiteConnection
        $connection.ConnectionString = ("Data Source={0};Version=3;Read Only=True;" -f $dbPath)
        $connection.Open()
        $dbAvailable = $true
        $tableRows = @(Invoke-DbQuery -Connection $connection -Sql "SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name;")
        foreach ($row in $tableRows) { $sqliteTables += [string](Get-AuditField $row 'name') }
        $tableNames = @('schema_migrations', 'stock_history', 'ledger', 'announcements', 'trades', 'profile_mirror', 'companies', 'dividend_payouts', 'receipts', 'audit_anchor')
        foreach ($table in $tableNames) {
            if ($sqliteTables -contains $table) {
                $sqliteCounts[$table] = [int](Invoke-DbScalar -Connection $connection -Sql "SELECT COUNT(*) FROM $table;")
            }
        }
    } catch {
        Add-AuditWarning ("SQLite tidak dapat diaudit: " + $_.Exception.Message)
        $fatal = $true
    } finally {
        if ($null -ne $connection) {
            try { $connection.Close() } catch { }
            try { $connection.Dispose() } catch { }
        }
    }
}

$sqliteProfileCount = $null
$sqliteProfileMoney = $null
if ($dbAvailable -and $sqliteCounts.ContainsKey('profile_mirror')) {
    try {
        $connection = New-Object System.Data.SQLite.SQLiteConnection
        $connection.ConnectionString = ("Data Source={0};Version=3;Read Only=True;" -f $dbPath)
        $connection.Open()
        $mirror = @(Invoke-DbQuery -Connection $connection -Sql "SELECT COUNT(*) AS Count, COALESCE(SUM(Money), 0) AS MoneySum FROM profile_mirror;") | Select-Object -First 1
        if ($null -ne $mirror) {
            $sqliteProfileCount = [int](Get-AuditField $mirror 'Count')
            $sqliteProfileMoney = Convert-AuditNumber (Get-AuditField $mirror 'MoneySum')
        }
    } catch {
        Add-AuditWarning ("profile_mirror gagal diaudit: " + $_.Exception.Message)
        $fatal = $true
    } finally {
        if ($null -ne $connection) {
            try { $connection.Close() } catch { }
            try { $connection.Dispose() } catch { }
        }
    }
}

if ($dbAvailable -and $null -ne $sqliteProfileCount) {
    $profileDrift = ($profileCount -ne $sqliteProfileCount -or [Math]::Abs($profileMoneySum - $sqliteProfileMoney) -gt 0.01)
    $checks.Add([PSCustomObject]@{ Name = 'profiles vs profile_mirror'; Json = $profileCount; SQLite = $sqliteProfileCount; Drift = $profileDrift; Comparison = 'count+money' })
}
foreach ($name in @('companies', 'trades', 'announcements', 'dividend_payouts', 'receipts')) {
    if ($dbAvailable -and $sqliteCounts.ContainsKey($name) -and $jsonByName.ContainsKey($name)) {
        $jsonCount = $jsonByName[$name].Entries
        $sqliteCount = $sqliteCounts[$name]
        $checks.Add([PSCustomObject]@{ Name = "$name vs $name"; Json = $jsonCount; SQLite = $sqliteCount; Drift = ($jsonCount -ne $sqliteCount); Comparison = 'count' })
    }
}
$historyDrift = $false
$historySource = 'EMPTY'
if ($dbAvailable -and $sqliteCounts.ContainsKey('stock_history')) {
    if ($stockHistoryPoints -eq 0 -and $sqliteCounts['stock_history'] -gt 0) { $historySource = 'SQLITE' }
    elseif ($stockHistoryPoints -gt 0) { $historySource = 'JSON_WITH_SQLITE_FALLBACK' }
    else { $historySource = 'EMPTY' }
} elseif ($stockHistoryPoints -gt 0) {
    $historySource = 'JSON'
}
$checks.Add([PSCustomObject]@{ Name = 'stock history source'; Json = $stockHistoryPoints; SQLite = $(if ($sqliteCounts.ContainsKey('stock_history')) { $sqliteCounts['stock_history'] } else { $null }); Drift = $historyDrift; Comparison = $historySource })

$driftCount = @($checks | Where-Object { $_.Drift }).Count
$sqliteReport = [PSCustomObject]@{
    Exists = $dbExists; Available = $dbAvailable; Tables = $sqliteTables; TableCounts = $sqliteCounts
}
$report = [ordered]@{
    Phase = 0; Mode = 'READ_ONLY'; GeneratedAtUtc = [DateTime]::UtcNow.ToString('o')
    RootPath = $RootPath; DataExists = $dataExists; Warnings = @($warnings)
    Json = $jsonResults; SQLite = $sqliteReport; Checks = $checks
    DriftCount = $driftCount; BackupPerformed = $false
}

Write-Host '=== FASE 0: AUDIT MIGRASI JSON -> SQLITE (READ-ONLY) ==='
Write-Host ("Root: {0}" -f $RootPath)
Write-Host ("Data directory: {0}" -f $(if ($dataExists) { 'FOUND' } else { 'MISSING' }))
Write-Host 'JSON inventory:'
foreach ($item in $jsonResults) {
    if ($item.Name -eq 'profiles') {
        Write-Host ("  profiles: {0} file | status={1}" -f $item.Entries, $item.Status)
    } elseif ($item.Name -eq 'stocks') {
        Write-Host ("  stocks.json: {0} saham | history JSON={1} | status={2}" -f $item.Entries, $item.HistoryPoints, $item.Status)
    } else {
        Write-Host ("  {0}: {1} entri | status={2}" -f $item.Path, $item.Entries, $item.Status)
    }
}
Write-Host 'SQLite inventory:'
if (-not $dbExists) {
    Write-Host '  game.db: MISSING'
} elseif (-not $dbAvailable) {
    Write-Host '  game.db: TIDAK DAPAT DIAUDIT'
} else {
    Write-Host ("  game.db: READ ONLY | tables={0}" -f $sqliteTables.Count)
    foreach ($table in $sqliteTables) {
        $count = if ($sqliteCounts.ContainsKey($table)) { $sqliteCounts[$table] } else { '-' }
        Write-Host ("    {0}: {1}" -f $table, $count)
    }
}
Write-Host 'Reconciliation checks:'
if ($checks.Count -eq 0) { Write-Host '  (belum dapat dibandingkan)' }
foreach ($check in $checks) {
    $status = if ($check.Drift) { 'DRIFT' } else { 'OK' }
    Write-Host ("  [{0}] {1}: JSON={2} SQLite={3} ({4})" -f $status, $check.Name, $check.Json, $check.SQLite, $check.Comparison)
}
if ($warnings.Count -gt 0) {
    Write-Host 'Warnings:'
    foreach ($warning in $warnings) { Write-Host ("  - {0}" -f $warning) }
}
Write-Host ("Drift checks: {0}" -f $driftCount)
Write-Host 'Backup: BELUM dilakukan oleh tool ini. Tutup game dan backup Data sebelum Fase 1.' -ForegroundColor Yellow

if ($OutputPath) {
    $fullOutput = [System.IO.Path]::GetFullPath($OutputPath)
    if (Test-Path $fullOutput) {
        Write-Host ("Report JSON tidak ditulis karena file sudah ada: {0}" -f $fullOutput) -ForegroundColor Red
        exit 2
    }
    $parent = Split-Path -Parent $fullOutput
    if ($parent -and -not (Test-Path $parent)) { $null = New-Item -ItemType Directory -Path $parent -Force }
    $json = $report | ConvertTo-Json -Depth 8
    [System.IO.File]::WriteAllText($fullOutput, $json, (New-Object System.Text.UTF8Encoding($false)))
    Write-Host ("Report JSON: {0}" -f $fullOutput)
}

if ($fatal) { exit 2 }
if ($driftCount -gt 0) { exit 1 }
exit 0
