# Smoke-DataStore.ps1 - Uji cermin SQLite Fase 1 (DataStore) di mesin nyata.
# Jalankan di Windows PowerShell 5.1 (utama):
#   powershell -NoProfile -ExecutionPolicy Bypass -File Tests\Smoke-DataStore.ps1
# Harus keluar: SMOKE RESULT: 8/8 PASS (exit code 0).
# Catatan: uji ini pakai Data\game.db yang ASLI (bukan menghapusnya) - hanya INSERT baris uji.

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot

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
    Check "1. Modul Db.ps1 + DataStore.ps1 dimuat" $true
} catch {
    Check ("1. Modul dimuat - GAGAL: " + $_.Exception.Message) $false
    exit 1
}

# 2. Buka DB game + skema otomatis
$db = Get-GameDb
Check "2. game.db terbuka + skema dibuat/ditemukan" ($null -ne $db)

# 3. Mirror pengumuman
$stamp = [DateTime]::UtcNow.ToString("o")
Mirror-SeAnnouncement -TimeIso $stamp -Message "[SMOKE] uji mirror pengumuman"
Check "3. Mirror-SeAnnouncement tanpa error" $true

# 4. Mirror trade
$entry = [PSCustomObject]@{ Ticker = "SMOKE"; Side = "BELI"; Qty = 1.0; Price = 1.0; Trader = "smoke-test"; Sec = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds(); Time = $stamp }
Mirror-SeTrade $entry
Check "4. Mirror-SeTrade tanpa error" $true

# 5. Baris uji benar-benar masuk DB
$rows = @(Invoke-DbQuery -Connection $db -Sql "SELECT Message FROM announcements WHERE Message LIKE '%[SMOKE] uji mirror%' ORDER BY id DESC;")
$tr = @(Invoke-DbQuery -Connection $db -Sql "SELECT Ticker FROM trades WHERE Ticker = 'SMOKE' AND Trader = 'smoke-test' ORDER BY id DESC;")
Check "5. Baris uji terbaca balik (ann=$($rows.Count), trades=$($tr.Count))" ($rows.Count -ge 1 -and $tr.Count -ge 1)

# 6. Migrasi v1 tercatat sekali
$mv = [int](Invoke-DbScalar -Connection $db -Sql "SELECT COUNT(*) FROM schema_migrations WHERE version = 1;")
Check "6. schema_migrations v1 tepat 1 baris" ($mv -eq 1)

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

Close-GameDb
Write-Host ""
Write-Host ("SMOKE RESULT: $pass/$($pass + $fail) PASS") -ForegroundColor $(if ($fail -eq 0) { "Green" } else { "Red" })
exit $fail
