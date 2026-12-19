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
        # Fase 2: time-series candle 1 menit (OHLC). PK (Ticker, MinuteKey) -> INSERT OR REPLACE idempotent.
        $null = Invoke-DbExec -Connection $db -Sql "CREATE TABLE IF NOT EXISTS stock_history (Ticker TEXT NOT NULL, MinuteKey TEXT NOT NULL, TimeIso TEXT NOT NULL, O REAL NOT NULL, H REAL NOT NULL, L REAL NOT NULL, C REAL NOT NULL, PRIMARY KEY (Ticker, MinuteKey));"
        $null = Invoke-DbExec -Connection $db -Sql "CREATE INDEX IF NOT EXISTS idx_stock_history_ticker_time ON stock_history (Ticker, TimeIso);"
        $existingV2 = Invoke-DbScalar -Connection $db -Sql "SELECT COUNT(*) FROM schema_migrations WHERE version = 2;"
        if ([int]$existingV2 -eq 0) {
            $null = Invoke-DbExec -Connection $db -Sql "INSERT INTO schema_migrations (version, AppliedAt) VALUES (2, @applied);" -Params @{ applied = [DateTime]::UtcNow.ToString("o") }
        }
        # Fase 3a: buku besar (ledger) - SEMUA arus uang (masuk/keluar), fitur baru native SQLite (bukan cermin).
        $null = Invoke-DbExec -Connection $db -Sql "CREATE TABLE IF NOT EXISTS ledger (Id INTEGER PRIMARY KEY AUTOINCREMENT, TimeIso TEXT NOT NULL, Category TEXT NOT NULL, Direction TEXT NOT NULL, Amount REAL NOT NULL, Detail TEXT);"
        $null = Invoke-DbExec -Connection $db -Sql "CREATE INDEX IF NOT EXISTS idx_ledger_time ON ledger (TimeIso);"
        $null = Invoke-DbExec -Connection $db -Sql "CREATE INDEX IF NOT EXISTS idx_ledger_cat ON ledger (Category, Direction);"
        $existingV3 = Invoke-DbScalar -Connection $db -Sql "SELECT COUNT(*) FROM schema_migrations WHERE version = 3;"
        if ([int]$existingV3 -eq 0) {
            $null = Invoke-DbExec -Connection $db -Sql "INSERT INTO schema_migrations (version, AppliedAt) VALUES (3, @applied);" -Params @{ applied = [DateTime]::UtcNow.ToString("o") }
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

# Cermin candle 1 menit selesai (dipanggil ME saat menit berganti). Batch + silent-fail.
# Idempotent: PK (Ticker, MinuteKey) - candle sama aman dikirim ulang.
function Mirror-SeCandles {
    param($Candles)
    try {
        $db = Get-GameDb
        if ($null -eq $db) { return }
        if ($null -eq $Candles) { return }
        $list = @($Candles)
        if ($list.Count -eq 0) { return }
        $null = Invoke-DbTransaction -Connection $db -Body {
            param($txDb)
            foreach ($c in $list) {
                $null = Invoke-DbExec -Connection $txDb -Sql "INSERT OR REPLACE INTO stock_history (Ticker, MinuteKey, TimeIso, O, H, L, C) VALUES (@ticker, @mk, @time, @o, @h, @l, @c);" -Params @{
                    ticker = [string]$c.Ticker
                    mk     = [string]$c.MinuteKey
                    time   = [string]$c.TimeIso
                    o      = [double]$c.O
                    h      = [double]$c.H
                    l      = [double]$c.L
                    c      = [double]$c.C
                }
            }
        }
    } catch { }
}

# ===== BUKU BESAR (ledger) - Fase 3a, native SQLite =====
# Satu baris per arus uang: MASUK / KELUAR, dikategorikan. Dasar utk buku besar & neraca.
# Silent-fail - game lanjut tanpa ledger bila DB bermasalah.
function Add-LedgerEntry {
    param(
        [Parameter(Mandatory = $true)][string]$Category,
        [Parameter(Mandatory = $true)][ValidateSet("MASUK", "KELUAR")][string]$Direction,
        [Parameter(Mandatory = $true)][double]$Amount,
        [string]$Detail = ""
    )
    try {
        if ($Amount -le 0) { return }
        $db = Get-GameDb
        if ($null -eq $db) { return }
        $null = Invoke-DbExec -Connection $db -Sql "INSERT INTO ledger (TimeIso, Category, Direction, Amount, Detail) VALUES (@t, @c, @d, @a, @dt);" -Params @{
            t  = [DateTime]::UtcNow.ToString("o")
            c  = [string]$Category
            d  = [string]$Direction
            a  = [double]$Amount
            dt = [string]$Detail
        }
    } catch { }
}

# Buku besar: N baris terakhir (urut terbaru). Filter opsional.
function Get-LedgerRecent {
    param([int]$Limit = 50, [string]$Category = "", [string]$Direction = "")
    try {
        $db = Get-GameDb
        if ($null -eq $db) { return @() }
        $sql = "SELECT Id, TimeIso, Category, Direction, Amount, Detail FROM ledger WHERE 1=1"
        $params = @{}
        if ($Category -ne "") { $sql += " AND Category = @c"; $params.c = [string]$Category }
        if ($Direction -ne "") { $sql += " AND Direction = @d"; $params.d = [string]$Direction }
        $sql += " ORDER BY Id DESC LIMIT @l;"
        $params.l = [int]$Limit
        return @(Invoke-DbQuery -Connection $db -Sql $sql -Params $params)
    } catch { return @() }
}

# Neraca: agregat per kategori + arah (SUM Amount). Basis rekap uang masuk/keluar.
function Get-LedgerSummary {
    try {
        $db = Get-GameDb
        if ($null -eq $db) { return @() }
        return @(Invoke-DbQuery -Connection $db -Sql "SELECT Category, Direction, COUNT(*) AS Jumlah, SUM(Amount) AS Total FROM ledger GROUP BY Category, Direction ORDER BY Category, Direction;")
    } catch { return @() }
}

# Pemeliharaan WAL: kalau game.db-wal melewati batas, coba checkpoint TRUNCATE (memotong WAL ke 0
# bila tidak ada pembaca aktif). Return: string peringatan bila WAL tetap besar setelah checkpoint,
# $null bila sehat/belum ada koneksi. Silent-fail - tidak pernah melempar error.
function Invoke-DbWalMaintenance {
    param([long]$WarnBytes = 67108864)  # 64 MB
    try {
        if ($null -eq $script:GameDb) { return $null }
        $walPath = $Global:GameDbPath + "-wal"
        if (-not (Test-Path -LiteralPath $walPath)) { return $null }
        $walBytes = (Get-Item -LiteralPath $walPath -ErrorAction Stop).Length
        if ($walBytes -lt $WarnBytes) { return $null }
        # Coba potong WAL (gagal dengan tenang bila pembaca lain aktif - PASSIVE berarti)
        $null = Invoke-DbExec -Connection $script:GameDb -Sql "PRAGMA wal_checkpoint(TRUNCATE);"
        $afterBytes = 0L
        if (Test-Path -LiteralPath $walPath) { $afterBytes = (Get-Item -LiteralPath $walPath).Length }
        if ($afterBytes -ge $WarnBytes) {
            return ("WAL game.db tetap {0:N1} MB setelah checkpoint (kemungkinan ada pembaca aktif, mis. DB Browser terbuka)" -f ($afterBytes / 1MB))
        }
        return $null
    } catch { return $null }
}

# Dipakai smoke test / admin: tutup koneksi DB cermin proses ini.
function Close-GameDb {
    if ($null -ne $script:GameDb) {
        try { $null = Invoke-DbExec -Connection $script:GameDb -Sql "PRAGMA wal_checkpoint(TRUNCATE);" } catch { }
        Close-Db -Connection $script:GameDb
        $script:GameDb = $null
    }
}
