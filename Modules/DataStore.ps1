# DataStore.ps1 - Cermin SQLite utk data append-only (Fase 1)
# Prinsip: JSON tetap SUMBER KEBENARAN. SQLite = cermin/duplikat tulisan saja.
#   - Semua fungsi mirror WAJIB silent-fail: DB bermasalah -> game lanjut JSON-only.
#   - Meja uji: Tests\Smoke-Db.ps1 (fondasi) - tabel di sini dibuat otomatis saat koneksi pertama.
# Cakupan: Fase 1 announcements (ME + AdminGUI) + trades (Send-TradeLog); Fase 2 stock_history;
#   Fase 3a ledger (native); Fase 3b cermin dividends_payouts + receipts (antrean berstatus);
#   Opsi C: audit integritas ledger vs Money profil (anchor drift-detection, read-only);
#   Fase 5: cermin profil (laporan lintas profil) + cermin companies (registry IPO) + perawatan DB
#   (VACUUM terjadwal + checkpoint WAL lebih awal).

# Ambil nilai field dari entry JSON (hashtable ATAU PSCustomObject). $null bila tidak ada.
function Get-EntryField {
    param($Obj, [string]$Name)
    if ($null -eq $Obj) { return $null }
    try {
        if ($Obj -is [System.Collections.IDictionary]) { return $Obj[$Name] }
        $p = $Obj.PSObject.Properties[$Name]
        if ($null -eq $p) { return $null }
        return $p.Value
    } catch { return $null }
}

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
        # Fase 3b: cermin antrean berstatus - dividend_payouts.json & receipts.json.
        # PK Id -> INSERT OR REPLACE idempotent (status "Menunggu" -> "Lunas" tertimpa aman saat kirim ulang).
        $null = Invoke-DbExec -Connection $db -Sql "CREATE TABLE IF NOT EXISTS dividend_payouts (Id TEXT PRIMARY KEY, Owner TEXT, Ticker TEXT, Nominal REAL, Time TEXT, Status TEXT);"
        $null = Invoke-DbExec -Connection $db -Sql "CREATE INDEX IF NOT EXISTS idx_divpayouts_status ON dividend_payouts (Status, Time);"
        $null = Invoke-DbExec -Connection $db -Sql "CREATE TABLE IF NOT EXISTS receipts (Id TEXT PRIMARY KEY, Status TEXT, Message TEXT, Time TEXT);"
        $null = Invoke-DbExec -Connection $db -Sql "CREATE INDEX IF NOT EXISTS idx_receipts_time ON receipts (Time);"
        $existingV4 = Invoke-DbScalar -Connection $db -Sql "SELECT COUNT(*) FROM schema_migrations WHERE version = 4;"
        if ([int]$existingV4 -eq 0) {
            $null = Invoke-DbExec -Connection $db -Sql "INSERT INTO schema_migrations (version, AppliedAt) VALUES (4, @applied);" -Params @{ applied = [DateTime]::UtcNow.ToString("o") }
        }
        # Opsi C: anchor audit ledger - 1 baris per audit (checkpoint Money semua profil vs posisi ledger).
        $null = Invoke-DbExec -Connection $db -Sql "CREATE TABLE IF NOT EXISTS audit_anchor (Id INTEGER PRIMARY KEY AUTOINCREMENT, TimeIso TEXT NOT NULL, LastLedgerId INTEGER NOT NULL, MoneySum REAL NOT NULL, Note TEXT);"
        $existingV5 = Invoke-DbScalar -Connection $db -Sql "SELECT COUNT(*) FROM schema_migrations WHERE version = 5;"
        if ([int]$existingV5 -eq 0) {
            $null = Invoke-DbExec -Connection $db -Sql "INSERT INTO schema_migrations (version, AppliedAt) VALUES (5, @applied);" -Params @{ applied = [DateTime]::UtcNow.ToString("o") }
        }
        # Fase 5a: cermin profil (laporan/audit lintas profil) - JSON profil tetap sumber kebenaran.
        # PK Profile -> INSERT OR REPLACE idempotent (snapshot terbaru menimpa yang lama).
        $null = Invoke-DbExec -Connection $db -Sql "CREATE TABLE IF NOT EXISTS profile_mirror (Profile TEXT PRIMARY KEY, TimeIso TEXT NOT NULL, Money REAL NOT NULL, Holdings TEXT);"
        $existingV6 = Invoke-DbScalar -Connection $db -Sql "SELECT COUNT(*) FROM schema_migrations WHERE version = 6;"
        if ([int]$existingV6 -eq 0) {
            $null = Invoke-DbExec -Connection $db -Sql "INSERT INTO schema_migrations (version, AppliedAt) VALUES (6, @applied);" -Params @{ applied = [DateTime]::UtcNow.ToString("o") }
        }
        # Fase 5b: cermin registry IPO perusahaan (companies.json). PK Ticker -> INSERT OR REPLACE idempotent.
        $null = Invoke-DbExec -Connection $db -Sql "CREATE TABLE IF NOT EXISTS companies (Ticker TEXT PRIMARY KEY, Name TEXT, Owner TEXT, ListedAt TEXT, HargaPapan REAL, Lembar REAL, DivPaid REAL, Status TEXT);"
        $existingV7 = Invoke-DbScalar -Connection $db -Sql "SELECT COUNT(*) FROM schema_migrations WHERE version = 7;"
        if ([int]$existingV7 -eq 0) {
            $null = Invoke-DbExec -Connection $db -Sql "INSERT INTO schema_migrations (version, AppliedAt) VALUES (7, @applied);" -Params @{ applied = [DateTime]::UtcNow.ToString("o") }
        }
        # Fase 6: ledger per profil - tambah kolom Profile jika belum ada.
        $profileCols = @(Invoke-DbQuery -Connection $db -Sql "PRAGMA table_info(ledger);")
        $hasProfileCol = $false
        foreach ($col in $profileCols) { if ([string]$col.name -eq "Profile") { $hasProfileCol = $true; break } }
        if (-not $hasProfileCol) {
            $null = Invoke-DbExec -Connection $db -Sql "ALTER TABLE ledger ADD COLUMN Profile TEXT;"
        }
        $existingV8 = Invoke-DbScalar -Connection $db -Sql "SELECT COUNT(*) FROM schema_migrations WHERE version = 8;"
        if ([int]$existingV8 -eq 0) {
            $null = Invoke-DbExec -Connection $db -Sql "INSERT INTO schema_migrations (version, AppliedAt) VALUES (8, @applied);" -Params @{ applied = [DateTime]::UtcNow.ToString("o") }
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

# Fase 4: History grafik bersumber stock_history. Baca candle terakhir per ticker
# (DESC lalu di-reverse -> urut waktu naik) dalam format titik History lama:
# @{Time=TimeIso; O; H; L; C; Price=C} - kompatibel semua pembaca lama. Silent-fail (return $null).
function Get-StockHistoryDB {
    param([string]$Ticker, [int]$Limit = 1000)
    try {
        if ([string]::IsNullOrWhiteSpace($Ticker)) { return $null }
        $db = Get-GameDb
        if ($null -eq $db) { return $null }
        if ($Limit -lt 1) { $Limit = 1 }
        $rows = @(Invoke-DbQuery -Connection $db -Sql "SELECT TimeIso, O, H, L, C FROM stock_history WHERE Ticker = @t ORDER BY TimeIso DESC LIMIT @n;" -Params @{ t = [string]$Ticker; n = $Limit })
        # List+Add: $array += itu O(n^2) di PS 5.1 - 1000 titik bisa makan 1-2 detik per ticker
        $out = New-Object System.Collections.Generic.List[object]
        for ($i = $rows.Count - 1; $i -ge 0; $i--) {
            $r = $rows[$i]
            if ($null -eq $r) { continue }
            $out.Add(@{
                Time  = [string]$r.TimeIso
                O     = [double]$r.O
                H     = [double]$r.H
                L     = [double]$r.L
                C     = [double]$r.C
                Price = [double]$r.C
            })
        }
        return $out.ToArray()
    } catch { return $null }
}

# Fase 3b: cermin antrean dividen (dividend_payouts.json). Batch 1 transaksi, INSERT OR REPLACE per Id
# (idempotent - status ter-update saat dikirim ulang). Silent-fail - JSON tetap sumber kebenaran.
function Mirror-SeDivPayouts {
    param($List)
    try {
        $db = Get-GameDb
        if ($null -eq $db) { return }
        if ($null -eq $List) { return }
        $items = @($List)
        if ($items.Count -eq 0) { return }
        $null = Invoke-DbTransaction -Connection $db -Body {
            param($txDb)
            foreach ($p in $items) {
                if ($null -eq $p) { continue }
                $id = [string](Get-EntryField $p "Id")
                if ($id -eq "") { continue }
                $nom = 0.0
                try { $nomVal = Get-EntryField $p "Nominal"; if ($null -ne $nomVal) { $nom = [double]$nomVal } } catch { $nom = 0.0 }
                $null = Invoke-DbExec -Connection $txDb -Sql "INSERT OR REPLACE INTO dividend_payouts (Id, Owner, Ticker, Nominal, Time, Status) VALUES (@id, @owner, @tk, @nom, @tm, @st);" -Params @{
                    id    = $id
                    owner = [string](Get-EntryField $p "Owner")
                    tk    = [string](Get-EntryField $p "Ticker")
                    nom   = $nom
                    tm    = [string](Get-EntryField $p "Time")
                    st    = [string](Get-EntryField $p "Status")
                }
            }
        }
    } catch { }
}

# Fase 3b: cermin kuitansi beli web (receipts.json). Batch 1 transaksi, INSERT OR REPLACE per Id.
# Silent-fail - JSON tetap sumber kebenaran.
function Mirror-SeReceipts {
    param($List)
    try {
        $db = Get-GameDb
        if ($null -eq $db) { return }
        if ($null -eq $List) { return }
        $items = @($List)
        if ($items.Count -eq 0) { return }
        $null = Invoke-DbTransaction -Connection $db -Body {
            param($txDb)
            foreach ($r in $items) {
                if ($null -eq $r) { continue }
                $id = [string](Get-EntryField $r "Id")
                if ($id -eq "") { continue }
                $null = Invoke-DbExec -Connection $txDb -Sql "INSERT OR REPLACE INTO receipts (Id, Status, Message, Time) VALUES (@id, @st, @msg, @tm);" -Params @{
                    id  = $id
                    st  = [string](Get-EntryField $r "Status")
                    msg = [string](Get-EntryField $r "Message")
                    tm  = [string](Get-EntryField $r "Time")
                }
            }
        }
    } catch { }
}

# Fase 3b: retensi stock_history - hapus candle lebih tua dari KeepDays hari.
# TimeIso berisi ISO dgn offset (+07:00); julianday() SQLite menormalkan offset -> perbandingan UTC aman.
# Return: jumlah baris terhapus, atau -1 bila DB tidak tersedia/error. Silent-fail.
function Invoke-SeHistoryRetention {
    param([int]$KeepDays = 3, $Connection = $null)
    try {
        if ($KeepDays -lt 1) { $KeepDays = 1 }
        $db = $Connection
        if ($null -eq $db) { $db = Get-GameDb }
        if ($null -eq $db) { return -1 }
        $cut = [DateTime]::UtcNow.AddDays(-1.0 * $KeepDays).ToString("o")
        $n = Invoke-DbExec -Connection $db -Sql "DELETE FROM stock_history WHERE julianday(TimeIso) < julianday(@cut);" -Params @{ cut = $cut }
        return [int]$n
    } catch { return -1 }
}

# ===== BUKU BESAR (ledger) - Fase 3a, native SQLite =====
# Satu baris per arus uang: MASUK / KELUAR, dikategorikan. Dasar utk buku besar & neraca.
# Silent-fail - game lanjut tanpa ledger bila DB bermasalah.
function Add-LedgerEntry {
    param(
        [Parameter(Mandatory = $true)][string]$Category,
        [Parameter(Mandatory = $true)][ValidateSet("MASUK", "KELUAR")][string]$Direction,
        [Parameter(Mandatory = $true)][double]$Amount,
        [string]$Detail = "",
        [string]$Profile = ""
    )
    try {
        if ($Amount -le 0) { return }
        $db = Get-GameDb
        if ($null -eq $db) { return }
        $null = Invoke-DbExec -Connection $db -Sql "INSERT INTO ledger (TimeIso, Category, Direction, Amount, Detail, Profile) VALUES (@t, @c, @d, @a, @dt, @p);" -Params @{
            t  = [DateTime]::UtcNow.ToString("o")
            c  = [string]$Category
            d  = [string]$Direction
            a  = [double]$Amount
            dt = [string]$Detail
            p  = [string]$Profile
        }
    } catch { }
}

# Buku besar: N baris terakhir (urut terbaru). Filter opsional.
function Get-LedgerRecent {
    param([int]$Limit = 50, [string]$Category = "", [string]$Direction = "", [string]$Profile = "")
    try {
        $db = Get-GameDb
        if ($null -eq $db) { return @() }
        $sql = "SELECT Id, TimeIso, Category, Direction, Amount, Detail, Profile FROM ledger WHERE 1=1"
        $params = @{}
        if ($Category -ne "") { $sql += " AND Category = @c"; $params.c = [string]$Category }
        if ($Direction -ne "") { $sql += " AND Direction = @d"; $params.d = [string]$Direction }
        if ($Profile -ne "") { $sql += " AND Profile = @p"; $params.p = [string]$Profile }
        $sql += " ORDER BY Id DESC LIMIT @l;"
        $params.l = [int]$Limit
        return @(Invoke-DbQuery -Connection $db -Sql $sql -Params $params)
    } catch { return @() }
}

# Neraca: agregat per kategori + arah (SUM Amount). Basis rekap uang masuk/keluar.
function Get-LedgerSummary {
    param([string]$Profile = "")
    try {
        $db = Get-GameDb
        if ($null -eq $db) { return @() }
        $sql = "SELECT Category, Direction, COUNT(*) AS Jumlah, SUM(Amount) AS Total FROM ledger"
        $params = @{}
        if ($Profile -ne "") { $sql += " WHERE Profile = @p"; $params.p = [string]$Profile }
        $sql += " GROUP BY Category, Direction ORDER BY Category, Direction;"
        return @(Invoke-DbQuery -Connection $db -Sql $sql -Params $params)
    } catch { return @() }
}

# ===== OPSI C: AUDIT INTEGRITAS LEDGER (read-only terhadap data game) =====
# Id proyeksi uang: SUM(Money semua profil) seharusnya = MoneySum di anchor terakhir + net arus ledger
# sejak anchor itu. Selisih (drift) != 0 berarti ada perubahan uang yang TIDAK tercatat di ledger
# (atau pencatatan ganda). Satu-satunya penulisan = baris anchor baru di tabel audit_anchor.

# Id ledger terakhir (0 bila tabel kosong). Return -1 bila DB tidak tersedia/error. Silent-fail.
function Get-LedgerLastId {
    param($Connection = $null)
    try {
        $db = $Connection
        if ($null -eq $db) { $db = Get-GameDb }
        if ($null -eq $db) { return -1 }
        $v = Invoke-DbScalar -Connection $db -Sql "SELECT COALESCE(MAX(Id), 0) FROM ledger;"
        if ($null -eq $v) { return 0 }
        return [int64]$v
    } catch { return -1 }
}

# Jalankan audit: bandingkan MoneySum (jumlah Money semua profil) dengan proyeksi dari anchor terakhir.
# Audit pertama = baseline (tidak ada penilaian; anchor dibuat). Return PSCustomObject:
#   IsBaseline, Drift, Expected, MoneySum, NetSince, LastAnchorId, NewAnchorId
# $null bila DB tidak tersedia (silent-fail). Setiap pemanggilan menulis 1 baris anchor baru.
function Invoke-LedgerAudit {
    param([Parameter(Mandatory = $true)][double]$MoneySum, $Connection = $null, [string]$Note = "")
    try {
        $db = $Connection
        if ($null -eq $db) { $db = Get-GameDb }
        if ($null -eq $db) { return $null }
        $lastId = Get-LedgerLastId -Connection $db
        if ($lastId -lt 0) { return $null }
        $rows = @(Invoke-DbQuery -Connection $db -Sql "SELECT Id, LastLedgerId, MoneySum FROM audit_anchor ORDER BY Id DESC LIMIT 1;")
        $isBaseline = ($rows.Count -eq 0)
        $drift = 0.0
        $net = 0.0
        $expected = $MoneySum
        $lastAnchorId = 0
        if (-not $isBaseline) {
            $a = $rows[0]
            try { $lastAnchorId = [int64]$a.Id } catch { $lastAnchorId = 0 }
            $netVal = Invoke-DbScalar -Connection $db -Sql "SELECT COALESCE(SUM(CASE WHEN Direction = 'MASUK' THEN Amount ELSE -Amount END), 0) FROM ledger WHERE Id > @l;" -Params @{ l = [int64]$a.LastLedgerId }
            try { $net = [double]$netVal } catch { $net = 0.0 }
            try { $expected = [double]$a.MoneySum + $net } catch { $expected = $MoneySum }
            try { $drift = [Math]::Round($MoneySum - $expected, 2) } catch { $drift = 0.0 }
        }
        $newId = Invoke-DbExec -Connection $db -Sql "INSERT INTO audit_anchor (TimeIso, LastLedgerId, MoneySum, Note) VALUES (@t, @l, @m, @n);" -Params @{
            t = [DateTime]::UtcNow.ToString("o")
            l = $lastId
            m = [double]$MoneySum
            n = [string]$Note
        }
        return [PSCustomObject]@{
            IsBaseline   = $isBaseline
            Drift        = $drift
            Expected     = $expected
            MoneySum     = $MoneySum
            NetSince     = $net
            LastAnchorId = $lastAnchorId
            NewAnchorId  = $newId
        }
    } catch { return $null }
}

# ===== FASE 5a: CERMIN PROFIL (laporan & audit lintas profil) =====
# Snapshot uang + portofolio satu profil. Dipanggil Save-GameData tiap save.
# Silent-fail - JSON profil tetap sumber kebenaran.
function Mirror-SeProfile {
    param(
        [string]$Profile,
        [double]$Money = 0.0,
        $Holdings = $null,
        $Connection = $null
    )
    try {
        if ([string]::IsNullOrWhiteSpace($Profile)) { return }
        $db = $Connection
        if ($null -eq $db) { $db = Get-GameDb }
        if ($null -eq $db) { return }
        $holdJson = ""
        try {
            if ($null -ne $Holdings) {
                # Fallback: bila Compat.ps1 belum termuat (mis. harness test),
                # pakai ConvertTo-Json langsung - jangan biarkan Holdings kosong.
                if (Get-Command ConvertTo-JsonCompat -ErrorAction SilentlyContinue) {
                    $holdJson = (ConvertTo-JsonCompat $Holdings)
                } else {
                    $holdJson = ($Holdings | ConvertTo-Json -Depth 20 -Compress)
                }
            }
        } catch { $holdJson = "" }
        $null = Invoke-DbExec -Connection $db -Sql "INSERT OR REPLACE INTO profile_mirror (Profile, TimeIso, Money, Holdings) VALUES (@p, @t, @m, @h);" -Params @{
            p = [string]$Profile
            t = [DateTime]::UtcNow.ToString("o")
            m = [double]$Money
            h = [string]$holdJson
        }
    } catch { }
}

# Baca cermin profil: semua baris (utk laporan lintas profil). Silent-fail -> @().
function Get-ProfileMirrorAll {
    param($Connection = $null)
    try {
        $db = $Connection
        if ($null -eq $db) { $db = Get-GameDb }
        if ($null -eq $db) { return @() }
        return @(Invoke-DbQuery -Connection $db -Sql "SELECT Profile, TimeIso, Money, Holdings FROM profile_mirror ORDER BY Profile;")
    } catch { return @() }
}

# ===== FASE 5b: CERMIN COMPANIES (registry IPO) =====
# Kirim ulang seluruh daftar companies.json. Batch 1 transaksi, INSERT OR REPLACE
# per Ticker -> idempotent. Silent-fail - companies.json tetap sumber kebenaran.
function Mirror-SeCompanies {
    param($Companies, $Connection = $null)
    try {
        if ($null -eq $Companies) { return }
        $db = $Connection
        if ($null -eq $db) { $db = Get-GameDb }
        if ($null -eq $db) { return }
        $list = @($Companies)
        if ($list.Count -eq 0) { return }
        $null = Invoke-DbTransaction -Connection $db -Body {
            param($txDb)
            foreach ($c in $list) {
                if ($null -eq $c) { continue }
                $null = Invoke-DbExec -Connection $txDb -Sql "INSERT OR REPLACE INTO companies (Ticker, Name, Owner, ListedAt, HargaPapan, Lembar, DivPaid, Status) VALUES (@Ticker, @Name, @Owner, @ListedAt, @HargaPapan, @Lembar, @DivPaid, @Status);" -Params @{
                    Ticker     = [string](Get-EntryField $c "Ticker")
                    Name       = [string](Get-EntryField $c "Name")
                    Owner      = [string](Get-EntryField $c "Owner")
                    ListedAt   = [string](Get-EntryField $c "ListedAt")
                    HargaPapan = [double](Get-EntryField $c "HargaPapan")
                    Lembar     = [double](Get-EntryField $c "Lembar")
                    DivPaid    = [double](Get-EntryField $c "DivPaid")
                    Status     = [string](Get-EntryField $c "Status")
                }
            }
        }
    } catch { }
}

# Baca cermin companies: semua baris (utk laporan). Silent-fail -> @().
function Get-CompaniesDB {
    param($Connection = $null)
    try {
        $db = $Connection
        if ($null -eq $db) { $db = Get-GameDb }
        if ($null -eq $db) { return @() }
        return @(Invoke-DbQuery -Connection $db -Sql "SELECT Ticker, Name, Owner, ListedAt, HargaPapan, Lembar, DivPaid, Status FROM companies ORDER BY Ticker;")
    } catch { return @() }
}

# ===== FASE 5c: PERAWATAN DB (VACUUM terjadwal) =====
# Retensi menghapus baris stock_history tiap jam, tapi file .db tidak menyusut
# tanpa VACUUM. VACUUM mahal -> maks 1x per 24 jam DAN hanya bila freelist
# layak (> 2000 halaman ~ 8 MB). Return: string laporan, $null bila tidak jalan.
function Invoke-DbVacuumMaintenance {
    param([int]$MinFreePages = 2000, [double]$MinHours = 24.0)
    try {
        if ($null -eq $script:GameDb) { return $null }
        $now = [DateTime]::UtcNow
        if ($null -eq $script:DbVacuumLast) { $script:DbVacuumLast = $now }
        if (($now - $script:DbVacuumLast).TotalHours -lt $MinHours) { return $null }
        $free = Invoke-DbScalar -Connection $script:GameDb -Sql "PRAGMA freelist_count;"
        $freeN = 0
        try { $freeN = [int]$free } catch { $freeN = 0 }
        if ($freeN -lt $MinFreePages) { $script:DbVacuumLast = $now; return $null }
        $before = 0L
        try { $before = (Get-Item -LiteralPath $Global:GameDbPath -ErrorAction Stop).Length } catch { }
        $null = Invoke-DbExec -Connection $script:GameDb -Sql "VACUUM;"
        $script:DbVacuumLast = $now
        $after = 0L
        try { $after = (Get-Item -LiteralPath $Global:GameDbPath -ErrorAction Stop).Length } catch { }
        return ("VACUUM: freelist {0} halaman dibersihkan, {1:N2} MB -> {2:N2} MB" -f $freeN, ($before / 1MB), ($after / 1MB))
    } catch { return $null }
}

# Pemeliharaan WAL: kalau game.db-wal melewati batas, coba checkpoint TRUNCATE (memotong WAL ke 0
# bila tidak ada pembaca aktif). Return: string peringatan bila WAL tetap besar setelah checkpoint,
# $null bila sehat/belum ada koneksi. Silent-fail - tidak pernah melempar error.
function Invoke-DbWalMaintenance {
    param([long]$WarnBytes = 67108864, [long]$CheckpointBytes = 8388608)  # peringatan 64 MB, coba potong mulai 8 MB
    try {
        if ($null -eq $script:GameDb) { return $null }
        $walPath = $Global:GameDbPath + "-wal"
        if (-not (Test-Path -LiteralPath $walPath)) { return $null }
        $walBytes = (Get-Item -LiteralPath $walPath -ErrorAction Stop).Length
        if ($walBytes -lt $CheckpointBytes) { return $null }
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
