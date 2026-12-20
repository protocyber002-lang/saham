# Tools/Import-RealStock.ps1 - Import riwayat OHLC asli (Yahoo Finance) ke Data\stocks.json
# Opsi A (backfill sekali): grafik saham game berisi data asli, lalu simulasi ME lanjut dari harga terakhir.
#
# PENTING: MarketEngine adalah penulis tunggal stocks.json. Jalankan script ini SAAT ME MATI
# (matikan lewat Restart Center), lalu jalankan ME lagi agar data hasil import terbaca.
#
# Contoh pemakaian (PowerShell 5.1):
#   powershell -NoProfile -ExecutionPolicy Bypass -File Tools\Import-RealStock.ps1 -Ticker BBRI
#   powershell -NoProfile -ExecutionPolicy Bypass -File Tools\Import-RealStock.ps1 -Ticker BBRI -Range 6mo -Interval 1d -DryRun
#   powershell -NoProfile -ExecutionPolicy Bypass -File Tools\Import-RealStock.ps1 -Ticker BBRI -Interval 60m -Range 5d
#   powershell -NoProfile -ExecutionPolicy Bypass -File Tools\Import-RealStock.ps1 -Ticker BBRI -Replace
#
# Catatan sumber: ticker game dipetakan ke simbol Yahoo dengan akhiran .JK (bursa Indonesia)
# secara default; pakai -YahooSymbol untuk memaksa simbol lain (mis. AAPL).
# Data IDX via Yahoo tertunda +-10-15 menit dan hanya untuk grafik, bukan angka resmi bursa.

param(
    [Parameter(Mandatory = $true)][string]$Ticker,
    [string]$YahooSymbol = "",
    [ValidateSet("1d", "5d", "1mo", "3mo", "6mo", "1y", "2y", "5y", "10y", "max")]
    [string]$Range = "3mo",
    [ValidateSet("1m", "2m", "5m", "15m", "30m", "60m", "90m", "1h", "1d", "1wk", "1mo")]
    [string]$Interval = "1d",
    [int]$MaxPoints = 1000,
    [switch]$Replace,   # ganti seluruh History dengan data asli (Price ikut last close)
    [switch]$DryRun     # tampilkan hasil tanpa menulis stocks.json
)

$ErrorActionPreference = "Stop"

# --- Path ---
$script:RootPath = Join-Path $PSScriptRoot ".."
$script:StocksPath = Join-Path $script:RootPath "Data\stocks.json"
$script:MeLockPath = Join-Path $script:RootPath "Data\market_engine.lock"

function Test-MeRunning {
    try {
        if (-not (Test-Path $script:MeLockPath)) { return $false }
        $raw = ""
        try { $raw = [System.IO.File]::ReadAllText($script:MeLockPath).Trim() } catch { return $false }
        $pidNum = 0
        if (-not [int]::TryParse($raw, [ref]$pidNum)) { return $false }
        if ($pidNum -le 0) { return $false }
        $p = Get-Process -Id $pidNum -ErrorAction SilentlyContinue
        return ($null -ne $p)
    } catch { return $false }
}

function Read-StocksFile {
    param([string]$Path)
    $candidates = @($Path, "$Path.bak")
    foreach ($c in $candidates) {
        if (-not (Test-Path $c)) { continue }
        $raw = ""
        try { $raw = [System.IO.File]::ReadAllText($c, [System.Text.Encoding]::UTF8) } catch { $raw = "" }
        if ([string]::IsNullOrWhiteSpace($raw)) { continue }
        try {
            $parsed = ConvertFrom-Json -InputObject ($raw -replace "^\uFEFF", "")
            if ($null -eq $parsed) { continue }
            return $parsed
        } catch { continue }
    }
    return $null
}

function Write-StocksFile {
    param([string]$Path, $Object)
    for ($i = 0; $i -lt 10; $i++) {
        try {
            $json = ConvertTo-Json -InputObject $Object -Depth 6 -Compress
            $tmp = "$Path.tmp"
            [System.IO.File]::WriteAllText($tmp, $json, (New-Object System.Text.UTF8Encoding($false)))
            if (Test-Path $Path) { Copy-Item $Path "$Path.bak" -Force -ErrorAction Stop }
            Move-Item $tmp $Path -Force -ErrorAction Stop
            return $true
        } catch { Start-Sleep -Milliseconds 100 }
    }
    return $false
}

function ConvertFrom-YahooChart {
    # Ambil titik OHLC valid dari respons chart Yahoo (buang bar null / bursa tutup)
    param($Resp)
    $out = @()
    $results = $Resp.chart.result
    if ($null -eq $results -or @($results).Count -eq 0) { return $out }
    $r = @($results)[0]
    $ts = $r.timestamp
    $q = $r.indicators.quote[0]
    if ($null -eq $ts -or $null -eq $q) { return $out }
    for ($i = 0; $i -lt @($ts).Count; $i++) {
        try {
            $o = $q.open[$i]; $h = $q.high[$i]; $l = $q.low[$i]; $c = $q.close[$i]
            if ($null -eq $o -or $null -eq $h -or $null -eq $l -or $null -eq $c) { continue }
            if ([double]$c -le 0) { continue }
            $dt = [DateTimeOffset]::FromUnixTimeSeconds([long]$ts[$i]).UtcDateTime
            $out += @{
                Time  = $dt.ToString("o")
                O     = [Math]::Round([double]$o, 2)
                H     = [Math]::Round([double]$h, 2)
                L     = [Math]::Round([double]$l, 2)
                C     = [Math]::Round([double]$c, 2)
                Price = [Math]::Round([double]$c, 2)
            }
        } catch { continue }
    }
    return $out
}

function Get-HistEpoch {
    # Kunci urutan: epoch detik dari Time (ISO/DateTime); -1 jika gagal parse
    param($t)
    try {
        if ($t -is [DateTime]) { return ([DateTimeOffset]$t.ToUniversalTime()).ToUnixTimeSeconds() }
        $dt = [DateTime]::MinValue
        if ([DateTime]::TryParse([string]$t, [ref]$dt)) { return ([DateTimeOffset]$dt.ToUniversalTime()).ToUnixTimeSeconds() }
    } catch { }
    return -1
}

function Merge-History {
    # Gabung History lama (simulasi) + data asli: data asli menimpa detik yang sama,
    # hasil diurutkan naik, dibatasi $MaxPoints titik terakhir.
    param($OldHist, $RealPts, [int]$MaxPoints)
    $map = @{ }
    foreach ($h in @($OldHist)) {
        if ($null -eq $h) { continue }
        $ep = Get-HistEpoch $h.Time
        if ($ep -lt 0) { continue }
        $map[[string]$ep] = $h
    }
    foreach ($p in @($RealPts)) {
        if ($null -eq $p) { continue }
        $ep = Get-HistEpoch $p.Time
        if ($ep -lt 0) { continue }
        $map[[string]$ep] = $p
    }
    $keys = @($map.Keys | Sort-Object { [long]$_ })
    $arr = @()
    foreach ($k in $keys) { $arr += $map[$k] }
    if ($arr.Count -gt $MaxPoints) { $arr = @($arr[($arr.Count - $MaxPoints)..($arr.Count - 1)]) }
    return $arr
}

function Find-StockIndex {
    param([object[]]$Stocks, [string]$Ticker)
    for ($i = 0; $i -lt $Stocks.Count; $i++) {
        if ([string]$Stocks[$i].Ticker -ieq $Ticker) { return $i }
    }
    return -1
}

# ================= MAIN =================
Write-Host "=== Import Real Stock (Yahoo Finance -> stocks.json) ==="
Write-Host ("Ticker game : {0}" -f $Ticker)

if (Test-MeRunning) {
    $lockPid = ""
    try { $lockPid = [System.IO.File]::ReadAllText($script:MeLockPath).Trim() } catch { }
    Write-Host ""
    Write-Host "GAGAL: MarketEngine masih berjalan (lock PID $lockPid)." -ForegroundColor Red
    Write-Host "ME adalah penulis tunggal stocks.json - import saat ME hidup akan ditimpa."
    Write-Host "Langkah: 1) Restart Center -> MATIKAN SEMUA (atau matikan ME saja)"
    Write-Host "         2) jalankan import ini lagi"
    Write-Host "         3) jalankan ME lagi (Restart Center -> RESTART SEMUA)"
    exit 1
}

if (-not (Test-Path $script:StocksPath)) {
    Write-Host "GAGAL: $($script:StocksPath) tidak ditemukan (jalankan game dulu sekali)." -ForegroundColor Red
    exit 1
}

$symbol = $YahooSymbol
if ($symbol -eq "") { $symbol = "$Ticker.JK" }
Write-Host ("Sumber Yahoo : {0} (range={1}, interval={2})" -f $symbol, $Range, $Interval)

# PowerShell 5.1: .NET bawaan sering tidak memakai TLS 1.2 otomatis - Yahoo menolak
# dan tampak sebagai "The operation has timed out". Paksa TLS 1.2 sebelum request.
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}

$resp = $null
$lastErr = ""
$fetched = $false
foreach ($host_ in @("query1.finance.yahoo.com", "query2.finance.yahoo.com")) {
    $uri = "https://$host_/v8/finance/chart/$symbol" + "?range=$Range&interval=$Interval"
    for ($attempt = 1; $attempt -le 2; $attempt++) {
        try {
            $resp = Invoke-RestMethod -Uri $uri -Headers @{ "User-Agent" = "Mozilla/5.0" } -TimeoutSec 45
            $fetched = $true
            break
        } catch {
            $lastErr = $_.Exception.Message
            Write-Host ("  percobaan {0} ({1}): {2}" -f $attempt, $host_, $lastErr) -ForegroundColor DarkGray
            Start-Sleep -Seconds 2
        }
    }
    if ($fetched) { break }
}
if (-not $fetched) {
    Write-Host ("GAGAL ambil data: {0}" -f $lastErr) -ForegroundColor Red
    Write-Host "Cek: koneksi internet / simbol Yahoo benar (contoh valid: BBRI.JK, AAPL)."
    Write-Host "Bila tetap time-out: jaringan/ISP Anda mungkin lambat ke Yahoo - coba lagi nanti atau pakai koneksi lain."
    exit 1
}

$realPts = @(ConvertFrom-YahooChart $resp)
if (@($realPts).Count -eq 0) {
    Write-Host "GAGAL: 0 titik valid dari Yahoo (simbol salah / range-interval tidak tersedia)." -ForegroundColor Red
    exit 1
}
$first = $realPts[0]; $last = $realPts[@($realPts).Count - 1]
Write-Host ("Titik asli   : {0} bar ({1} s/d {2})" -f @($realPts).Count, ([string]$first.Time).Substring(0, 10), ([string]$last.Time).Substring(0, 10))

$stocks = @(Read-StocksFile $script:StocksPath)
if ($stocks.Count -eq 0) {
    Write-Host "GAGAL: stocks.json kosong/tidak terbaca (dan .bak tidak membantu)." -ForegroundColor Red
    exit 1
}

$idx = Find-StockIndex @($stocks) $Ticker
if ($idx -lt 0) {
    Write-Host ("GAGAL: ticker '{0}' tidak ada di stocks.json." -f $Ticker) -ForegroundColor Red
    Write-Host ("Ticker tersedia: {0}" -f ((@($stocks) | ForEach-Object { $_.Ticker }) -join ", "))
    exit 1
}

$target = $stocks[$idx]
$oldHist = @()
if ($null -ne $target.PSObject.Properties['History'] -and $null -ne $target.History) { $oldHist = @($target.History) }
Write-Host ("History lama : {0} titik" -f $oldHist.Count)

if ($Replace) {
    $newHist = @($realPts)
    if ($newHist.Count -gt $MaxPoints) { $newHist = @($newHist[($newHist.Count - $MaxPoints)..($newHist.Count - 1)]) }
} else {
    $newHist = @(Merge-History $oldHist $realPts $MaxPoints)
}
$lastNew = $newHist[@($newHist).Count - 1]
$lastClose = [double]$lastNew.C
Write-Host ("History baru : {0} titik (terakhir C = {1})" -f $newHist.Count, $lastClose)

if ($DryRun) {
    Write-Host ""
    Write-Host "[DRY RUN] Tidak ada tulisan ke stocks.json. 3 titik pertama / terakhir:"
    $showFirst = @($newHist | Select-Object -First 3)
    $showLast = @($newHist | Select-Object -Last 3)
    foreach ($p in $showFirst) { Write-Host ("  awal : {0}  O={1} H={2} L={3} C={4}" -f $p.Time, $p.O, $p.H, $p.L, $p.C) }
    foreach ($p in $showLast) { Write-Host ("  akhir: {0}  O={1} H={2} L={3} C={4}" -f $p.Time, $p.O, $p.H, $p.L, $p.C) }
    Write-Host ""
    Write-Host "Hapus -DryRun untuk benar-benar menulis."
    exit 0
}

$target.History = $newHist
if ($Replace) { $target.Price = [Math]::Round($lastClose, 2) }
$stocks[$idx] = $target

$ok = Write-StocksFile $script:StocksPath $stocks
if (-not $ok) {
    Write-Host "GAGAL: tulis stocks.json gagal setelah 10x retry (file terkunci proses lain?)." -ForegroundColor Red
    exit 1
}

# Fase 4: mirror history ke SQLite (stock_history) supaya pembaca DB-first
# tidak menampilkan candle lama. -Replace menghapus candle lama ticker ini dulu.
# Silent-fail: bila DB tidak tersedia, JSON tetap ditulis (mode lama tetap jalan).
try {
    . (Join-Path $PSScriptRoot "..\Modules\Db.ps1")
    . (Join-Path $PSScriptRoot "..\Modules\DataStore.ps1")
    if ($null -ne (Get-GameDb)) {
        if ($Replace) {
            $null = Invoke-DbExec -Connection (Get-GameDb) -Sql "DELETE FROM stock_history WHERE Ticker = @t;" -Params @{ t = [string]$Ticker }
        }
        $candles = @()
        foreach ($p in @($newHist)) {
            $dt = [DateTime]::MinValue
            if (-not [DateTime]::TryParse([string]$p.Time, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind, [ref]$dt)) {
                if (-not [DateTime]::TryParse([string]$p.Time, [ref]$dt)) { continue }
            }
            $oV = [double]$p.O; $hV = [double]$p.H; $lV = [double]$p.L; $cV = [double]$p.C
            $candles += @{ Ticker = [string]$Ticker; MinuteKey = $dt.ToString("yyyyMMddHHmm"); TimeIso = $dt.ToString("o"); O = $oV; H = $hV; L = $lV; C = $cV }
        }
        if (@($candles).Count -gt 0) {
            Mirror-SeCandles $candles
            Write-Host ("DB mirror  : {0} candle -> stock_history{1}" -f @($candles).Count, $(if ($Replace) { " (candle lama dihapus)" } else { "" }))
        }
    } else {
        Write-Host "DB mirror   : dilewati (game.db tidak tersedia)"
    }
} catch {
    Write-Host ("DB mirror   : gagal (dibiarkan) - " + $_.Exception.Message) -ForegroundColor DarkGray
}

Write-Host ""
Write-Host ("SUKSES: {0} -> History {1} titik (dari {2} titik asli Yahoo)." -f $Ticker, $newHist.Count, @($realPts).Count) -ForegroundColor Green
if ($Replace) { Write-Host ("Price saham diset ke last close asli: {0}" -f $target.Price) }
Write-Host "Selanjutnya: jalankan ME lagi (Restart Center -> RESTART SEMUA) lalu buka grafik saham tersebut."
