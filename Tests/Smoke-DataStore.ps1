# Smoke-DataStore.ps1 - Uji cermin SQLite Fase 1 (DataStore) di mesin nyata.
# Jalankan di Windows PowerShell 5.1 (utama):
#   powershell -NoProfile -ExecutionPolicy Bypass -File Tests\Smoke-DataStore.ps1
# Harus keluar: SMOKE RESULT: 6/6 PASS (exit code 0).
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

Close-GameDb
Write-Host ""
Write-Host ("SMOKE RESULT: $pass/$($pass + $fail) PASS") -ForegroundColor $(if ($fail -eq 0) { "Green" } else { "Red" })
exit $fail
