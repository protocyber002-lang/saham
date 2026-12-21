# Repair-StocksJson.ps1 - bangun ulang Data\stocks.json yang korup/hilang.
# Sumber data:
#   1. SQLite stock_history  -> harga terakhir (candle terbaru per ticker)
#   2. stocks.json.bak korup -> salvage pasangan Ticker/Name (jika mungkin)
#   3. companies (DB cermin) -> nama + status IPO pemain (IsPlayer/Owner/DivPaid)
# WAJIB: game harus MATI total dulu (ME tidak boleh memegang lock).
# Jalankan:
#   powershell -NoProfile -ExecutionPolicy Bypass -File Tools\Repair-StocksJson.ps1 -DryRun   # lihat rencana
#   powershell -NoProfile -ExecutionPolicy Bypass -File Tools\Repair-StocksJson.ps1 -Force    # tulis ulang
param(
    [switch]$DryRun,
    [switch]$Force
)
$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot "Modules\Storage.ps1")
. (Join-Path $repoRoot "Modules\Db.ps1")
. (Join-Path $repoRoot "Modules\DataStore.ps1")
. (Join-Path $repoRoot "Core\Compat.ps1")

$stocksPath = Join-Path $repoRoot "Data\stocks.json"

Write-Host "=== Repair stocks.json (sumber: SQLite stock_history + companies) ==="

# 0. Guard: ME jangan berjalan (file bisa ditimpa balik saat repair)
$pidPath = Join-Path $repoRoot "Data\market_engine.pid"
if (Test-Path $pidPath) {
    try {
        $raw = [System.IO.File]::ReadAllText($pidPath).Trim()
        $mePid = [int]($raw -split '\|')[0]
        $p = Get-Process -Id $mePid -ErrorAction SilentlyContinue
        if ($null -ne $p) {
            Write-Host "[STOP] MarketEngine masih HIDUP (PID $mePid). Matikan game dulu (Restart Center -> Matikan Semua), lalu ulangi." -ForegroundColor Red
            exit 1
        }
    } catch { }
}

# 1. Buka DB
$db = Get-GameDb
if ($null -eq $db) {
    Write-Host "[GAGAL] Data\game.db tidak bisa dibuka. Perbaiki DB dulu (Tests\Smoke-Db.ps1)." -ForegroundColor Red
    exit 1
}

# 2. Ambil ticker + harga terakhir dari stock_history
$tickers = @()
try { $tickers = @(Invoke-DbQuery -Connection $db -Sql "SELECT DISTINCT Ticker FROM stock_history ORDER BY Ticker;") } catch { }
if ($tickers.Count -eq 0) {
    Write-Host "[GAGAL] Tabel stock_history kosong - tidak ada sumber harga. Hubungi pengembang." -ForegroundColor Red
    exit 1
}
$priceMap = @{}
foreach ($t in $tickers) {
    $tk = [string]$t.Ticker
    try {
        $row = @(Invoke-DbQuery -Connection $db -Sql "SELECT C, TimeIso FROM stock_history WHERE Ticker = @t ORDER BY TimeIso DESC LIMIT 1;" -Params @{ t = $tk })
        if ($row.Count -gt 0) { $priceMap[$tk] = [double]$row[0].C }
    } catch { }
}
Close-GameDb
if ($priceMap.Count -eq 0) {
    Write-Host "[GAGAL] Tidak ada candle valid di stock_history." -ForegroundColor Red
    exit 1
}
Write-Host ("Harga dari DB: {0} ticker (contoh: {1})" -f $priceMap.Count, (($priceMap.GetEnumerator() | Select-Object -First 3 | ForEach-Object { "{0}=Rp {1:N0}" -f $_.Key, $_.Value }) -join ", "))

# 3. Salvage nama dari stocks.json / .bak yang korup (regex tahan korupsi)
$nameMap = @{}
foreach ($srcPath in @($stocksPath, "$stocksPath.bak")) {
    if (-not (Test-Path $srcPath)) { continue }
    try {
        $raw = [System.IO.File]::ReadAllText($srcPath)
        # pasangan Ticker/Name tahan korupsi: per objek (chunk antara { dan })
        foreach ($chunk in ($raw -split '[{}]')) {
            if ($chunk.Length -lt 4) { continue }
            $mt = [regex]::Match($chunk, '"Ticker"\s*:\s*"(?<t>[A-Za-z0-9_]+)"')
            $mn = [regex]::Match($chunk, '"Name"\s*:\s*"(?<n>[^"]+)"')
            if ($mt.Success -and $mn.Success) {
                $tk = $mt.Groups['t'].Value
                $nm = $mn.Groups['n'].Value
                if ($tk -and $nm -and (-not $nameMap.ContainsKey($tk))) { $nameMap[$tk] = $nm }
            }
        }
    } catch { }
}

# 4. Status IPO pemain dari cermin companies (IsPlayer/Owner/DivPaid)
$compMap = @{}
try {
    $db2 = Get-GameDb
    if ($null -ne $db2) {
        foreach ($c in @(Get-CompaniesDB -Connection $db2)) {
            $compMap[[string]$c.Ticker] = @{ Owner = [string]$c.Owner; DivPaid = [double]$c.DivPaid }
        }
        Close-GameDb
    }
} catch { }

# 5. Susun daftar saham ringan (tanpa History - mode DB)
$stocks = New-Object System.Collections.Generic.List[object]
foreach ($tk in @($priceMap.Keys | Sort-Object)) {
    $nm = $tk
    if ($nameMap.ContainsKey($tk) -and $nameMap[$tk]) { $nm = $nameMap[$tk] }
    $entry = @{
        Ticker = $tk; Name = $nm; Price = [Math]::Round($priceMap[$tk], 2)
        Trend = 0; TrendTimeLeft = 0
    }
    if ($compMap.ContainsKey($tk)) {
        $entry.IsPlayer = $true
        $entry.Owner = $compMap[$tk].Owner
        $entry.DivPool = 0.0
        $entry.DivPaid = $compMap[$tk].DivPaid
    }
    $stocks.Add($entry)
}
Write-Host ("Rencana: {0} saham akan ditulis ke stocks.json (tanpa History - candle tinggal di DB)." -f $stocks.Count)
foreach ($s in $stocks) {
    $tag = ""
    if ($s.ContainsKey('IsPlayer')) { $tag = " [IPO pemain: owner=$($s.Owner)]" }
    Write-Host ("  {0,-10} Rp {1,12:N2}  {2}{3}" -f $s.Ticker, $s.Price, $s.Name, $tag)
}

if ($DryRun -or -not $Force) {
    Write-Host ""
    Write-Host "DRY RUN - belum menulis. Tambahkan -Force untuk menulis ulang stocks.json."
    exit 0
}

# 6. Arsipkan file korup lalu tulis ulang
if (Test-Path $stocksPath) {
    $arch = "$stocksPath.korup_" + (Get-Date -Format "yyyyMMdd_HHmmss")
    Copy-Item $stocksPath $arch -Force
    Write-Host ("File korup diarsipkan ke: " + $arch)
}
$ok = Write-JsonSafe $stocksPath $stocks.ToArray() 5
if ($ok) {
    Write-Host "SELESAI: stocks.json ditulis ulang. Jalankan RESTART SEMUA di Restart Center." -ForegroundColor Green
} else {
    Write-Host "[GAGAL] tulis stocks.json (cek lock/permission)." -ForegroundColor Red
    exit 1
}
