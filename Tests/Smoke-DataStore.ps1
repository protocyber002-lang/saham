# Smoke-DataStore.ps1 - Uji cermin SQLite dengan database temporary.
# Jalankan di Windows PowerShell 5.1 (utama):
#   powershell -NoProfile -ExecutionPolicy Bypass -File Tests\Smoke-DataStore.ps1
# Harus keluar: SMOKE RESULT: 25/25 PASS (exit code 0).

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$smokeRoot = Join-Path ([IO.Path]::GetTempPath()) ("saham-datastore-" + [Guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $smokeRoot -Force

$pass = 0
$fail = 0
function Check($name, $cond) {
    if ($cond) {
        Write-Host ("PASS: " + $name) -ForegroundColor Green
        $script:pass++
    } else {
        Write-Host ("FAIL: " + $name) -ForegroundColor Red
        $script:fail++
    }
}

Write-Host ("PowerShell: " + $PSVersionTable.PSVersion.ToString() + " | Proses 64-bit: " + [Environment]::Is64BitProcess)

# 1. Muat modul (Db + DataStore)
try {
    . (Join-Path $repoRoot "Modules\Db.ps1")
    . (Join-Path $repoRoot "Modules\DataStore.ps1")
    . (Join-Path $repoRoot "Core\Compat.ps1")
    $Global:GameDbPath = Join-Path $smokeRoot 'game.db'
    Check "1. Modul Db.ps1 + DataStore.ps1 + Compat.ps1 dimuat" $true
} catch {
    Check ("1. Modul dimuat - GAGAL: " + $_.Exception.Message) $false
    exit 1
}

# 2. Buka DB game + skema otomatis
$db = Get-GameDb
Check "2. game.db terbuka + skema dibuat/ditemukan" ($null -ne $db)

# 3. Mirror pengumuman legacy + MirrorKey idempotent + konflik ditolak
$stamp = [DateTime]::UtcNow.ToString("o")
$annLegacyOk = Mirror-SeAnnouncement -TimeIso $stamp -Message "[SMOKE] uji mirror pengumuman"
$annKeyedOk = Mirror-SeAnnouncement -TimeIso $stamp -Message "[SMOKE] uji mirror keyed" -MirrorKey 'smoke-ann-key'
$annRetryOk = Mirror-SeAnnouncement -TimeIso $stamp -Message "[SMOKE] uji mirror keyed" -MirrorKey 'SMOKE-ANN-KEY'
$annConflictOk = Mirror-SeAnnouncement -TimeIso $stamp -Message "[SMOKE] konflik" -MirrorKey 'smoke-ann-key'
$annKeyRows = @(Invoke-DbQuery -Connection $db -Sql "SELECT Message FROM announcements WHERE MirrorKey = @k;" -Params @{ k = 'smoke-ann-key' })
Check "3. Mirror-SeAnnouncement legacy + idempotent + conflict" ($annLegacyOk -and $annKeyedOk -and $annRetryOk -and -not $annConflictOk -and $annKeyRows.Count -eq 1 -and $annKeyRows[0].Message -eq '[SMOKE] uji mirror keyed')

# 4. Mirror trade legacy + MirrorKey idempotent + konflik ditolak
$entry = [PSCustomObject]@{ Ticker = "SMOKE"; Side = "BELI"; Qty = 1.0; Price = 1.0; Trader = "smoke-test"; Sec = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds(); Time = $stamp }
$tradeLegacyOk = Mirror-SeTrade $entry
$null = $entry | Add-Member -NotePropertyName MirrorKey -NotePropertyValue 'smoke-trade-key' -Force
$tradeKeyedOk = Mirror-SeTrade $entry
$tradeRetryOk = Mirror-SeTrade $entry
$conflictEntry = $entry.PSObject.Copy()
$conflictEntry.Price = 2.0
$tradeConflictOk = Mirror-SeTrade $conflictEntry
$tradeKeyRows = @(Invoke-DbQuery -Connection $db -Sql "SELECT Price FROM trades WHERE MirrorKey = @k;" -Params @{ k = 'smoke-trade-key' })
Check "4. Mirror-SeTrade legacy + idempotent + conflict" ($tradeLegacyOk -and $tradeKeyedOk -and $tradeRetryOk -and -not $tradeConflictOk -and $tradeKeyRows.Count -eq 1 -and [double]$tradeKeyRows[0].Price -eq 1.0)

# 5. Baris uji benar-benar masuk DB
$rows = @(Invoke-DbQuery -Connection $db -Sql "SELECT Message FROM announcements WHERE Message LIKE '%[SMOKE] uji mirror%' ORDER BY id DESC;")
$tr = @(Invoke-DbQuery -Connection $db -Sql "SELECT Ticker FROM trades WHERE Ticker = 'SMOKE' AND Trader = 'smoke-test' ORDER BY id DESC;")
Check "5. Baris uji terbaca balik (ann=$($rows.Count), trades=$($tr.Count))" ($rows.Count -ge 2 -and $tr.Count -ge 2)

# 6. Migrasi v1/v9 dan unique MirrorKey index tercatat sekali
$mv = [int](Invoke-DbScalar -Connection $db -Sql "SELECT COUNT(*) FROM schema_migrations WHERE version = 1;")
$mv9 = [int](Invoke-DbScalar -Connection $db -Sql "SELECT COUNT(*) FROM schema_migrations WHERE version = 9;")
$idxA = [int](Invoke-DbScalar -Connection $db -Sql "SELECT COUNT(*) FROM sqlite_master WHERE type = 'index' AND name = 'idx_announcements_mirrorkey';")
$idxT = [int](Invoke-DbScalar -Connection $db -Sql "SELECT COUNT(*) FROM sqlite_master WHERE type = 'index' AND name = 'idx_trades_mirrorkey';")
Check "6. schema v1/v9 + MirrorKey indexes" ($mv -eq 1 -and $mv9 -eq 1 -and $idxA -eq 1 -and $idxT -eq 1)

# 7. Mirror candle OHLC (Fase 2) - batch 2 candle, baca balik
$candles = @(
    @{ Ticker = 'SMOKE'; MinuteKey = '202612190001'; TimeIso = $stamp; O = 100.0; H = 105.0; L = 99.0; C = 103.0 },
    @{ Ticker = 'SMOKE'; MinuteKey = '202612190002'; TimeIso = $stamp; O = 103.0; H = 104.0; L = 101.0; C = 102.0 }
)
Mirror-SeCandles $candles
$ch = @(Invoke-DbQuery -Connection $db -Sql "SELECT Ticker, MinuteKey, O, H, L, C FROM stock_history WHERE Ticker = 'SMOKE' ORDER BY MinuteKey;")
Check "7. Mirror-SeCandles: 2 candle masuk" ($ch.Count -ge 2)
Check "7b. Nilai OHLC benar" ([double]$ch[0].O -eq 100.0 -and [double]$ch[0].H -eq 105.0 -and [double]$ch[$ch.Count - 1].C -eq 102.0)

# 8. Idempotent: kirim ulang candle sama -> tidak duplikat (INSERT OR REPLACE)
Mirror-SeCandles $candles
$cnt = [int](Invoke-DbScalar -Connection $db -Sql "SELECT COUNT(*) FROM stock_history WHERE Ticker = 'SMOKE';")
Check "8. Kirim ulang idempotent (tetap $cnt baris)" ($cnt -eq 2)

# 9. Buku besar (ledger, v3): tulis masuk/keluar, baca balik, ringkasan neraca
# Bersihkan baris uji dari run sebelumnya (tes ini boleh diulang) - hanya baris uji SMOKE_ yang disentuh
$null = Invoke-DbExec -Connection $db -Sql "DELETE FROM ledger WHERE Category LIKE 'SMOKE_%';"
Add-LedgerEntry -Category 'SMOKE_Masuk' -Direction 'MASUK' -Amount 500000.0 -Detail 'uji masuk'
Add-LedgerEntry -Category 'SMOKE_Keluar' -Direction 'KELUAR' -Amount 150000.0 -Detail 'uji keluar'
$led = @(Get-LedgerRecent -Limit 10)
$ledMasuk = @($led | Where-Object { $_.Category -eq 'SMOKE_Masuk' })
$ledKeluar = @($led | Where-Object { $_.Category -eq 'SMOKE_Keluar' })
Check "9. Ledger: baris masuk+keluar terbaca balik" ($ledMasuk.Count -ge 1 -and $ledKeluar.Count -ge 1 -and [double]$ledMasuk[0].Amount -eq 500000.0)
$sum = @(Get-LedgerSummary)
$sumMasuk = @($sum | Where-Object { $_.Category -eq 'SMOKE_Masuk' -and $_.Direction -eq 'MASUK' })
$sumKeluar = @($sum | Where-Object { $_.Category -eq 'SMOKE_Keluar' -and $_.Direction -eq 'KELUAR' })
Check "9b. Neraca: ringkasan per kategori (masuk Rp 500rb, keluar Rp 150rb)" ($sumMasuk.Count -eq 1 -and [double]$sumMasuk[0].Total -eq 500000.0 -and $sumKeluar.Count -eq 1 -and [double]$sumKeluar[0].Total -eq 150000.0)

# 10. Cermin antrean dividen (Fase 3b): 2 payout masuk + baca balik
$stampD = [DateTime]::UtcNow.ToString("o")
$idA = "smoke-div-aaa"
$idB = "smoke-div-bbb"
$pays = @(
    [PSCustomObject]@{ Id = $idA; Owner = "smoke-profil"; Ticker = "SMOKE"; Nominal = 250000.0; Time = $stampD; Status = "Menunggu" },
    [PSCustomObject]@{ Id = $idB; Owner = "smoke-profil"; Ticker = "SMOKE"; Nominal = 75000.0; Time = $stampD; Status = "Menunggu" }
)
Mirror-SeDivPayouts $pays
$dp = @(Invoke-DbQuery -Connection $db -Sql "SELECT Id, Owner, Ticker, Nominal, Status FROM dividend_payouts WHERE Id LIKE 'smoke-div-%' ORDER BY Id;")
Check "10. Mirror-SeDivPayouts: 2 payout masuk" ($dp.Count -eq 2 -and [double]$dp[0].Nominal -eq 250000.0)

# 10b. Idempotent + update status: kirim ulang dgn Status Lunas -> tetap 2 baris, status berubah
$pays[0].Status = "Lunas"
Mirror-SeDivPayouts $pays
$dp2 = @(Invoke-DbQuery -Connection $db -Sql "SELECT Id, Status FROM dividend_payouts WHERE Id = @id;" -Params @{ id = $idA })
Check "10b. Kirim ulang payout idempotent + status Lunas tertimpa" ($dp2.Count -eq 1 -and [string]$dp2[0].Status -eq "Lunas")

# 11. Cermin kuitansi (Fase 3b): 2 receipt masuk (entry bentuk hashtable, seperti Add-Receipt)
$recs = @(
    @{ Id = "smoke-rcp-1"; Status = "Executed"; Message = "uji kuitansi 1"; Time = $stampD },
    @{ Id = "smoke-rcp-2"; Status = "Held"; Message = "uji kuitansi 2"; Time = $stampD }
)
Mirror-SeReceipts $recs
$rc = @(Invoke-DbQuery -Connection $db -Sql "SELECT Id, Status FROM receipts WHERE Id LIKE 'smoke-rcp-%' ORDER BY Id;")
Check "11. Mirror-SeReceipts (hashtable): 2 receipt masuk" ($rc.Count -eq 2)

# 11b. Idempotent + update status receipt
$recs[1].Status = "Executed"
Mirror-SeReceipts $recs
$rcN = [int](Invoke-DbScalar -Connection $db -Sql "SELECT COUNT(*) FROM receipts WHERE Id LIKE 'smoke-rcp-%';")
$st2 = [string](Invoke-DbScalar -Connection $db -Sql "SELECT Status FROM receipts WHERE Id = 'smoke-rcp-2';")
Check "11b. Kirim ulang receipt idempotent (tetap $rcN baris, status ter-update)" ($rcN -eq 2 -and $st2 -eq "Executed")

# 12. Retensi stock_history (Fase 3b): DB uji TERPISAH - baris lama (>3 hari) terhapus, baru tetap
$retDb = $null
try {
    $retPath = Join-Path $smokeRoot 'sqlite_smoke_retention.db'
    foreach ($extra in @("$retPath-wal", "$retPath-shm")) { if (Test-Path $extra) { Remove-Item $extra -Force -ErrorAction SilentlyContinue } }
    if (Test-Path $retPath) { Remove-Item $retPath -Force -ErrorAction SilentlyContinue }
    $retDb = Open-Db -Path $retPath
    $null = Invoke-DbExec -Connection $retDb -Sql "CREATE TABLE stock_history (Ticker TEXT NOT NULL, MinuteKey TEXT NOT NULL, TimeIso TEXT NOT NULL, O REAL NOT NULL, H REAL NOT NULL, L REAL NOT NULL, C REAL NOT NULL, PRIMARY KEY (Ticker, MinuteKey));"
    $oldIso = [DateTime]::UtcNow.AddDays(-5).ToString("o")
    $newIso = [DateTime]::UtcNow.ToString("o")
    $null = Invoke-DbExec -Connection $retDb -Sql "INSERT INTO stock_history (Ticker, MinuteKey, TimeIso, O, H, L, C) VALUES ('SMOKERET', 'old', @t, 1, 1, 1, 1);" -Params @{ t = $oldIso }
    $null = Invoke-DbExec -Connection $retDb -Sql "INSERT INTO stock_history (Ticker, MinuteKey, TimeIso, O, H, L, C) VALUES ('SMOKERET', 'new', @t, 1, 1, 1, 1);" -Params @{ t = $newIso }
    $del = Invoke-SeHistoryRetention -KeepDays 3 -Connection $retDb
    $left = [int](Invoke-DbScalar -Connection $retDb -Sql "SELECT COUNT(*) FROM stock_history WHERE Ticker = 'SMOKERET';")
    Check "12. Retensi: baris >3 hari terhapus ($del), baris baru tersisa ($left)" ($del -eq 1 -and $left -eq 1)
    Close-Db -Connection $retDb
    $retDb = $null
    if (Test-Path $retPath) { Remove-Item $retPath -Force -ErrorAction SilentlyContinue }
    foreach ($extra in @("$retPath-wal", "$retPath-shm")) { if (Test-Path $extra) { Remove-Item $extra -Force -ErrorAction SilentlyContinue } }
} catch {
    Check ("12. Retensi - GAGAL: " + $_.Exception.Message) $false
    if ($null -ne $retDb) { try { Close-Db -Connection $retDb } catch { } }
}

# 13. Ketahanan: mirror list kosong / $null tidak melempar error (silent-fail)
$safe = $true
try {
    Mirror-SeDivPayouts $null
    Mirror-SeDivPayouts @()
    Mirror-SeReceipts $null
    Mirror-SeReceipts @()
    # koneksi dummy -> Invoke-DbExec melempar -> tertangani -> return -1 (game.db asli TIDAK disentuh)
    $delFail = Invoke-SeHistoryRetention -KeepDays 3 -Connection (New-Object PSObject)
    if ($delFail -ne -1) { $safe = $false }
} catch { $safe = $false }
Check "13. Mirror kosong/null + retensi koneksi rusak silent-fail (return -1)" $safe

# 14. Audit ledger (Opsi C): DB uji TERPISAH - baseline, net terproyeksi, drift terdeteksi, silent-fail
$audDb = $null
try {
    $audPath = Join-Path $smokeRoot 'sqlite_smoke_audit.db'
    foreach ($extra in @("$audPath-wal", "$audPath-shm")) { if (Test-Path $extra) { Remove-Item $extra -Force -ErrorAction SilentlyContinue } }
    if (Test-Path $audPath) { Remove-Item $audPath -Force -ErrorAction SilentlyContinue }
    $audDb = Open-Db -Path $audPath
    $null = Invoke-DbExec -Connection $audDb -Sql "CREATE TABLE ledger (Id INTEGER PRIMARY KEY AUTOINCREMENT, TimeIso TEXT NOT NULL, Category TEXT NOT NULL, Direction TEXT NOT NULL, Amount REAL NOT NULL, Detail TEXT);"
    $null = Invoke-DbExec -Connection $audDb -Sql "CREATE TABLE audit_anchor (Id INTEGER PRIMARY KEY AUTOINCREMENT, TimeIso TEXT NOT NULL, LastLedgerId INTEGER NOT NULL, MoneySum REAL NOT NULL, Note TEXT);"
    $isoA = [DateTime]::UtcNow.ToString("o")
    $null = Invoke-DbExec -Connection $audDb -Sql "INSERT INTO ledger (TimeIso, Category, Direction, Amount, Detail) VALUES (@t, 'SMOKE_Audit', 'MASUK', 100.0, 'uji masuk');" -Params @{ t = $isoA }
    $r1 = Invoke-LedgerAudit -MoneySum 100.0 -Connection $audDb
    Check "14. Audit pertama = baseline (tanpa penilaian, drift 0)" ($null -ne $r1 -and $r1.IsBaseline -and [double]$r1.Drift -eq 0.0)
    $null = Invoke-DbExec -Connection $audDb -Sql "INSERT INTO ledger (TimeIso, Category, Direction, Amount, Detail) VALUES (@t, 'SMOKE_Audit', 'MASUK', 50.0, 'uji masuk 2');" -Params @{ t = $isoA }
    $r2 = Invoke-LedgerAudit -MoneySum 150.0 -Connection $audDb
    Check "14b. Audit ke-2: net +50 terproyeksi, drift 0" ($null -ne $r2 -and (-not $r2.IsBaseline) -and [double]$r2.NetSince -eq 50.0 -and [double]$r2.Drift -eq 0.0)
    $r3 = Invoke-LedgerAudit -MoneySum 120.0 -Connection $audDb
    Check "14c. Uang hilang Rp 30 terdeteksi (drift -30)" ($null -ne $r3 -and [double]$r3.Drift -eq -30.0)
    $r4 = Invoke-LedgerAudit -MoneySum 1.0 -Connection (New-Object PSObject)
    Check "14d. Audit koneksi rusak silent-fail (return null)" ($null -eq $r4)
    Close-Db -Connection $audDb
    $audDb = $null
    if (Test-Path $audPath) { Remove-Item $audPath -Force -ErrorAction SilentlyContinue }
    foreach ($extra in @("$audPath-wal", "$audPath-shm")) { if (Test-Path $extra) { Remove-Item $extra -Force -ErrorAction SilentlyContinue } }
} catch {
    Check ("14. Audit - GAGAL: " + $_.Exception.Message) $false
    if ($null -ne $audDb) { try { Close-Db -Connection $audDb } catch { } }
}

# 15. Fase 4: roundtrip Get-StockHistoryDB - tulis 2 candle, baca balik urut waktu naik
try {
    $isoH1 = [DateTime]::UtcNow.AddMinutes(-2).ToString("o")
    $isoH2 = [DateTime]::UtcNow.AddMinutes(-1).ToString("o")
    Mirror-SeCandles @(
        @{ Ticker = "SMOKEHIST"; MinuteKey = "smokeh-1"; TimeIso = $isoH1; O = 10.0; H = 12.0; L = 9.0; C = 11.0 }
        @{ Ticker = "SMOKEHIST"; MinuteKey = "smokeh-2"; TimeIso = $isoH2; O = 11.0; H = 13.0; L = 10.5; C = 12.5 }
    )
    $hist = Get-StockHistoryDB -Ticker "SMOKEHIST" -Limit 10
    $histArr = @($hist)
    $okHist = ($histArr.Count -eq 2 -and [double]$histArr[0].C -eq 11.0 -and [double]$histArr[1].C -eq 12.5 -and [double]$histArr[1].Price -eq 12.5)
    Check "15. Get-StockHistoryDB roundtrip (2 candle urut waktu, Price=C)" $okHist
} catch {
    Check ("15. Get-StockHistoryDB - GAGAL: " + $_.Exception.Message) $false
}

# 16. Fase 5a: roundtrip Mirror-SeProfile - snapshot profil masuk + kirim ulang idempotent
try {
    Mirror-SeProfile -Profile "SMOKE_PROF" -Money 12345.5 -Holdings @{ AAPL = @{ Shares = 50; AvgPrice = 156.0 } }
    Mirror-SeProfile -Profile "SMOKE_PROF" -Money 12345.5 -Holdings @{ AAPL = @{ Shares = 50; AvgPrice = 156.0 } }
    $pm = @(Get-ProfileMirrorAll | Where-Object { $_.Profile -eq "SMOKE_PROF" })
    $okPm = ($pm.Count -eq 1 -and [double]$pm[0].Money -eq 12345.5 -and ([string]$pm[0].Holdings).Contains("AAPL"))
    if (-not $okPm) {
        # Diagnostik: cetak nilai aktual agar penyebab FAIL terlihat (count / Money / Holdings)
        $det = "count=" + $pm.Count
        if ($pm.Count -ge 1) {
            $det += (" money=" + $pm[0].Money + " holdings=[" + [string]$pm[0].Holdings + "]")
        }
        Check ("16. Mirror-SeProfile roundtrip - GAGAL (" + $det + ")") $false
    } else {
        Check "16. Mirror-SeProfile roundtrip (1 baris idempotent, Money + Holdings)" $true
    }
} catch {
    Check ("16. Mirror-SeProfile - GAGAL: " + $_.Exception.Message) $false
}

# 17. Fase 5b: roundtrip Mirror-SeCompanies - 2 perusahaan + kirim ulang idempotent
try {
    Mirror-SeCompanies @(
        @{ Ticker = "SMOKECO"; Name = "Smoke Corp"; Owner = "SMOKE_PROF"; ListedAt = [DateTime]::UtcNow.ToString("o"); HargaPapan = 500.0; Lembar = 1000.0; DivPaid = 0.0; Status = "Aktif" }
        @{ Ticker = "SMOKECO2"; Name = "Smoke Two"; Owner = "SMOKE_PROF"; ListedAt = [DateTime]::UtcNow.ToString("o"); HargaPapan = 250.0; Lembar = 500.0; DivPaid = 10.0; Status = "Aktif" }
    )
    Mirror-SeCompanies @(
        @{ Ticker = "SMOKECO"; Name = "Smoke Corp"; Owner = "SMOKE_PROF"; ListedAt = [DateTime]::UtcNow.ToString("o"); HargaPapan = 500.0; Lembar = 1000.0; DivPaid = 0.0; Status = "Aktif" }
        @{ Ticker = "SMOKECO2"; Name = "Smoke Two"; Owner = "SMOKE_PROF"; ListedAt = [DateTime]::UtcNow.ToString("o"); HargaPapan = 250.0; Lembar = 500.0; DivPaid = 10.0; Status = "Aktif" }
    )
    $c1 = @(Get-CompaniesDB | Where-Object { $_.Ticker -eq "SMOKECO" })
    $c2 = @(Get-CompaniesDB | Where-Object { $_.Ticker -eq "SMOKECO2" })
    $okCo = ($c1.Count -eq 1 -and $c2.Count -eq 1 -and [double]$c1[0].HargaPapan -eq 500.0 -and [string]$c2[0].Name -eq "Smoke Two" -and [double]$c2[0].DivPaid -eq 10.0)
    Check "17. Mirror-SeCompanies roundtrip (idempotent, nilai benar)" $okCo
} catch {
    Check ("17. Mirror-SeCompanies - GAGAL: " + $_.Exception.Message) $false
}

# 18. Fase 5c: perawatan DB - wal maintenance & vacuum maintenance silent-fail + parameter baru
try {
    $w1 = Invoke-DbWalMaintenance  # parameter default (coba potong mulai 8 MB)
    $v1 = Invoke-DbVacuumMaintenance -MinHours 24.0  # < 24 jam sejak start -> tidak jalan, silent
    $v2 = Invoke-DbVacuumMaintenance -MinHours 0.0 -MinFreePages 99999999  # freelist tak tercapai -> tidak jalan
    Check "18. Perawatan DB silent-fail (wal + vacuum tidak melempar error)" ($null -ne $w1 -eq $false -and $null -eq $v1 -and $null -eq $v2)
} catch {
    Check ("18. Perawatan DB - GAGAL: " + $_.Exception.Message) $false
}

Close-GameDb
Remove-Item -LiteralPath $smokeRoot -Recurse -Force -ErrorAction SilentlyContinue
Write-Host ""
Write-Host ("SMOKE RESULT: $pass/$($pass + $fail) PASS") -ForegroundColor $(if ($fail -eq 0) { "Green" } else { "Red" })
exit $fail
