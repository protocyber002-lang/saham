# DataStore.ps1 - Cermin SQLite utk data append-only (Fase 1)
# Prinsip: JSON tetap SUMBER KEBENARAN. SQLite = cermin/duplikat tulisan saja.
#   - Semua fungsi mirror WAJIB silent-fail: DB bermasalah -> game lanjut JSON-only.
#   - Meja uji: Tests\Smoke-Db.ps1 (fondasi) - tabel di sini dibuat otomatis saat koneksi pertama.
# Cakupan Fase 1: announcements (ME + AdminGUI), trades (Send-TradeLog).
#   dividends_payouts/receipts (antrean berstatus) = Fase 3.

$Global:GameDbPath = Join-Path $PSScriptRoot "..\Data\game.db"
$script:GameDb = $null
$script:GameDbFailed = $false

# Koneksi singleton per proses + skema v1. DB gagal -> return $null (JSON-only).
function Get-GameDb {
    if ($null -ne $script:GameDb) { return $script:GameDb }
    if ($script:GameDbFailed) { return $null }
    try {
        $db = Open-Db -Path $Global:GameDbPath
        $null = Invoke-DbExec -Connection $db -Sql "CREATE TABLE IF NOT EXISTS announcements (id INTEGER PRIMARY KEY AUTOINCREMENT, Time TEXT NOT NULL, Message TEXT NOT NULL);"
        $null = Invoke-DbExec -Connection $db -Sql "CREATE TABLE IF NOT EXISTS trades (id INTEGER PRIMARY KEY AUTOINCREMENT, Ticker TEXT NOT NULL, Side TEXT NOT NULL, Qty REAL NOT NULL, Price REAL NOT NULL, Trader TEXT, Sec INTEGER, Time TEXT NOT NULL);"
        $null = Invoke-DbExec -Connection $db -Sql "CREATE TABLE IF NOT EXISTS schema_migrations (version INTEGER PRIMARY KEY, AppliedAt TEXT NOT NULL);"
        $existing = Invoke-DbScalar -Connection $db -Sql "SELECT COUNT(*) FROM schema_migrations WHERE version = 1;"
        if ([int]$existing -eq 0) {
            $null = Invoke-DbExec -Connection $db -Sql "INSERT INTO schema_migrations (version, AppliedAt) VALUES (1, @applied);" -Params @{ applied = [DateTime]::UtcNow.ToString("o") }
        }
        $script:GameDb = $db
        return $db
    } catch {
        $script:GameDbFailed = $true
        return $null
    }
}

# Cermin pengumuman (dipanggil Add-SeAnnouncement / Add-AdminAnnounce). Silent-fail.
function Mirror-SeAnnouncement {
    param([string]$TimeIso, [string]$Message)
    try {
        $db = Get-GameDb
        if ($null -eq $db) { return }
        $null = Invoke-DbExec -Connection $db -Sql "INSERT INTO announcements (Time, Message) VALUES (@t, @m);" -Params @{ t = $TimeIso; m = $Message }
    } catch { }
}

# Cermin log transaksi (dipanggil Send-TradeLog). Silent-fail.
function Mirror-SeTrade {
    param($Entry)
    try {
        $db = Get-GameDb
        if ($null -eq $db) { return }
        $sec = 0
        $sp = $Entry.PSObject.Properties['Sec']
        if ($null -ne $sp) { try { $sec = [int64]$sp.Value } catch { $sec = 0 } }
        $tp = $Entry.PSObject.Properties['Time']
        $timeIso = ""
        if ($null -ne $tp) { $timeIso = [string]$tp.Value }
        $null = Invoke-DbExec -Connection $db -Sql "INSERT INTO trades (Ticker, Side, Qty, Price, Trader, Sec, Time) VALUES (@ticker, @side, @qty, @price, @trader, @sec, @time);" -Params @{
            ticker = [string]$Entry.Ticker
            side   = [string]$Entry.Side
            qty    = [double]$Entry.Qty
            price  = [double]$Entry.Price
            trader = [string]$Entry.Trader
            sec    = $sec
            time   = $timeIso
        }
    } catch { }
}

# Dipakai smoke test / admin: tutup koneksi DB cermin proses ini.
function Close-GameDb {
    if ($null -ne $script:GameDb) {
        Close-Db -Connection $script:GameDb
        $script:GameDb = $null
    }
}
