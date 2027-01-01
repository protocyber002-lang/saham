# MarketEngine.ps1 - Entitas Tunggal Penggerak Harga Saham
Set-StrictMode -Version 2.0
. (Join-Path $PSScriptRoot "..\Modules\Storage.ps1")
. (Join-Path $PSScriptRoot "..\Modules\MarketEngineControl.ps1")
. (Join-Path $PSScriptRoot "..\Modules\HouseMarket.ps1")
. (Join-Path $PSScriptRoot "..\Modules\StockEconomy.ps1")
$Global:StockDataPath = Join-Path $PSScriptRoot '..\Data\stocks.json'
$votesPath = Join-Path $PSScriptRoot '..\Data\stock_votes.json'
$annPath = Join-Path $PSScriptRoot '..\Data\announcements.json'
$profilesDir = Join-Path $PSScriptRoot '..\Data\profiles'
$logPath = Join-Path $PSScriptRoot '..\Data\market.log'
# Candle 1 menit berjalan per ticker (Opsi A candlestick); tidak ikut diserialisasi
$script:CandleMap = @{}

function Write-Log($msg) {
    $timestamp = [DateTime]::Now.ToString("HH:mm:ss")
    try {
        [System.IO.File]::AppendAllText($logPath, "[$timestamp] $msg`r`n")
    } catch {}
    # Tampil juga di console: jendela ME tidak lagi diam total (dulu sulit
    # dibedakan hidup vs mati saat diagnosis).
    $color = "Gray"
    if ($msg -match "ERROR|WARN") { $color = "Yellow" }
    try { Write-Host "[$timestamp] $msg" -ForegroundColor $color } catch {}
}

function Convert-ToLightStockEntry($s, $prevPrice) {
    # Salinan entry TANPA History - sumber kebenaran History = SQLite stock_history.
    # Semua field lain disalin apa adanya agar schema entry tidak pernah hilang.
    if ($s -is [System.Collections.IDictionary]) {
        $light = @{}
        foreach ($k in $s.Keys) {
            if ([string]$k -ne 'History') { $light[$k] = $s[$k] }
        }
        if ($null -ne $prevPrice) { $light['PrevPrice'] = $prevPrice }
        return $light
    }
    $lightObj = [PSCustomObject]@{}
    foreach ($p in $s.PSObject.Properties) {
        if ($p.Name -ne 'History') { $lightObj | Add-Member -NotePropertyName $p.Name -NotePropertyValue $p.Value }
    }
    if ($null -ne $prevPrice) { $lightObj | Add-Member -NotePropertyName 'PrevPrice' -NotePropertyValue $prevPrice }
    return $lightObj
}

function Save-MarketData($stocks) {
    try {
        # Fase 4 lanjutan: DB aktif -> stocks.json DITULIS RINGAN (tanpa History).
        # Alasan performa terukur: GUI me-parse stocks.json tiap ±5 dtk lewat
        # Load-StocksData; file ±5 MB butuh ±2,2 dtk parse (Data/perf_gui.log)
        # dan membekukan Dashboard. History sumber kebenaran ada di SQLite.
        # DB tidak tersedia -> JSON penuh dengan History (fallback pembaca lama).
        $dbOk = $false
        try { $dbOk = ($null -ne (Get-GameDb)) } catch { $dbOk = $false }
        if ($dbOk) {
            $light = @()
            foreach ($s in $stocks) {
                # PrevPrice = Price candle sebelum terakhir (logika yang sama dengan
                # /api/admin/stocks di Server.ps1) agar change% tetap terhitung walau
                # entry JSON tidak lagi membawa History.
                $prevPrice = $null
                try {
                    $hList = @($s.History)
                    if ($hList.Count -ge 2) {
                        $prevEntry = $hList[$hList.Count - 2]
                        if ($prevEntry -is [System.Collections.IDictionary]) {
                            if ($prevEntry.ContainsKey('Price')) { $prevPrice = [double]$prevEntry['Price'] }
                        } else {
                            $pp = $prevEntry.PSObject.Properties['Price']
                            if ($null -ne $pp -and $null -ne $pp.Value) { $prevPrice = [double]$pp.Value }
                        }
                    }
                } catch { }
                $light += Convert-ToLightStockEntry $s $prevPrice
            }
            $ok = Write-JsonSafe $Global:StockDataPath $light 5
            if (-not $ok) { Write-Log "SAVE ERROR: tulis stocks.json gagal setelah 10x retry" }
            return $ok
        }
        # Konversi Time ke string ISO agar aman saat diserialisasi
        foreach ($s in $stocks) {
            $newHist = @()
            foreach ($h in $s.History) {
                if ($h.Time -is [DateTime] -and $h -is [System.Collections.IDictionary]) {
                    # Opsi A: simpan OHLC; Price tetap diisi (= C) utk pembaca lama
                    $oV = $h.Price; $hV = $h.Price; $lV = $h.Price; $cV = $h.Price
                    if ($h.ContainsKey('O')) { $oV = $h.O }
                    if ($h.ContainsKey('H')) { $hV = $h.H }
                    if ($h.ContainsKey('L')) { $lV = $h.L }
                    if ($h.ContainsKey('C')) { $cV = $h.C }
                    $newHist += @{ Time = $h.Time.ToString("o"); O = $oV; H = $hV; L = $lV; C = $cV; Price = $cV }
                } else {
                    $newHist += $h
                }
            }
            $s.History = $newHist
        }
        $ok = Write-JsonSafe $Global:StockDataPath $stocks 5
        if (-not $ok) { Write-Log "SAVE ERROR: tulis stocks.json gagal setelah 10x retry" }
        return $ok
    } catch {
        Write-Log "SAVE ERROR: $($_.Exception.Message)"
        return $false
    }
}

function Get-ProfileCountV {
    try {
        $files = @(Get-ChildItem $profilesDir -Filter "*.json" -ErrorAction SilentlyContinue)
        return $files.Count
    } catch { return 0 }
}

function Get-StockVotes {
    $result = @{}
    try {
        $obj = Read-JsonSafe $votesPath $null
        if ($null -ne $obj) {
            foreach ($p in $obj.PSObject.Properties) {
                $list = @()
                if ($null -ne $p.Value) { foreach ($v in @($p.Value)) { $list += [string]$v } }
                $result[[string]$p.Name] = $list
            }
        }
    } catch { }
    return $result
}

function Save-StockVotes($votes) {
    try { Write-JsonSafe $votesPath $votes 5 | Out-Null } catch { }
}

function Add-Announcement($msg, [string]$MirrorKey = '') {
    try {
        $null = Write-DualWriteAnnouncement -Path $annPath -TimeIso ([DateTime]::UtcNow.ToString('o')) -Message $msg -MirrorKey $MirrorKey
    } catch { }
}

# Fase 4: pulihkan History grafik saham dari stock_history (DB) sebelum
# backfill sintetis dipakai. Return $true bila cukup data (>=5 titik).
function Restore-HistoryFromDb($s) {
    try {
        if ($null -eq $s) { return $false }
        if ($null -eq (Get-GameDb)) { return $false }
        $rows = Get-StockHistoryDB -Ticker ([string]$s.Ticker) -Limit 1000
        if ($null -eq $rows -or @($rows).Count -lt 5) { return $false }
        $hist = @()
        foreach ($r in @($rows)) {
            $t = [DateTime]::Now
            if (-not [DateTime]::TryParse([string]$r.Time, [ref]$t)) { continue }
            $hist += @{ Time = $t; O = [double]$r.O; H = [double]$r.H; L = [double]$r.L; C = [double]$r.C; Price = [double]$r.Price }
        }
        if (@($hist).Count -lt 5) { return $false }
        $s.History = $hist
        return $true
    } catch { return $false }
}

function Load-MarketData {
    $defaults = @(
        @{ Ticker = "AAPL"; Name = "Apple Inc."; Price = 150.00; History = @(); Trend = 0; TrendTimeLeft = 0 }
        @{ Ticker = "GOOG"; Name = "Google LLC"; Price = 2800.00; History = @(); Trend = 0; TrendTimeLeft = 0 }
        @{ Ticker = "TSLA"; Name = "Tesla Inc."; Price = 800.00; History = @(); Trend = 0; TrendTimeLeft = 0 }
        @{ Ticker = "AMZN"; Name = "Amazon.com"; Price = 3300.00; History = @(); Trend = 0; TrendTimeLeft = 0 }
        @{ Ticker = "BTC";  Name = "Bitcoin"; Price = 45000.00; History = @(); Trend = 0; TrendTimeLeft = 0 }
    )
    
    $needsBackfill = $false
    $parsed = @()

    if (Test-Path $Global:StockDataPath) {
        $parsedRaw = Read-JsonSafe $Global:StockDataPath $null
        if ($null -eq $parsedRaw) {
            # SELF-HEAL: kalau masih punya state memori dari tick terakhir yang
            # berhasil disimpan, pakai itu (stale) - tick lanjut dan Save-MarketData
            # menulis ulang stocks.json yang sehat. Tanpa ini ME macet selamanya
            # dan GUI kehilangan semua kartu saham.
            if ($script:PrevSaved -and @($script:PrevStocks).Count -gt 0) {
                Write-Log "[ME] stocks.json gagal dibaca - pakai state memori tick terakhir (self-heal; file akan ditulis ulang)."
                return $script:PrevStocks
            }
            Write-Log "[ME] stocks.json gagal dibaca (kosong/korup/race, dan .bak tak membantu). Tick ini dilewati - TIDAK ada reset."
            return $null
        }
        $loaded = @($parsedRaw)
        foreach ($s in $loaded) {
            $trend = 0; $trendTime = 0
            if ($null -ne $s.Trend) { $trend = [int]$s.Trend }
            if ($null -ne $s.TrendTimeLeft) { $trendTime = [int]$s.TrendTimeLeft }

            $hist = @()
            # StrictMode 2.0: akses properti yang tidak ada melempar error.
            # stocks.json ringan (Fase 4) tidak punya History -> pakai PSObject.Properties.
            $hProp = $s.PSObject.Properties['History']
            if ($null -ne $hProp -and $null -ne $hProp.Value) {
                foreach ($h in @($hProp.Value)) {
                    if ($h -is [string] -or $h -is [double] -or $h -is [int]) {
                        $v = [double]$h
                        $hist += @{ Time = [DateTime]::Now; O = $v; H = $v; L = $v; C = $v; Price = $v }
                    } else {
                        $t = [DateTime]::Now
                        if ($null -ne $h.Time) { [DateTime]::TryParse([string]$h.Time, [ref]$t) | Out-Null }
                        $p = [double]$h.Price
                        # Fallback data lama tanpa OHLC => O=H=L=C=Price
                        $oV = $p; $hV = $p; $lV = $p; $cV = $p
                        $oP = $h.PSObject.Properties['O']; if ($null -ne $oP -and $null -ne $oP.Value) { $oV = [double]$oP.Value }
                        $hP = $h.PSObject.Properties['H']; if ($null -ne $hP -and $null -ne $hP.Value) { $hV = [double]$hP.Value }
                        $lP = $h.PSObject.Properties['L']; if ($null -ne $lP -and $null -ne $lP.Value) { $lV = [double]$lP.Value }
                        $cP = $h.PSObject.Properties['C']; if ($null -ne $cP -and $null -ne $cP.Value) { $cV = [double]$cP.Value }
                        $hist += @{ Time = $t; O = $oV; H = $hV; L = $lV; C = $cV; Price = $cV }
                    }
                }
            }

            if ($hist.Count -lt 5) { $needsBackfill = $true }

            $entry = @{
                Ticker = [string]$s.Ticker; Name = [string]$s.Name; Price = [double]$s.Price
                History = $hist; Trend = $trend; TrendTimeLeft = $trendTime
            }
            $ipP = $s.PSObject.Properties['IsPlayer']
            if ($null -ne $ipP -and $ipP.Value) {
                $entry.IsPlayer = $true
                $op = $s.PSObject.Properties['Owner']
                if ($null -ne $op) { $entry.Owner = [string]$op.Value } else { $entry.Owner = "" }
                $dp = $s.PSObject.Properties['DivPool']
                if ($null -ne $dp) { $entry.DivPool = [double]$dp.Value } else { $entry.DivPool = 0.0 }
                $dpd = $s.PSObject.Properties['DivPaid']
                if ($null -ne $dpd) { $entry.DivPaid = [double]$dpd.Value } else { $entry.DivPaid = 0.0 }
            }
            $parsed += $entry
        }
    } else {
        $stockDirectory = Split-Path -Parent $Global:StockDataPath
        $stockFileName = Split-Path -Leaf $Global:StockDataPath
        $tmpFiles = @()
        try { $tmpFiles = @(Get-ChildItem -LiteralPath $stockDirectory -Filter ($stockFileName + '.*.tmp') -File -ErrorAction Stop) } catch { $tmpFiles = @() }
        $recentTmp = $false
        $staleTmp = @()
        foreach ($tmpFile in $tmpFiles) {
            $tmpAge = 999.0
            try { $tmpAge = ([DateTime]::Now - $tmpFile.LastWriteTime).TotalSeconds } catch { }
            if ($tmpAge -le 60.0) { $recentTmp = $true; break }
            $staleTmp += $tmpFile
        }
        if ($recentTmp) {
            Write-Log "[ME] stocks.json sedang ditulis proses lain (temp unik ada). Tick ini dilewati - TIDAK ada reset."
            return $null
        }
        foreach ($tmpFile in $staleTmp) {
            try { Remove-Item -LiteralPath $tmpFile.FullName -Force -ErrorAction Stop } catch { }
        }
        $needsBackfill = $true
    }

    if ($parsed.Count -eq 0) {
        $parsed = $defaults
        Write-Log "File kosong/baru. Melakukan Backfill 1 Jam (720 candle)..."
        $now = [DateTime]::Now
        # List+Add: $array += itu O(n^2) di PS 5.1 (720 candle x banyak ticker).
        # Candle ikut di-mirror ke SQLite karena stocks.json kini ringan (tanpa
        # History) saat DB aktif - DB harus menjadi sumber kebenaran yang lengkap.
        $backfillCandles = New-Object System.Collections.Generic.List[object]
        foreach ($s in $parsed) {
            $s.History = @()
            $currentPrice = $s.Price
            # Backfill candle 1 menit (720 candle = 12 jam) dgn badan OHLC sintetis
            for ($i = 720; $i -ge 1; $i--) {
                $time = $now.AddMinutes(-$i)
                $oV = $currentPrice
                $cV = $oV * (1.0 + ((Get-Random -Minimum -1400 -Maximum 1401) / 1000000.0))
                if ($cV -lt 1.0) { $cV = 1.0 }
                $hV = [Math]::Max($oV, $cV) * (1.0 + ((Get-Random -Minimum 0 -Maximum 1051) / 1000000.0))
                $lV = [Math]::Min($oV, $cV) * (1.0 - ((Get-Random -Minimum 0 -Maximum 1051) / 1000000.0))
                if ($lV -lt 1.0) { $lV = 1.0 }
                $s.History += @{ Time = $time; O = [Math]::Round($oV, 2); H = [Math]::Round($hV, 2); L = [Math]::Round($lV, 2); C = [Math]::Round($cV, 2); Price = [Math]::Round($cV, 2) }
                $backfillCandles.Add(@{ Ticker = [string]$s.Ticker; MinuteKey = $time.ToString("yyyyMMddHHmm"); TimeIso = $time.ToString("o"); O = [double][Math]::Round($oV, 2); H = [double][Math]::Round($hV, 2); L = [double][Math]::Round($lV, 2); C = [double][Math]::Round($cV, 2) })
                $currentPrice = $cV
            }
            $s.Price = [Math]::Round($currentPrice, 2)
        }
        if ($backfillCandles.Count -gt 0) { Mirror-SeCandles $backfillCandles.ToArray() }
        # Out-Null: tanpa ini, return $true dari Save-MarketData bocor ke output
        # Load-MarketData dan ikut terkumpul di $stocks (TICK ERROR 'Ticker' tidak ada).
        Save-MarketData $parsed | Out-Null
    }
    elseif ($needsBackfill) {
        Write-Log "[ME] Ada saham dgn history <5 candle. Backfill HANYA saham tsb; saham lain (termasuk saham baru admin) DIPERTAHANKAN."
        $now = [DateTime]::Now
        $backfillCandles2 = New-Object System.Collections.Generic.List[object]
        foreach ($s in $parsed) {
            if (@($s.History).Count -lt 5) {
                # Fase 4: coba pulihkan dari DB dulu - backfill sintetis hanya
                # bila DB juga tidak punya data utk saham ini.
                if (Restore-HistoryFromDb $s) {
                    Write-Log ("[ME] History saham {0} dipulihkan dari DB ({1} candle)." -f $s.Ticker, @($s.History).Count)
                    continue
                }
                Write-Log ("[ME] Backfill saham: {0} (history cuma {1})" -f $s.Ticker, @($s.History).Count)
                $s.History = @()
                $currentPrice = $s.Price
                for ($i = 720; $i -ge 1; $i--) {
                    # Backfill candle 1 menit (720 candle = 12 jam) dgn badan OHLC sintetis
                    $time = $now.AddMinutes(-$i)
                    $oV = $currentPrice
                    $cV = $oV * (1.0 + ((Get-Random -Minimum -1400 -Maximum 1401) / 1000000.0))
                    if ($cV -lt 1.0) { $cV = 1.0 }
                    $hV = [Math]::Max($oV, $cV) * (1.0 + ((Get-Random -Minimum 0 -Maximum 1051) / 1000000.0))
                    $lV = [Math]::Min($oV, $cV) * (1.0 - ((Get-Random -Minimum 0 -Maximum 1051) / 1000000.0))
                    if ($lV -lt 1.0) { $lV = 1.0 }
                    $s.History += @{ Time = $time; O = [Math]::Round($oV, 2); H = [Math]::Round($hV, 2); L = [Math]::Round($lV, 2); C = [Math]::Round($cV, 2); Price = [Math]::Round($cV, 2) }
                    $backfillCandles2.Add(@{ Ticker = [string]$s.Ticker; MinuteKey = $time.ToString("yyyyMMddHHmm"); TimeIso = $time.ToString("o"); O = [double][Math]::Round($oV, 2); H = [double][Math]::Round($hV, 2); L = [double][Math]::Round($lV, 2); C = [double][Math]::Round($cV, 2) })
                    $currentPrice = $cV
                }
                $s.Price = [Math]::Round($currentPrice, 2)
            }
        }
        if ($backfillCandles2.Count -gt 0) { Mirror-SeCandles $backfillCandles2.ToArray() }
        # Out-Null: tanpa ini, return $true dari Save-MarketData bocor ke output
        # Load-MarketData dan ikut terkumpul di $stocks (TICK ERROR 'Ticker' tidak ada).
        Save-MarketData $parsed | Out-Null
    }

    return $parsed
}

# Singleton: hanya SATU MarketEngine yang boleh jalan.
# Kunci file dipegang selama proses hidup; OS melepaskan otomatis saat proses mati/crash
# (tidak ada deadlock). Instance kedua langsung keluar.
$script:MeLock = $null
$script:MeInstanceIdentity = $null
$script:MeStopPath = $null
$script:MeStartTimeTicks = 0L
$lockPath = Join-Path $PSScriptRoot '..\Data\market_engine.lock'
$dataDir = Split-Path -Parent $lockPath
$pidPath = Join-Path $dataDir "market_engine.pid"
if (-not (Test-Path $dataDir)) { try { New-Item -ItemType Directory -Path $dataDir | Out-Null } catch {} }
try {
    $script:MeLock = [System.IO.File]::Open($lockPath, [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
    # Tulis PID lewat handle yang SAMA. Dulu pakai WriteAllText yang SELALU kena
    # sharing violation dengan handle FileShare.None milik sendiri (exception
    # ditelan) - akibatnya lock selamanya kosong dan kanal deteksi Restart
    # Center berbasis lock PID jadi buta padahal ME hidup.
    try {
        $script:MeLock.SetLength(0)
        $meBuf = [System.Text.Encoding]::UTF8.GetBytes("$PID")
        $script:MeLock.Write($meBuf, 0, $meBuf.Length)
        $script:MeLock.Flush()
    } catch {}
    # Sidecar PID (file BIASA, selalu bisa dibaca): kanal deteksi C2 bagi
    # Restart Center. Lock file (FileShare.None) tidak bisa dibaca selama ME
    # hidup, jadi PID di dalamnya tak terjangkau pembaca eksternal.
    # Format: PID|StartTimeTicks - mencegah salah sasaran saat Windows
    # mendaur-ulang PID untuk proses lain.
    try {
        $stTicks = 0L
        try { $stTicks = (Get-Process -Id $PID).StartTime.Ticks } catch { $stTicks = 0L }
        $script:MeStartTimeTicks = $stTicks
        $script:MeInstanceIdentity = ConvertTo-MarketEngineInstanceIdentity -ProcessId $PID -StartTimeTicks $stTicks
        if ($null -ne $script:MeInstanceIdentity) {
            $script:MeStopPath = Get-MarketEngineStopRequestPath -DataDirectory $dataDir -ProcessId $PID -StartTimeTicks $stTicks
        }
        $controlWritten = $false
        if ($null -ne $script:MeInstanceIdentity) {
            $controlWritten = Write-MarketEngineControlFile -Path $pidPath -ProcessId $PID -StartTimeTicks $stTicks
        }
        if (-not $controlWritten) {
            try { [System.IO.File]::WriteAllText($pidPath, "$PID|$stTicks", [System.Text.Encoding]::UTF8) } catch {}
        }
    } catch {}
    Write-Log "[ME] Singleton lock didapat (PID $PID)."
} catch {
    $holder = ""
    try { $holder = [System.IO.File]::ReadAllText($lockPath).Trim() } catch { $holder = "" }
    if ($holder -eq "") { $holder = "tidak terbaca (file terkunci proses lain / PID tak tertulis)" }
    Write-Log "[ME] Instance MarketEngine lain sedang berjalan (lock dipegang PID $holder). Instance ini keluar."
    Write-Host ""
    Write-Host "[ME] GAGAL MULAI: sudah ada MarketEngine lain (PID $holder)." -ForegroundColor Red
    Write-Host "[ME] Cek Task Manager / jalankan: Get-Process powershell | Select Id" -ForegroundColor Red
    Write-Host "[ME] Gunakan Tools\Stop-MarketEngine.ps1 atau Restart Center untuk validasi dan shutdown graceful." -ForegroundColor Red
    Write-Host "[ME] Jangan hapus lock/PID manual; dapat menyebabkan dua writer dan korupsi data." -ForegroundColor Red
    Write-Host "[ME] Jendela ini ditutup otomatis dalam 10 detik..." -ForegroundColor Red
    Start-Sleep -Seconds 10
    exit 1
}

# Snapshot ticker yang berhasil ditulis tick terakhir - untuk deteksi penimpaan proses lama
$script:PrevStocks = @()
$script:PrevSaved = $false

$codeStamp = (Get-Item $PSCommandPath).LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss")
Write-Log ("=== MARKET ENGINE STARTED === (PID {0} | kode dimuat: {1})" -f $PID, $codeStamp)
Write-Host ""
Write-Host "==============================================================" -ForegroundColor Cyan
Write-Host " MARKET ENGINE berjalan - BIARKAN JENDELA INI TERBUKA" -ForegroundColor Cyan
Write-Host " PID: $PID  |  Kode dimuat: $codeStamp" -ForegroundColor Cyan
Write-Host " Hanya boleh ada SATU MarketEngine." -ForegroundColor Cyan
Write-Host " Log lengkap: $logPath" -ForegroundColor Cyan
Write-Host " Hentikan dengan Ctrl+C atau tutup jendela ini." -ForegroundColor Cyan
Write-Host "==============================================================" -ForegroundColor Cyan
$script:MeTick = 0
$script:MeHistRetentionLast = $null

# --- SERVER WEB TERGABUNG (gabung proses ME + Server) ---
# Server HTTP (Core\Server.ps1, port 9000) berjalan sebagai thread runspace di
# DALAM proses ME ini - satu proses powershell untuk ME + Web API. State dua
# thread terpisah (seperti dua proses); semua tulis file tetap lewat pola
# retry/lock Write-JsonSafe yang sama sehingga aman. Server.ps1 standalone
# masih bisa dipakai - yang start kedua akan gagal bind port dan keluar.
$script:MeWebPs = $null
$script:MeWebRs = $null
$script:MeWebHandle = $null
try {
    $webScriptPath = Join-Path $PSScriptRoot "Server.ps1"
    if (Test-Path $webScriptPath) {
        $script:MeWebRs = [runspacefactory]::CreateRunspace()
        $script:MeWebRs.Open()
        $script:MeWebPs = [powershell]::Create()
        $script:MeWebPs.Runspace = $script:MeWebRs
        [void]$script:MeWebPs.AddScript((". '" + $webScriptPath + "'"))
        $script:MeWebHandle = $script:MeWebPs.BeginInvoke()
        Write-Log "[ME] Server web (port 9000) tergabung dalam proses ini (thread runspace)."
    } else {
        Write-Log "[ME][WARN] Core\Server.ps1 tidak ditemukan - web API tidak ikut berjalan."
    }
} catch {
    Write-Log ("[ME][WARN] Server web tergabung gagal start (jalankan Core\Server.ps1 manual bila perlu): " + $_.Exception.Message)
    $script:MeWebPs = $null
    $script:MeWebRs = $null
}

# --- Fase 4: sumber kebenaran History grafik ---
try {
    if ($null -ne (Get-GameDb)) {
        Write-Log "[ME] Fase 4: mirror candle ke SQLite aktif; stocks.json ditulis RINGAN (History sumber kebenaran di DB)."
    } else {
        Write-Log "[ME][WARN] DB tidak tersedia - JSON penuh dengan History (fallback)."
    }
} catch {
    Write-Log "[ME][WARN] Cek DB gagal - JSON penuh dengan History (fallback)."
}

try {
while ($true) {
    if (Test-MarketEngineStopRequested -Path $script:MeStopPath -ProcessId $PID -StartTimeTicks $script:MeStartTimeTicks) {
        Write-Log "[ME] Stop request diterima; shutdown graceful dimulai."
        break
    }
    try {
        $stocks = Load-MarketData
        if ($null -eq $stocks) { Start-Sleep -Seconds 1; continue }

        # Single-owner guard: ticker yang ME tulis pada tick sebelumnya tetapi hilang
        # dari file berarti ditimpa proses lain (kode lama/zombie) - dikembalikan.
        if ($script:PrevSaved) {
            foreach ($p in @($script:PrevStocks)) {
                $exists = $false
                foreach ($s in $stocks) { if ($s.Ticker -eq $p.Ticker) { $exists = $true; break } }
                if (-not $exists) {
                    Write-Log ("[ME] Saham {0} hilang dari stocks.json (DITIMPA PROSES LAIN?) - dikembalikan." -f $p.Ticker)
                    $stocks = @($stocks) + @($p)
                }
            }
        }

        $now = [DateTime]::Now

        # Proses vote hapus saham: >= 51% dari semua profil meminta
        try {
            $profCount = Get-ProfileCountV
            if ($profCount -ge 1) {
                $threshold = [Math]::Ceiling(0.51 * $profCount)
                $votes = Get-StockVotes
                $votesChanged = $false
                foreach ($tk in @($votes.Keys)) {
                    $voters = @($votes[$tk])
                    if ($voters.Count -ge $threshold) {
                        $target = $null
                        foreach ($s in $stocks) { if ($s.Ticker -eq $tk) { $target = $s; break } }
                        if ($null -ne $target -and $target.ContainsKey('IsPlayer') -and $target.IsPlayer) {
                            Add-Announcement ("Saham {0} tidak dihapus - saham IPO pemain imun vote" -f $tk)
                            Write-Log ("Saham {0} imun vote (IPO pemain {1}) - vote diabaikan" -f $tk, [string]$target.Owner)
                            $votes.Remove($tk)
                            $votesChanged = $true
                        }
                        elseif ($null -ne $target) {
                            $stocks = @($stocks | Where-Object { $_.Ticker -ne $tk })
                            Add-Announcement ("Saham {0} ({1}) dihapus - disetujui {2} dari {3} profil" -f $tk, $target.Name, $voters.Count, $profCount)
                            Write-Log ("Saham {0} dihapus (vote {1}/{2} profil)" -f $tk, $voters.Count, $profCount)
                        }
                        $votes.Remove($tk)
                        $votesChanged = $true
                    }
                }
                if ($votesChanged) { Save-StockVotes $votes }
            }
        } catch { Write-Log ("VOTE ERROR: " + $_.Exception.Message) }

        # Pasar rumah (Fase C-2): MarketEngine = pemilik tunggal house_market.json
        try { Tick-PasarRumah } catch { Write-Log ("PASAR ERROR: " + $_.Exception.Message) }

        # Ekonomi saham (Fase C-1): antrian Admin GUI + IPO pemain + dividen (pemilik tunggal stocks.json/companies.json)
        try {
            $stocks = Process-AdminStockRequests $stocks
            $stocks = Process-IpoRequests $stocks
            $stocks = Tick-Dividend $stocks
        } catch { Write-Log ("SE ERROR: " + $_.Exception.Message) }
        $script:SeBiasMap = @{}
        try { $script:SeBiasMap = Get-StockBiasMap } catch { Write-Log ("SE BIAS ERROR: " + $_.Exception.Message) }

        # Fase 2 SQLite: kumpulkan candle 1 menit yang SELESAI di tick ini -> 1 batch mirror
        $completedCandles = @()

        foreach ($s in $stocks) {
            if ($s.TrendTimeLeft -le 0) {
                $s.Trend = Get-Random -Minimum 0 -Maximum 3
                $s.TrendTimeLeft = Get-Random -Minimum 60 -Maximum 301
            }

            # Volatilitas 7x ala MetaTrader: badan candle bervariasi pendek~panjang.
            # Netral: +-0.005%/tick; tren naik +0.0014..0.007%/tick; tren turun sebaliknya.
            $change = 0.0
            if ($s.Trend -eq 1) { $change = $s.Price * ((Get-Random -Minimum 14 -Maximum 70) / 1000000.0) }
            elseif ($s.Trend -eq 2) { $change = $s.Price * ((Get-Random -Minimum -63 -Maximum -7) / 1000000.0) }
            else { $change = $s.Price * ((Get-Random -Minimum -49 -Maximum 56) / 1000000.0) }
            $seBias = 0.0
            if ($script:SeBiasMap.ContainsKey($s.Ticker)) { $seBias = [double]$script:SeBiasMap[$s.Ticker] }
            $change = $change + ($s.Price * $seBias / 100.0)

            $s.Price = [Math]::Round($s.Price + $change, 2)
            if ($s.Price -lt 1.0) { $s.Price = 1.0 }
            $s.TrendTimeLeft--

            # Tambahkan data baru: agregasi tick 1 dtk -> candle 1 menit (O/H/L/C)
            $ck = $now.ToString("yyyyMMddHHmm")
            if (-not $script:CandleMap.ContainsKey($s.Ticker)) {
                $script:CandleMap[$s.Ticker] = @{ Key = $ck; O = $s.Price; H = $s.Price; L = $s.Price; C = $s.Price }
                $s.History += @{ Time = $now; O = $s.Price; H = $s.Price; L = $s.Price; C = $s.Price; Price = $s.Price }
            }
            $cur = $script:CandleMap[$s.Ticker]
            if ($cur.Key -ne $ck) {
                # menit berganti: simpan candle sebelumnya, mulai candle baru
                $s.History += @{ Time = $now; O = $cur.O; H = $cur.H; L = $cur.L; C = $cur.C; Price = $cur.C }
                $completedCandles += @{ Ticker = $s.Ticker; MinuteKey = $cur.Key; TimeIso = $now.ToString("o"); O = [double]$cur.O; H = [double]$cur.H; L = [double]$cur.L; C = [double]$cur.C }
                $script:CandleMap[$s.Ticker] = @{ Key = $ck; O = $s.Price; H = $s.Price; L = $s.Price; C = $s.Price }
            } else {
                if ($s.Price -gt $cur.H) { $cur.H = $s.Price }
                if ($s.Price -lt $cur.L) { $cur.L = $s.Price }
                $cur.C = $s.Price
            }
            
            # Batasi maksimal 1000 candle
            if ($s.History.Count -gt 1000) { 
                $s.History = $s.History[($s.History.Count - 1000)..($s.History.Count - 1)] 
            }
        }
        # Fase 2 SQLite: mirror candle selesai (batch 1 transaksi; silent-fail, JSON tetap sumber kebenaran)
        if (@($completedCandles).Count -gt 0) { Mirror-SeCandles $completedCandles }

        if (Save-MarketData $stocks) {
            $script:PrevStocks = $stocks
            $script:PrevSaved = $true
        } else {
            $script:PrevSaved = $false
        }
    } catch {
        $pos = ""
        try { $pos = ("baris {0}" -f $_.InvocationInfo.ScriptLineNumber) } catch {}
        Write-Log ("TICK ERROR: {0} ({1})" -f $_.Exception.Message, $pos)
    }
    $script:MeTick++
    if (($script:MeTick % 60) -eq 0) {
        Write-Log ("[ME] Heartbeat: {0} tick - {1} saham terpantau" -f $script:MeTick, @($stocks).Count)
        # Pemeliharaan WAL SQLite: peringatan di log bila game.db-wal membengkak (checkpoint gagal karena pembaca aktif)
        try { $walWarn = Invoke-DbWalMaintenance; if ($walWarn) { Write-Log ("[ME] DB: " + $walWarn) } } catch { }
        # Fase 5c: VACUUM terjadwal (maks 1x per 24 jam, hanya bila freelist layak) - silent-fail
        try { $vacMsg = Invoke-DbVacuumMaintenance; if ($vacMsg) { Write-Log ("[ME] DB: " + $vacMsg) } } catch { }
        # Fase 3b: retensi stock_history (hapus candle > 3 hari) - cek tiap heartbeat, jalan maks 1 jam sekali
        try {
            $nowR = [DateTime]::UtcNow
            if (($null -eq $script:MeHistRetentionLast) -or (($nowR - $script:MeHistRetentionLast).TotalHours -ge 1.0)) {
                $script:MeHistRetentionLast = $nowR
                $del = Invoke-SeHistoryRetention -KeepDays 3
                if ($del -gt 0) { Write-Log ("[ME] DB: retensi stock_history hapus {0} baris (> 3 hari)" -f $del) }
            }
        } catch { }
    }
    Start-Sleep -Seconds 1
}
} finally {
    Write-Log "[ME] === MARKET ENGINE STOPPED === (PID $PID) - cleanup graceful dimulai"
    $webStopped = $true
    if ($null -ne $script:MeStopPath -and $null -ne $script:MeInstanceIdentity) {
        $stopWritten = Write-MarketEngineControlFile -Path $script:MeStopPath -ProcessId $PID -StartTimeTicks $script:MeStartTimeTicks
        if (-not $stopWritten) { Write-Log "[ME][WARN] Stop request untuk server web gagal ditulis." }
    }
    if ($null -ne $script:MeWebHandle -and $null -ne $script:MeWebPs) {
        $webDeadline = [DateTime]::UtcNow.AddSeconds(5)
        while (-not $script:MeWebHandle.IsCompleted -and [DateTime]::UtcNow -lt $webDeadline) {
            Start-Sleep -Milliseconds 100
        }
        if ($script:MeWebHandle.IsCompleted) {
            try { $null = $script:MeWebPs.EndInvoke($script:MeWebHandle) } catch { Write-Log ("[ME][WARN] Server web berakhir dengan error: " + $_.Exception.Message) }
            try { $script:MeWebPs.Dispose() } catch {}
            if ($null -ne $script:MeWebRs) {
                try { $script:MeWebRs.Close() } catch {}
                try { $script:MeWebRs.Dispose() } catch {}
            }
        } else {
            $webStopped = $false
            Write-Log "[ME][ERROR] Server web belum berhenti dalam 5 detik; lock dipertahankan."
        }
    } elseif ($null -ne $script:MeWebPs -or $null -ne $script:MeWebRs) {
        try { $script:MeWebPs.Dispose() } catch {}
        if ($null -ne $script:MeWebRs) {
            try { $script:MeWebRs.Close() } catch {}
            try { $script:MeWebRs.Dispose() } catch {}
        }
    }
    if ($webStopped) {
        try { Close-GameDb } catch {}
        if ($null -ne $script:MeInstanceIdentity) {
            if ($null -ne $script:MeStopPath) {
                $null = Clear-MarketEngineControlFile -Path $script:MeStopPath -ProcessId $PID -StartTimeTicks $script:MeStartTimeTicks
            }
            $null = Clear-MarketEngineControlFile -Path $pidPath -ProcessId $PID -StartTimeTicks $script:MeStartTimeTicks
        }
        if ($null -ne $script:MeLock) {
            try { $script:MeLock.Dispose() } catch {}
            $script:MeLock = $null
        }
    }
}