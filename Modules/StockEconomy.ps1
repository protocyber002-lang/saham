# StockEconomy.ps1 - Ekonomi Saham Lanjutan (Fase C-1)
# MarketEngine = pemilik tunggal Data\stocks.json + Data\companies.json.
# Aksi profil lewat antrian (pola queue.json):
#   trades.json          : log transaksi BELI/JUAL (utk bias tren ME)
#   ipo_requests.json    : permintaan IPO pemain
#   dividend_pool.json   : akumulasi fee dividen per saham pemain
#   dividend_payouts.json: payout dividen ke pemilik (GUI penjual memproses)
# GUI/web hanya menulis permintaan + membaca. Tulis atomik via Storage.ps1.
. (Join-Path $PSScriptRoot "DualWrite.ps1")

$Global:TradesPath        = Join-Path $PSScriptRoot "..\Data\trades.json"
$Global:IpoRequestsPath   = Join-Path $PSScriptRoot "..\Data\ipo_requests.json"
$Global:StockRequestsPath = Join-Path $PSScriptRoot "..\Data\stock_requests.json"
$Global:CompaniesPath     = Join-Path $PSScriptRoot "..\Data\companies.json"
$Global:DivPoolPath       = Join-Path $PSScriptRoot "..\Data\dividend_pool.json"
$Global:DivPayoutsPath    = Join-Path $PSScriptRoot "..\Data\dividend_payouts.json"
$Global:WorkCfgPath       = Join-Path $PSScriptRoot "..\Data\work_config.json"
$Global:SeLogPath         = Join-Path $PSScriptRoot "..\Data\market.log"
$Global:AnnouncementsPath = Join-Path $PSScriptRoot "..\Data\announcements.json"

# Default pengaturan (dioverride work_config.json, hot-reload via stempel mtime)
$script:SeCfg = @{
    BiasWindowSec      = 900.0   # jendela trade utk bias tren (detik)
    BiasMinTrader      = 2.0     # min profil berbeda agar bias aktif (anti-pompa)
    BiasSkalaLembar    = 500.0   # net lembar utk bias maksimum
    BiasMaxPctPerTick  = 0.004   # bias maks per tick (% harga)
    DividenPct         = 5.0     # fee dividen dari nilai beli saham pemain (%)
    DividenIntervalSec = 60.0    # interval pembagian dividen (detik)
}
$script:SeWorkCfgStamp = 0
$script:SeDivClock     = 0.0
$script:SeTradesCache  = $null
$script:SeTradesStamp  = -1

# Konteks payout aktif (dibaca scriptblock terkunci; tidak ada parameter lock)
$script:SePayoutOwner   = ""
$script:SePayoutTicker  = ""
$script:SePayoutNominal = 0.0

function Get-SeCfg([string]$key, [double]$def) {
    try { if ($script:SeCfg.ContainsKey($key)) { return [double]$script:SeCfg[$key] } } catch { }
    return $def
}

function Write-SeLog([string]$msg) {
    $stamp = [DateTime]::Now.ToString("HH:mm:ss")
    try {
        [System.IO.File]::AppendAllText($Global:SeLogPath, "[$stamp] $msg`r`n")
    } catch { }
    $color = "Gray"
    if ($msg -match "ERROR|WARN") { $color = "Yellow" }
    try { Write-Host "[$stamp] $msg" -ForegroundColor $color } catch { }
}

function Add-SeAnnouncement([string]$msg, [string]$MirrorKey = '') {
    try {
        $null = Write-DualWriteAnnouncement -Path $Global:AnnouncementsPath -TimeIso ([DateTime]::UtcNow.ToString('o')) -Message $msg -MirrorKey $MirrorKey
    } catch { }
}

function Reload-SeConfig {
    try {
        if (Test-Path $Global:WorkCfgPath) {
            $mt = (Get-Item $Global:WorkCfgPath).LastWriteTimeUtc.Ticks
            if ($mt -ne $script:SeWorkCfgStamp) {
                $script:SeWorkCfgStamp = $mt
                $wc = Read-JsonSafe $Global:WorkCfgPath $null
                if ($null -ne $wc) {
                    foreach ($pair in @(
                        @('Saham_BiasWindowSec', 'BiasWindowSec'),
                        @('Saham_BiasMinTrader', 'BiasMinTrader'),
                        @('Saham_BiasSkalaLembar', 'BiasSkalaLembar'),
                        @('Saham_BiasMaxPctPerTick', 'BiasMaxPctPerTick'),
                        @('Saham_DividenPct', 'DividenPct'),
                        @('Saham_DividenIntervalSec', 'DividenIntervalSec'))) {
                        $p = $wc.PSObject.Properties[$pair[0]]
                        if ($null -ne $p) { try { $script:SeCfg[$pair[1]] = [double]$p.Value } catch { } }
                    }
                    if ((Get-SeCfg 'BiasWindowSec' 900.0) -lt 1.0) { $script:SeCfg['BiasWindowSec'] = 1.0 }
                    if ((Get-SeCfg 'BiasMinTrader' 2.0) -lt 1.0) { $script:SeCfg['BiasMinTrader'] = 1.0 }
                    if ((Get-SeCfg 'BiasSkalaLembar' 500.0) -lt 1.0) { $script:SeCfg['BiasSkalaLembar'] = 1.0 }
                    if ((Get-SeCfg 'BiasMaxPctPerTick' 0.004) -lt 0.0) { $script:SeCfg['BiasMaxPctPerTick'] = 0.0 }
                    if ((Get-SeCfg 'DividenPct' 5.0) -lt 0.0) { $script:SeCfg['DividenPct'] = 0.0 }
                    if ((Get-SeCfg 'DividenIntervalSec' 60.0) -lt 1.0) { $script:SeCfg['DividenIntervalSec'] = 1.0 }
                }
            }
        }
    } catch { }
}

# --- SISI GUI/WEB (tulis antrian, read-only lainnya) ---

function Send-TradeLog($t) {
    try {
        $ticker = [string](Get-EntryField $t 'Ticker')
        $side = [string](Get-EntryField $t 'Side')
        if ($ticker.Length -eq 0 -or $side.Length -eq 0) { return $false }
        $qty = ConvertTo-DualWriteDouble (Get-EntryField $t 'Qty')
        $price = ConvertTo-DualWriteDouble (Get-EntryField $t 'Price')
        if ($null -eq $qty -or $null -eq $price) { return $false }
        $mirrorKeyValue = Get-EntryField $t 'MirrorKey'
        $mirrorKey = ''
        if ($null -ne $mirrorKeyValue) {
            if ($mirrorKeyValue -is [System.Collections.IDictionary] -or $mirrorKeyValue -is [System.Management.Automation.PSCustomObject] -or ($mirrorKeyValue -is [System.Collections.IEnumerable] -and $mirrorKeyValue -isnot [string])) { return $false }
            $mirrorKey = [string]$mirrorKeyValue
        }
        $mirrorKey = $mirrorKey.Trim()
        if ([string]::IsNullOrWhiteSpace($mirrorKey)) { $mirrorKey = [Guid]::NewGuid().ToString('N') }
        if ($mirrorKey.Length -gt 128) { return $false }
        $secValue = Get-EntryField $t 'Sec'
        if ($null -eq $secValue) { $sec = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() }
        else {
            $sec = ConvertTo-DualWriteInt64 $secValue
            if ($null -eq $sec) { return $false }
        }
        $timeValue = Get-EntryField $t 'Time'
        if ($null -eq $timeValue -or [string]::IsNullOrWhiteSpace([string]$timeValue)) { $timeIso = [DateTime]::UtcNow.ToString('o') }
        else {
            $timeIso = [string]$timeValue
            if ($null -eq (ConvertTo-DualWriteTimeKey $timeIso)) { return $false }
        }
        $entry = [PSCustomObject]@{
            Ticker = $ticker
            Side = $side
            Qty = $qty
            Price = $price
            Trader = [string](Get-EntryField $t 'Trader')
            Sec = $sec
            Time = $timeIso
            MirrorKey = $mirrorKey
        }
        return (Write-DualWriteJsonEntry -Path $Global:TradesPath -Entry $entry -Kind 'trades' -Cap 500)
    } catch { return $false }
}

function Send-IpoRequest($req) {
    $entry = [PSCustomObject]@{
        Action  = "IPO"
        Profile = [string]$req.Profile
        Ticker  = [string]$req.Ticker
        Name    = [string]$req.Name
        Shares  = [double]$req.Shares
        Harga   = [double]$req.Harga
    }
    $res = Invoke-WithFileLock -Path "$Global:IpoRequestsPath.lock" -TimeoutMs 2000 -ScriptBlock {
        $list = Read-JsonSafe $Global:IpoRequestsPath @()
        if ($null -eq $list) { $list = @() }
        $list = @($list) + @($entry)
        if ($list.Count -gt 50) { $list = @($list | Select-Object -Last 50) }
        return (Write-JsonSafe $Global:IpoRequestsPath @($list) 5 -LockHeld)
    }
    if ($null -eq $res) { return $false }
    return ([bool]$res)
}

# Delisting saham IPO pemain: cari semua pemegang lembar dari file profil (read-only).
function Get-StockHolders([string]$ticker) {
    $dir = Join-Path $PSScriptRoot "..\Data\profiles"
    $holders = @()
    try {
        if (-not (Test-Path $dir)) { return $holders }
        foreach ($f in @(Get-ChildItem $dir -Filter "*.json" -File -ErrorAction SilentlyContinue)) {
            try {
                $gs = Read-JsonSafe $f.FullName $null
                if ($null -eq $gs) { continue }
                $port = Get-EntryField $gs "Portfolio"
                if ($null -eq $port) { continue }
                $entry = $null
                if ($port -is [System.Collections.IDictionary]) {
                    if ($port.Contains($ticker)) { $entry = $port[$ticker] }
                } else {
                    $pp = $port.PSObject.Properties[$ticker]
                    if ($null -ne $pp) { $entry = $pp.Value }
                }
                if ($null -eq $entry) { continue }
                $sh = Get-EntryField $entry "Shares"
                $shares = 0.0
                if ($null -ne $sh) { try { $shares = [double]$sh } catch { } }
                if ($shares -gt 0) {
                    $holders += [PSCustomObject]@{ Owner = [System.IO.Path]::GetFileNameWithoutExtension($f.Name); Shares = $shares }
                }
            } catch { }
        }
    } catch { }
    return $holders
}

# Kirim permintaan delisting ke antrian stock_requests.json (ME satu-satunya eksekutor).
function Send-DelistRequest($req) {
    $entry = [PSCustomObject]@{
        Action  = "DelistStock"
        Ticker  = (([string]$req.Ticker).ToUpper())
        Profile = [string]$req.Profile
    }
    $res = Invoke-WithFileLock -Path "$Global:StockRequestsPath.lock" -TimeoutMs 2000 -ScriptBlock {
        $list = Read-JsonSafe $Global:StockRequestsPath @()
        if ($null -eq $list) { $list = @() }
        $list = @($list) + @($entry)
        if ($list.Count -gt 50) { $list = @($list | Select-Object -Last 50) }
        return (Write-JsonSafe $Global:StockRequestsPath @($list) 5 -LockHeld)
    }
    if ($null -eq $res) { return $false }
    return ([bool]$res)
}

function Send-DividendPool([string]$ticker, [double]$nominal) {
    $entry = [PSCustomObject]@{ Ticker = $ticker; Nominal = [Math]::Round($nominal, 2) }
    $res = Invoke-WithFileLock -Path "$Global:DivPoolPath.lock" -TimeoutMs 2000 -ScriptBlock {
        $list = Read-JsonSafe $Global:DivPoolPath @()
        if ($null -eq $list) { $list = @() }
        $list = @($list) + @($entry)
        if ($list.Count -gt 2000) { $list = @($list | Select-Object -Last 2000) }
        return (Write-JsonSafe $Global:DivPoolPath @($list) 5 -LockHeld)
    }
    if ($null -eq $res) { return $false }
    return ([bool]$res)
}

function Get-Companies {
    $parsed = Read-JsonSafe $Global:CompaniesPath $null
    if ($null -eq $parsed) { return @() }
    return @($parsed)
}

function Get-DividendPayouts {
    $parsed = Read-JsonSafe $Global:DivPayoutsPath $null
    if ($null -eq $parsed) { return @() }
    return @($parsed)
}

function Save-DividendPayouts($list, [switch]$LockHeld) {
    return (Write-JsonSafe $Global:DivPayoutsPath @($list) 5 -LockHeld:$LockHeld)
}

# --- SISI MARKETENGINE ---

# Cache baca trades.json (stempel mtime) - dipanggil tiap tick ME.
function Get-TradesCached {
    try {
        if (-not (Test-Path $Global:TradesPath)) { return @() }
        $mt = (Get-Item $Global:TradesPath).LastWriteTimeUtc.Ticks
        if ($mt -eq $script:SeTradesStamp -and $null -ne $script:SeTradesCache) { return $script:SeTradesCache }
        $parsed = Read-JsonSafe $Global:TradesPath $null
        if ($null -eq $parsed) { return @() }
        $script:SeTradesCache = @($parsed)
        $script:SeTradesStamp = $mt
        return $script:SeTradesCache
    } catch { return @() }
}

# Peta bias per ticker (% per tick). Anti-pompa: min trader berbeda + saturasi + jendela.
function Get-StockBiasMap {
    Reload-SeConfig
    $map = @{}
    try {
        $trades = @(Get-TradesCached)
        if ($trades.Count -eq 0) { return $map }
        $nowSec = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
        $window = Get-SeCfg 'BiasWindowSec' 900.0
        $minTrader = [int](Get-SeCfg 'BiasMinTrader' 2.0)
        $skala = Get-SeCfg 'BiasSkalaLembar' 500.0
        $maxPct = Get-SeCfg 'BiasMaxPctPerTick' 0.004
        $buy = @{}
        $sell = @{}
        $traders = @{}
        foreach ($t in $trades) {
            $tkP = $t.PSObject.Properties['Ticker']
            if ($null -eq $tkP) { continue }
            $tk = [string]$tkP.Value
            if ($tk -eq "") { continue }
            $sec = 0
            $sP = $t.PSObject.Properties['Sec']
            if ($null -ne $sP) { try { $sec = [long]$sP.Value } catch { $sec = 0 } }
            if ($sec -gt 0 -and ($nowSec - $sec) -gt $window) { continue }
            $qty = 0.0
            $qP = $t.PSObject.Properties['Qty']
            if ($null -ne $qP) { try { $qty = [double]$qP.Value } catch { $qty = 0.0 } }
            $side = ""
            $sdP = $t.PSObject.Properties['Side']
            if ($null -ne $sdP) { $side = [string]$sdP.Value }
            $tr = ""
            $trP = $t.PSObject.Properties['Trader']
            if ($null -ne $trP) { $tr = [string]$trP.Value }
            if ($side -ieq "BELI") {
                if (-not $buy.ContainsKey($tk)) { $buy[$tk] = 0.0 }
                $buy[$tk] += $qty
            } elseif ($side -ieq "JUAL") {
                if (-not $sell.ContainsKey($tk)) { $sell[$tk] = 0.0 }
                $sell[$tk] += $qty
            } else { continue }
            if (-not $traders.ContainsKey($tk)) { $traders[$tk] = @{} }
            if (-not $traders[$tk].ContainsKey($tr)) { $traders[$tk][$tr] = $true }
        }
        $allTk = @()
        foreach ($tk in @($buy.Keys)) { $allTk += $tk }
        foreach ($tk in @($sell.Keys)) { if (-not ($allTk -contains $tk)) { $allTk += $tk } }
        foreach ($tk in $allTk) {
            if (-not $buy.ContainsKey($tk)) { $buy[$tk] = 0.0 }
            if (-not $sell.ContainsKey($tk)) { $sell[$tk] = 0.0 }
            $net = $buy[$tk] - $sell[$tk]
            if ($net -eq 0) { continue }
            $nTrader = 0
            if ($traders.ContainsKey($tk)) { $nTrader = $traders[$tk].Keys.Count }
            if ($nTrader -lt $minTrader) { continue }
            $frac = [Math]::Min(1.0, [Math]::Abs($net) / $skala)
            $bias = $maxPct * $frac
            if ($net -lt 0) { $bias = -$bias }
            $map[$tk] = $bias
        }
    } catch { }
    return $map
}

# Proses permintaan IPO pemain. Mengembalikan daftar saham (mungkin bertambah).
function Process-IpoRequests($stocks) {
    Reload-SeConfig
    try {
        $reqs = Read-JsonSafe $Global:IpoRequestsPath $null
        if ($null -eq $reqs -or @($reqs).Count -eq 0) { return $stocks }
        $hadReqs = $true
        $companies = @(Get-Companies)
        $out = @($stocks)
        $changed = $false
        foreach ($r in @($reqs)) {
            if ($null -eq $r) { continue }
            $actP = $r.PSObject.Properties['Action']
            if ($null -eq $actP -or [string]$actP.Value -ne "IPO") { continue }
            $prof = ""
            $pp = $r.PSObject.Properties['Profile']
            if ($null -ne $pp) { $prof = [string]$pp.Value }
            $ticker = ""
            $tp = $r.PSObject.Properties['Ticker']
            if ($null -ne $tp) { $ticker = (([string]$tp.Value).ToUpper()) -replace '[^A-Z0-9]', '' }
            $name = ""
            $np = $r.PSObject.Properties['Name']
            if ($null -ne $np) { $name = [string]$np.Value }
            $shares = 0.0
            $sp = $r.PSObject.Properties['Shares']
            if ($null -ne $sp) { try { $shares = [double]$sp.Value } catch { $shares = 0.0 } }
            $harga = 0.0
            $hp = $r.PSObject.Properties['Harga']
            if ($null -ne $hp) { try { $harga = [double]$hp.Value } catch { $harga = 0.0 } }
            if ($prof -eq "" -or $ticker.Length -lt 3 -or $ticker.Length -gt 6 -or $name -eq "" -or $shares -lt 100 -or $shares -gt 100000 -or $harga -le 0) {
                Write-SeLog ("[SAHAM][WARN] Permintaan IPO tidak valid ({0}/{1}) - dibuang" -f $prof, $ticker)
                continue
            }
            $exists = $false
            foreach ($s in $out) { if ([string]$s.Ticker -eq $ticker) { $exists = $true; break } }
            if (-not $exists) { foreach ($c in $companies) { if ([string]$c.Ticker -eq $ticker) { $exists = $true; break } } }
            if ($exists) { Write-SeLog ("[SAHAM][WARN] IPO {0} ditolak: ticker sudah dipakai" -f $ticker); continue }
            $hasIpo = $false
            foreach ($c in $companies) {
                $op = $c.PSObject.Properties['Owner']
                if ($null -eq $op -or [string]$op.Value -ine $prof) { continue }
                # perusahaan yang sudah Delisted tidak menghalangi IPO baru
                $stC = $c.PSObject.Properties['Status']
                if ($null -ne $stC -and ([string]$stC.Value) -ne "AKTIF") { continue }
                $hasIpo = $true; break
            }
            if ($hasIpo) { Write-SeLog ("[SAHAM][WARN] IPO {0} ditolak: {1} sudah punya perusahaan (1 IPO per profil)" -f $ticker, $prof); continue }
            $out += @{
                Ticker = $ticker; Name = $name; Price = [Math]::Round($harga, 2)
                History = @(); Trend = 0; TrendTimeLeft = 0
                IsPlayer = $true; Owner = $prof; DivPool = 0.0; DivPaid = 0.0
            }
            $companies += [PSCustomObject]@{
                Ticker = $ticker; Name = $name; Owner = $prof
                ListedAt = [DateTime]::UtcNow.ToString('o')
                HargaPapan = [Math]::Round($harga, 2); Lembar = $shares
                DivPaid = 0.0; Status = "AKTIF"
            }
            $changed = $true
            Write-SeLog ("[SAHAM] IPO {0} ({1}) terdaftar oleh {2} - {3} lembar @ Rp {4:N0}" -f $ticker, $name, $prof, $shares, $harga)
            Add-SeAnnouncement ("Perusahaan {0} ({1}) IPO oleh {2} - {3} lembar @ Rp {4:N0}" -f $name, $ticker, $prof, $shares, $harga)
        }
        if ($changed) { Write-JsonSafe $Global:CompaniesPath @($companies) 5 | Out-Null }
        # Fase 5b: cermin companies ke SQLite (silent-fail, JSON tetap sumber kebenaran)
        if ($changed) { try { Mirror-SeCompanies @($companies) } catch { } }
        if ($hadReqs) { Write-JsonSafe $Global:IpoRequestsPath @() 5 | Out-Null }
        return $out
    } catch { return $stocks }
}

# Permintaan AdminGUI (tambah saham / ganti nama) - ME satu-satunya penulis stocks.json.
# Dulu AdminGUI menulis stocks.json langsung -> tertimpa tulisan ME tiap tick (saham hilang,
# kartu tak muncul, pengumuman dobel karena user menambah ulang). Sekarang lewat antrian.
function Process-AdminStockRequests($stocks) {
    try {
        $reqs = Read-JsonSafe $Global:StockRequestsPath $null
        if ($null -eq $reqs -or @($reqs).Count -eq 0) { return $stocks }
        $out = @($stocks)
        $changed = $false
        $companies = @()
        foreach ($r in @($reqs)) {
            if ($null -eq $r) { continue }
            $actP = $r.PSObject.Properties['Action']
            if ($null -eq $actP) { continue }
            $act = [string]$actP.Value
            $ticker = ""
            $tp = $r.PSObject.Properties['Ticker']
            if ($null -ne $tp) { $ticker = (([string]$tp.Value).ToUpper()) -replace '[^A-Z0-9]', '' }
            if ($act -eq "AddStock") {
                $name = ""
                $np = $r.PSObject.Properties['Name']
                if ($null -ne $np) { $name = ([string]$np.Value).Trim() }
                if ($name.Length -gt 40) { $name = $name.Substring(0, 40) }
                $price = 0.0
                $pp = $r.PSObject.Properties['Price']
                if ($null -ne $pp) { try { $price = [double]$pp.Value } catch { $price = 0.0 } }
                if ($ticker -notmatch '^[A-Z0-9]{1,8}$' -or $name -eq "" -or $price -le 0) {
                    Write-SeLog ("[SAHAM][WARN] Permintaan tambah saham tidak valid ({0}) - dibuang" -f $ticker)
                    continue
                }
                $exists = $false
                foreach ($s in $out) { if ([string]$s.Ticker -eq $ticker) { $exists = $true; break } }
                if (-not $exists) {
                    if ($companies.Count -eq 0) { $companies = @(Get-Companies) }
                    foreach ($c in $companies) { if ([string]$c.Ticker -eq $ticker) { $exists = $true; break } }
                }
                if ($exists) { Write-SeLog ("[SAHAM][WARN] Tambah saham {0} ditolak: ticker sudah dipakai" -f $ticker); continue }
                $hist = @()
                $hp = $r.PSObject.Properties['History']
                if ($null -ne $hp -and $null -ne $hp.Value) { $hist = @($hp.Value) }
                $out += @{
                    Ticker = $ticker; Name = $name; Price = [Math]::Round($price, 2)
                    History = $hist; Trend = 0; TrendTimeLeft = 0
                }
                $changed = $true
                Write-SeLog ("[SAHAM] Saham {0} ({1}) ditambahkan via Admin - harga awal Rp {2:N2}" -f $name, $ticker, $price)
                Add-SeAnnouncement ("Saham baru: {0} ({1}) - harga awal Rp {2}" -f $name, $ticker, [Math]::Round($price, 2))
            }
            elseif ($act -eq "RenameStock") {
                $newName = ""
                $np = $r.PSObject.Properties['NewName']
                if ($null -ne $np) { $newName = ([string]$np.Value).Trim() }
                if ($newName.Length -gt 40) { $newName = $newName.Substring(0, 40) }
                if ($ticker -eq "" -or $newName -eq "") { continue }
                $oldName = ""
                foreach ($s in $out) {
                    if ([string]$s.Ticker -eq $ticker) { $oldName = [string]$s.Name; $s.Name = $newName }
                }
                if ($oldName -ne "") {
                    $changed = $true
                    Write-SeLog ("[SAHAM] Saham {0} berganti nama: {1} -> {2} (via Admin)" -f $ticker, $oldName, $newName)
                    Add-SeAnnouncement ("Saham {0} berganti nama: {1} -> {2}" -f $ticker, $oldName, $newName)
                }
            }
            elseif ($act -eq "DelistStock") {
                # Delisting saham IPO pemain: pemegang lembar dikompensasi di harga terakhir
                # lewat antrian payout (Jenis=Delist), lalu saham ditarik dari pasar.
                $profReq = ""
                $prP = $r.PSObject.Properties['Profile']
                if ($null -ne $prP) { $profReq = [string]$prP.Value }
                if ($ticker -eq "") { continue }
                $idxS = -1
                for ($i = 0; $i -lt $out.Count; $i++) { if ([string]$out[$i].Ticker -eq $ticker) { $idxS = $i; break } }
                if ($idxS -lt 0) { Write-SeLog ("[SAHAM][WARN] Delist {0} ditolak: saham tidak ada di pasar" -f $ticker); continue }
                $sD = $out[$idxS]
                if (-not $sD.ContainsKey('IsPlayer') -or -not $sD.IsPlayer) { Write-SeLog ("[SAHAM][WARN] Delist {0} ditolak: bukan saham IPO pemain (saham non-pemain dihapus via vote)" -f $ticker); continue }
                $ownerD = ""
                if ($sD.ContainsKey('Owner')) { $ownerD = [string]$sD.Owner }
                if ($ownerD -eq "") { Write-SeLog ("[SAHAM][WARN] Delist {0} ditolak: saham pemain tanpa pemilik" -f $ticker); continue }
                if ($profReq -ne "" -and $profReq -ine $ownerD) { Write-SeLog ("[SAHAM][WARN] Delist {0} ditolak: {1} bukan pemilik (pemilik = {2})" -f $ticker, $profReq, $ownerD); continue }
                $lastPx = 0.0
                try { $lastPx = [double]$sD.Price } catch { }
                if ($lastPx -le 0) { Write-SeLog ("[SAHAM][WARN] Delist {0} ditolak: harga terakhir tidak valid" -f $ticker); continue }
                $holders = @(Get-StockHolders $ticker)
                $script:SeDelistHolders = $holders
                $script:SeDelistTicker = $ticker
                $script:SeDelistPrice = $lastPx
                $paid = Invoke-WithFileLock -Path "$Global:DivPayoutsPath.lock" -TimeoutMs 2000 -ScriptBlock {
                    $list = Read-JsonSafe $Global:DivPayoutsPath @()
                    if ($null -eq $list) { $list = @() }
                    foreach ($h in $script:SeDelistHolders) {
                        $nomD = [Math]::Round([double]$h.Shares * $script:SeDelistPrice, 2)
                        if ($nomD -le 0) { continue }
                        $list += [PSCustomObject]@{
                            Id = [Guid]::NewGuid().ToString("N")
                            Owner = [string]$h.Owner; Ticker = [string]$script:SeDelistTicker
                            Nominal = $nomD
                            Time = [DateTime]::UtcNow.ToString('o'); Status = "Menunggu"
                            Jenis = "Delist"
                        }
                    }
                    if (@($list).Count -gt 200) { $list = @($list | Select-Object -Last 200) }
                    if (Write-JsonSafe $Global:DivPayoutsPath @($list) 5 -LockHeld) {
                        Mirror-SeDivPayouts @($list)
                        return $true
                    }
                    return $false
                }
                if (-not $paid) { Write-SeLog ("[SAHAM][WARN] Delist {0} ditunda: gagal menulis antrian payout kompensasi" -f $ticker); continue }
                $newOut = @()
                for ($i = 0; $i -lt $out.Count; $i++) { if ($i -ne $idxS) { $newOut += $out[$i] } }
                $out = $newOut
                $changed = $true
                if ($companies.Count -eq 0) { $companies = @(Get-Companies) }
                foreach ($c in $companies) {
                    if ([string]$c.Ticker -eq $ticker) {
                        $c | Add-Member -MemberType NoteProperty -Name Status -Value "Delisted" -Force
                        break
                    }
                }
                $totalComp = 0.0
                foreach ($h in $holders) { $totalComp += [Math]::Round([double]$h.Shares * $lastPx, 2) }
                $aktor = "Admin"
                if ($profReq -ne "") { $aktor = $profReq }
                Write-SeLog ("[SAHAM] Delisting {0} ({1}) oleh {2} - {3} pemegang dikompensasi Rp {4:N0} di harga terakhir" -f $ticker, [string]$sD.Name, $aktor, $holders.Count, $totalComp)
                Add-SeAnnouncement ("Saham {0} ({1}) delisting oleh {2} - pemegang lembar dikompensasi otomatis di harga terakhir Rp {3:N0}" -f $ticker, [string]$sD.Name, $aktor, $totalComp)
            }
        }
        if ($changed -and @($companies).Count -gt 0) { Write-JsonSafe $Global:CompaniesPath @($companies) 5 | Out-Null }
        # Fase 5b: cermin companies ke SQLite (silent-fail, JSON tetap sumber kebenaran)
        if ($changed -and @($companies).Count -gt 0) { try { Mirror-SeCompanies @($companies) } catch { } }
        Write-JsonSafe $Global:StockRequestsPath @() 5 | Out-Null
        return $out
    } catch { return $stocks }
}

# Akumulasi pool dividen + pembagian berkala ke antrian payout.
function Tick-Dividend($stocks) {
    Reload-SeConfig
    try {
        $out = @($stocks)
        $changed = $false
        $pool = Read-JsonSafe $Global:DivPoolPath $null
        if ($null -ne $pool -and @($pool).Count -gt 0) {
            foreach ($e in @($pool)) {
                $tkP = $e.PSObject.Properties['Ticker']
                if ($null -eq $tkP) { continue }
                $nom = 0.0
                $nP = $e.PSObject.Properties['Nominal']
                if ($null -ne $nP) { try { $nom = [double]$nP.Value } catch { $nom = 0.0 } }
                if ($nom -le 0) { continue }
                for ($i = 0; $i -lt $out.Count; $i++) {
                    if ([string]$out[$i].Ticker -eq [string]$tkP.Value) {
                        if (-not $out[$i].ContainsKey('DivPool')) { $out[$i].DivPool = 0.0 }
                        $out[$i].DivPool = [double]$out[$i].DivPool + $nom
                        $changed = $true
                        break
                    }
                }
            }
            Write-JsonSafe $Global:DivPoolPath @() 5 | Out-Null
        }
        $script:SeDivClock += 1.0
        $interval = Get-SeCfg 'DividenIntervalSec' 60.0
        if ($script:SeDivClock -ge $interval) {
            $script:SeDivClock = 0.0
            $due = @()
            foreach ($s in $out) {
                if (-not $s.ContainsKey('IsPlayer') -or -not $s.IsPlayer) { continue }
                $poolAmt = 0.0
                if ($s.ContainsKey('DivPool')) { $poolAmt = [double]$s.DivPool }
                if ($poolAmt -le 0) { continue }
                $owner = ""
                if ($s.ContainsKey('Owner')) { $owner = [string]$s.Owner }
                if ($owner -eq "") { continue }
                $due += @{ S = $s; Owner = $owner; Ticker = [string]$s.Ticker; Amt = [Math]::Round($poolAmt, 2) }
            }
            $script:SeDueList = $due
            $paid = Invoke-WithFileLock -Path "$Global:DivPayoutsPath.lock" -TimeoutMs 2000 -ScriptBlock {
                $list = Read-JsonSafe $Global:DivPayoutsPath @()
                if ($null -eq $list) { $list = @() }
                $origCount = @($list).Count
                $kept = @()
                foreach ($x in @($list)) {
                    $st = $x.PSObject.Properties['Status']
                    if ($null -ne $st -and [string]$st.Value -eq "Lunas") { continue }
                    $kept += $x
                }
                foreach ($d in $script:SeDueList) {
                    $kept += [PSCustomObject]@{
                        Id = [Guid]::NewGuid().ToString("N")
                        Owner = [string]$d.Owner; Ticker = [string]$d.Ticker
                        Nominal = [double]$d.Amt
                        Time = [DateTime]::UtcNow.ToString('o'); Status = "Menunggu"
                    }
                }
                if ($kept.Count -gt 200) { $kept = @($kept | Select-Object -Last 200) }
                if ($kept.Count -ne $origCount -or $script:SeDueList.Count -gt 0) {
                    if (Write-JsonSafe $Global:DivPayoutsPath @($kept) 5 -LockHeld) {
                        # Fase 3b: cermin antrean payout ke SQLite (silent-fail)
                        Mirror-SeDivPayouts @($kept)
                        return $true
                    }
                    return $false
                }
                return $true
            }
            if ($paid) {
                foreach ($d in $due) {
                    $d.S.DivPool = 0.0
                    if ($d.S.ContainsKey('DivPaid')) { $d.S.DivPaid = [double]$d.S.DivPaid + $d.Amt } else { $d.S.DivPaid = $d.Amt }
                    $changed = $true
                    Write-SeLog ("[SAHAM] Dividen {0} dibayarkan ke {1}: Rp {2:N0}" -f $d.Ticker, $d.Owner, $d.Amt)
                }
            }
        }
        if ($paid -and @($due).Count -gt 0) {
            try {
                $companiesNow = @(Get-Companies)
                $compChanged = $false
                foreach ($d in $due) {
                    foreach ($c in $companiesNow) {
                        if ([string]$c.Ticker -eq [string]$d.Ticker -and $null -ne $c.PSObject.Properties['DivPaid']) {
                            $c.DivPaid = [double]$d.S.DivPaid
                            $compChanged = $true
                            break
                        }
                    }
                }
                if ($compChanged) {
                    Write-JsonSafe $Global:CompaniesPath @($companiesNow) 5 | Out-Null
                    try { Mirror-SeCompanies @($companiesNow) } catch { }
                }
            } catch { }
        }
        if ($changed) { return $out }
        return $stocks
    } catch { return $stocks }
}
