# AdminGUI.ps1 - Admin ClickTycoonIdle: atur Tab Kerja via Data\work_config.json
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$AdminRoot = Split-Path -Parent $PSScriptRoot
$AdminWorkCfgPath = Join-Path $AdminRoot "Data\work_config.json"
$AdminConfigPath = Join-Path $AdminRoot "Core\Config.ps1"
$AdminStocksPath = Join-Path $AdminRoot "Data\stocks.json"
$AdminStockReqPath = Join-Path $AdminRoot "Data\stock_requests.json"
$AdminVotesPath = Join-Path $AdminRoot "Data\stock_votes.json"
$AdminAnnouncePath = Join-Path $AdminRoot "Data\announcements.json"
$AdminProfilesDir = Join-Path $AdminRoot "Data\profiles"

# --- SINGLETON: hanya SATU instance Admin GUI (hanya TUI Start-Game yang boleh multi-instance) ---
$script:InstLockPath = Join-Path $AdminRoot "Data\admingui.lock"
$_dataDir = Split-Path -Parent $script:InstLockPath
if (-not (Test-Path $_dataDir)) { try { New-Item -ItemType Directory -Path $_dataDir | Out-Null } catch {} }
try {
    $script:InstLock = [System.IO.File]::Open($script:InstLockPath, [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
    try { [System.IO.File]::WriteAllText($script:InstLockPath, "$PID") } catch {}
} catch {
    $holder = ""
    try { $holder = [System.IO.File]::ReadAllText($script:InstLockPath).Trim() } catch {}
    if ($holder -eq "") { $holder = "tidak diketahui" }
    try { [System.Windows.Forms.MessageBox]::Show("Admin GUI sudah berjalan (PID $holder). Hanya satu instance yang diizinkan.", "Sudah Berjalan") | Out-Null } catch { Write-Host "[Admin GUI] Sudah berjalan (PID $holder)" }
    exit 1
}

$Global:Config = @{}
if (Test-Path $AdminConfigPath) { . $AdminConfigPath }
. (Join-Path $AdminRoot "Modules\DualWrite.ps1")

$ColorBg      = [System.Drawing.Color]::FromArgb(24, 24, 28)
$ColorPanel   = [System.Drawing.Color]::FromArgb(36, 36, 42)
$ColorText    = [System.Drawing.Color]::FromArgb(220, 220, 225)
$ColorAccent  = [System.Drawing.Color]::FromArgb(0, 150, 255)
$ColorSuccess = [System.Drawing.Color]::FromArgb(0, 200, 100)
$ColorWarn    = [System.Drawing.Color]::FromArgb(255, 190, 80)

$GroupDefs = @(
    @{ Nama = "Matematika"; Baris = @(
        @{ K = 'MathWorkRewardBase'; D = 'Hadiah dasar jawaban benar (Rp)' }
        @{ K = 'MathWorkAutoMult'; D = 'Pengganda auto-click setelah menjawab' }
        @{ K = 'MathWorkAutoSec'; D = 'Durasi auto-click (detik)' }
        @{ K = 'MathWorkFastBonusClickMult'; D = 'Bonus klik jawaban cepat (x)' }
        @{ K = 'MathWorkFastBonusClickSec'; D = 'Durasi bonus klik cepat (detik)' }
        @{ K = 'MathWorkStreakTarget'; D = 'Jumlah benar tanpa skip untuk bonus sesi' }
        @{ K = 'MathWorkStreakBonus'; D = 'Bonus cash sesi matematika (Rp)' }
        @{ K = 'MathWorkStreakFastSec'; D = 'Batas waktu sesi agar bonus x pengali (detik)' }
        @{ K = 'MathWorkStreakFastMult'; D = 'Pengali bonus sesi cepat (2 = x2)' }
    ) }
    @{ Nama = "Ketik Ulang"; Baris = @(
        @{ K = 'TypeWorkBonusTarget'; D = 'Jumlah task benar untuk bonus' }
        @{ K = 'TypeWorkBonusCash'; D = 'Bonus cash ketik ulang (Rp)' }
        @{ K = 'TypeWorkBonusFastSec'; D = 'Batas waktu agar bonus x pengali (detik)' }
        @{ K = 'TypeWorkBonusFastMult'; D = 'Pengali bonus cepat (2 = x2)' }
        @{ K = 'TypeWorkBonusMinSimPct'; D = 'Kemiripan minimal dihitung benar (%)' }
    ) }
    @{ Nama = "Clicker"; Baris = @(
        @{ K = 'ClickerUpgradeBase'; D = 'Biaya dasar upgrade clicker (Rp)' }
        @{ K = 'ClickerUpgradeMul'; D = 'Pengali biaya upgrade (1.15 = +15%)' }
        @{ K = 'ClickerAutoPerLvl'; D = 'Auto income per level (per detik)' }
    ) }
    @{ Nama = "Bangunan"; Baris = @(
        @{ K = 'BuildSellMarkupPct'; D = 'Markup harga jual rumah (%)' }
        @{ K = 'SellTaxPct'; D = 'Pajak jual rumah (%)' }
        @{ K = 'SellMaterialBonusPct'; D = 'Bonus bahan tiap jual rumah (%)' }
        @{ K = 'HebelPrice'; D = 'Harga hebel (Rp/pcs)' }
        @{ K = 'SemenPrice'; D = 'Harga semen (Rp/sak)' }
        @{ K = 'PasirPrice'; D = 'Harga pasir (Rp/m3)' }
        @{ K = 'BajaBetonPrice'; D = 'Harga baja beton (Rp/ton)' }
    ) }
    @{ Nama = "Rumah"; Baris = @() }
    @{ Nama = "Pekerja"; Baris = @(
        @{ K = 'WorkerBaseCost'; D = 'Upah rekrut pekerja pertama (Rp)' }
        @{ K = 'WorkerCostGrowth'; D = 'Pengali harga rekrut berikutnya (x)' }
        @{ K = 'WorkerXpPerLevel'; D = 'XP untuk naik 1 level' }
        @{ K = 'WorkerSpeedBonusPerLvl'; D = 'Bonus kecepatan per level (0.02 = +2%)' }
    ) }
    @{ Nama = "Kontrak & Lelang"; Baris = @(
        @{ K = 'ContractRewardMath'; D = 'Nilai klaim kontrak Matematika (Rp)' }
        @{ K = 'ContractRewardType'; D = 'Nilai klaim kontrak Ketik Ulang (Rp)' }
        @{ K = 'ContractRewardHouse'; D = 'Nilai klaim kontrak Bangun Rumah (Rp)' }
        @{ K = 'ContractRewardBase'; D = '(Lama) fallback jika nilai per jenis 0 (Rp)' }
        @{ K = 'ContractEarlyFinishBonus'; D = 'Bonus semua kontrak diklaim sebelum jam batas (Rp)' }
        @{ K = 'ContractEarlyFinishHour'; D = 'Jam batas WIB (9 = pukul 09.00)' }
        @{ K = 'AuctionDurationSec'; D = 'Durasi lelang (detik)' }
        @{ K = 'AuctionMaxMarkupPct'; D = 'Markup maksimum lelang (%)' }
    ) }
    @{ Nama = "Pasar Rumah"; Baris = @(
        @{ K = 'TempoPasar'; D = 'Tempo pasar (60 = 1 jam pasar = 1 menit nyata)' }
        @{ K = 'PasarRumah_DecayPersenPerJam'; D = 'Turun harga per jam tak laku (%)' }
        @{ K = 'PasarRumah_DecayLantaiPersen'; D = 'Lantai harga (% dari harga awal)' }
        @{ K = 'PasarRumah_PeluangBeliDiskon'; D = 'Peluang pembeli random per jam saat diskon (0.5 = 50%)' }
        @{ K = 'PasarRumah_PeluangBeliPenuh'; D = 'Peluang pembeli random per jam di harga penuh (0.05 = 5%)' }
        @{ K = 'PasarRumah_PajakJualPersen'; D = 'Pajak jual lewat pasar (%)' }
    ) }
    @{ Nama = "Ekonomi Saham"; Baris = @(
        @{ K = 'Saham_BiasWindowSec'; D = 'Jendela trade utk bias tren (detik)' }
        @{ K = 'Saham_BiasMinTrader'; D = 'Min profil berbeda agar bias tren aktif' }
        @{ K = 'Saham_BiasSkalaLembar'; D = 'Net lembar utk bias maksimum' }
        @{ K = 'Saham_BiasMaxPctPerTick'; D = 'Bias maks per tick (% harga)' }
        @{ K = 'Saham_DividenPct'; D = 'Fee dividen dari nilai beli saham IPO (%)' }
        @{ K = 'Saham_DividenIntervalSec'; D = 'Interval pembagian dividen (detik)' }
    ) }
    @{ Nama = "Smart Trading"; Baris = @(
        @{ K = 'SmartTradingPrice'; D = 'Harga 1 lembar pertama (Rp)' }
        @{ K = 'SmartTradingPriceStep'; D = 'Tambahan harga per lembar tambahan (Rp)' }
        @{ K = 'SmartTradingMaxUses'; D = 'Maksimal penggunaan sebelum cooldown' }
        @{ K = 'SmartTradingRiseTrigger'; D = 'Trigger naik dari harga beli (Rp)' }
        @{ K = 'SmartTradingDropTrigger'; D = 'Trigger turun dari puncak (Rp)' }
        @{ K = 'SmartTradingCooldownSec'; D = 'Lama cooldown (detik; preset tersedia)' }
    ) }
    @{ Nama = "Tambang"; Baris = @(
        @{ K = 'Mining_PasirFilterOpenCost'; D = 'Harga buka Pasir Filter (Rp)' }
        @{ K = 'Mining_HebelOpenCost'; D = 'Harga buka paket Hebel (Rp)' }
        @{ K = 'Mining_BajaBetonOpenCost'; D = 'Harga buka paket Baja Beton (Rp)' }
        @{ K = 'Mining_SemenOpenCost'; D = 'Harga buka paket Semen (Rp)' }
        @{ K = 'Mining_WarehouseCapacity'; D = 'Kapasitas gudang (unit)' }
        @{ K = 'Mining_BaseOutput'; D = 'Output dasar per stage/klik' }
        @{ K = 'Mining_UpgradeCostPct'; D = 'Upgrade dasar (% harga buka)' }
        @{ K = 'Mining_AutoRequiredLevel'; D = 'Level stage untuk otomatisasi' }
        @{ K = 'Mining_AutoCostPct'; D = 'Biaya otomatisasi (% harga buka)' }
        @{ K = 'Mining_AutoIntervalSec'; D = 'Interval otomatisasi (detik)' }
    ) }
    @{ Nama = "Sewa & Fasilitas"; Baris = @(
        @{ K = 'RentYieldPctPerHour'; D = 'Sewa dasar per jam (% nilai rumah)' }
        @{ K = 'Facility_Carport_Cost'; D = 'Carport: biaya pasang (Rp)' }
        @{ K = 'Facility_Carport_RentPct'; D = 'Carport: sewa naik (%)' }
        @{ K = 'Facility_Taman_Cost'; D = 'Taman: biaya pasang (Rp)' }
        @{ K = 'Facility_Taman_RentPct'; D = 'Taman: sewa naik (%)' }
        @{ K = 'Facility_Kolam_Cost'; D = 'Kolam: biaya pasang (Rp)' }
        @{ K = 'Facility_Kolam_RentPct'; D = 'Kolam: sewa naik (%)' }
        @{ K = 'Facility_Rooftop_Cost'; D = 'Rooftop: biaya pasang (Rp)' }
        @{ K = 'Facility_Rooftop_RentPct'; D = 'Rooftop: sewa naik (%)' }
    ) }
    @{ Nama = "Saham"; Baris = @() }
)

$Global:AdminBoxes = @{}

function Get-OverrideKeys {
    $set = @{}
    try {
        $wc = Read-JsonSafe $AdminWorkCfgPath $null
        if ($null -ne $wc) { foreach ($p in $wc.PSObject.Properties) { $set[$p.Name] = $true } }
    } catch { }
    return $set
}

function Format-AdminNumber([double]$v) {
    return $v.ToString([System.Globalization.CultureInfo]::InvariantCulture)
}

function Convert-AdminNumber([string]$txt) {
    $val = [double]::NaN
    if ([double]::TryParse($txt, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$val)) { return $val }
    $txt2 = $txt -replace ',', '.'
    if ([double]::TryParse($txt2, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$val)) { return $val }
    return [double]::NaN
}

function Set-AdminComboValue($box, [double]$value) {
    foreach ($item in $box.Items) {
        if ([Math]::Abs([double]$item.Value - $value) -lt 0.000001) {
            $box.SelectedItem = $item
            return
        }
    }
    $box.SelectedItem = $null
    $box.Text = Format-AdminNumber $value
}

function Save-WorkConfig([hashtable]$obj) {
    if (Write-JsonSafe $AdminWorkCfgPath $obj 10) { return $true }
    [System.Windows.Forms.MessageBox]::Show("Gagal menulis work_config.json setelah 10 percobaan (file mungkin terkunci proses lain).")
    return $false
}

function Read-AdminStocksRaw {
    $arr = Read-JsonSafe $AdminStocksPath @()
    if ($null -eq $arr) { return @() }
    return @($arr)
}

function Save-AdminStocksRaw($arr) {
    return (Write-JsonSafe $AdminStocksPath $arr 6)
}

$Global:AdminPendingStockRequests = New-Object System.Collections.Generic.List[object]
$Global:AdminWaitTimers = New-Object System.Collections.Generic.List[object]

function Test-AdminStockRequestExists {
    param($Items, $Req)

    foreach ($item in $Items) {
        $action = Get-EntryField $item 'Action'
        $ticker = Get-EntryField $item 'Ticker'
        $requested = Get-EntryField $item 'RequestedAt'
        if ($null -ne $action -and $null -ne $ticker -and $null -ne $requested -and
            [string]$action -eq [string]$Req.Action -and
            [string]$ticker -eq [string]$Req.Ticker -and
            [string]$requested -eq [string]$Req.RequestedAt) { return $true }
    }
    return $false
}

# Tulis permintaan saham ke antrian (diproses MarketEngine sebagai pemilik tunggal stocks.json)
function Save-AdminStockRequest($req) {
    $writeRequest = {
        $arr = @(Read-JsonSafe $AdminStockReqPath @())
        if ($null -eq $arr) { $arr = @() }
        if (-not (Test-AdminStockRequestExists -Items $arr -Req $req)) { $arr += $req }
        return (Write-JsonSafe $AdminStockReqPath $arr 4 -LockHeld -NonBlocking)
    }.GetNewClosure()
    try { $result = Invoke-WithFileLock -Path "$AdminStockReqPath.lock" -TimeoutMs 0 -NonBlocking -ScriptBlock $writeRequest } catch { $result = $null }
    if ($null -ne $result -and [bool]$result) { return $true }
    if (Test-AdminStockRequestExists -Items $Global:AdminPendingStockRequests -Req $req) { return $true }
    if ($Global:AdminPendingStockRequests.Count -ge 50) { return $false }
    $null = $Global:AdminPendingStockRequests.Add($req)
    return $true
}

function Process-AdminStockRequestQueue([switch]$Blocking) {
    if ($Global:AdminPendingStockRequests.Count -eq 0) { return }
    $req = $Global:AdminPendingStockRequests[0]
    $nonBlocking = -not $Blocking
    $writeRequest = {
        $arr = @(Read-JsonSafe $AdminStockReqPath @())
        if ($null -eq $arr) { $arr = @() }
        if (-not (Test-AdminStockRequestExists -Items $arr -Req $req)) { $arr += $req }
        return (Write-JsonSafe $AdminStockReqPath $arr 4 -LockHeld -NonBlocking:$nonBlocking)
    }.GetNewClosure()
    try { $result = Invoke-WithFileLock -Path "$AdminStockReqPath.lock" -TimeoutMs 3000 -NonBlocking:$nonBlocking -ScriptBlock $writeRequest } catch { $result = $null }
    if ($null -ne $result -and [bool]$result) { $null = $Global:AdminPendingStockRequests.RemoveAt(0) }
}

function Start-AdminWaitTimer {
    param([scriptblock]$Check, [scriptblock]$Callback, [int]$MaxTries = 20, [switch]$Gone, [string]$Ticker)

    $state = [PSCustomObject]@{
        Try = 0
        Timer = $null
        Check = $Check
        Callback = $Callback
        MaxTries = $MaxTries
        Gone = [bool]$Gone
        Ticker = $Ticker
    }
    $timer = New-Object System.Windows.Forms.Timer
    $state.Timer = $timer
    $timer.Interval = 500
    $timer.Add_Tick({
        $state.Try++
        $done = $false
        $result = $false
        try {
            if ($state.Gone) {
                $found = $false
                foreach ($s in (Read-AdminStocksRaw)) {
                    if ([string]$s.Ticker -eq $state.Ticker) { $found = $true; break }
                }
                if (-not $found) { $done = $true; $result = $true }
            } else {
                foreach ($s in (Read-AdminStocksRaw)) {
                    if (& $state.Check $s) { $done = $true; $result = $true; break }
                }
            }
        } catch { }
        if ($done -or $state.Try -ge $state.MaxTries) {
            $state.Timer.Stop()
            $null = $Global:AdminWaitTimers.Remove($state.Timer)
            $state.Timer.Dispose()
            & $state.Callback $result
        }
    }.GetNewClosure())
    $null = $Global:AdminWaitTimers.Add($timer)
    $timer.Start()
}

function Wait-AdminStockApplied {
    param([scriptblock]$Check, [scriptblock]$Callback, [int]$MaxTries = 20)
    Start-AdminWaitTimer -Check $Check -Callback $Callback -MaxTries $MaxTries
}

function Get-AdminStocks {
    $arr = @()
    foreach ($s in (Read-AdminStocksRaw)) {
        $divPaid = 0.0
        try { $divPaid = [double]$s.DivPaid } catch { }
        $arr += @{ Ticker = [string]$s.Ticker; Name = [string]$s.Name; Price = [double]$s.Price; DivPaid = $divPaid }
    }
    return $arr
}

function Add-AdminAnnounce($msg, [string]$MirrorKey = '') {
    try {
        $null = Write-DualWriteAnnouncement -Path $AdminAnnouncePath -TimeIso ([DateTime]::UtcNow.ToString('o')) -Message $msg -MirrorKey $MirrorKey
    } catch { }
}

function Test-AdminProfileLock($name) {
    $lp = Join-Path $AdminProfilesDir ($name + ".lock")
    if (-not (Test-Path $lp)) { return $null }
    try {
        $raw = [System.IO.File]::ReadAllText($lp, [System.Text.Encoding]::UTF8).Trim()
        $lockPid = 0
        [int]::TryParse((($raw -split '\|')[0]), [ref]$lockPid) | Out-Null
        if ($lockPid -gt 0) {
            try {
                if ($null -ne (Get-Process -Id $lockPid -ErrorAction Stop)) { return @{ Pid = $lockPid } }
            } catch { }
        }
        Remove-Item $lp -Force -ErrorAction SilentlyContinue
    } catch {
        Remove-Item $lp -Force -ErrorAction SilentlyContinue
    }
    return $null
}

function Test-AdminSmartTradingFlag([string]$name) {
    return ($name -eq 'SmartUses' -or $name -eq 'SmartCooldownUntil' -or $name -eq 'SmartCooldownStartedUtc' -or $name.StartsWith('PremST_') -or $name.StartsWith('PremSTBuy_') -or $name.StartsWith('PremSTPeak_'))
}

function Reset-AdminSmartTradingFlags($data) {
    $flags = Get-EntryField $data 'Flags'
    if ($null -eq $flags) { return 0 }
    $removed = 0
    if ($flags -is [System.Collections.IDictionary]) {
        foreach ($key in @($flags.Keys)) {
            if (Test-AdminSmartTradingFlag ([string]$key)) {
                $null = $flags.Remove($key)
                $removed++
            }
        }
    } else {
        foreach ($property in @($flags.PSObject.Properties)) {
            if (Test-AdminSmartTradingFlag ([string]$property.Name)) {
                $flags.PSObject.Properties.Remove($property.Name)
                $removed++
            }
        }
    }
    return $removed
}

function Read-AdminProfileForReset([string]$Path) {
    $raw = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
    $clean = $raw -replace "^\uFEFF", ""
    if ([string]::IsNullOrWhiteSpace($clean)) { throw "File profil kosong" }
    $data = ConvertFrom-Json -InputObject $clean
    if ($null -eq $data -or $data -is [System.Array]) { throw "Format profil tidak valid" }
    return $data
}

function Reset-AllProfilesSmartTrading {
    $updated = @()
    $skipped = @()
    $failed = @()
    $warnings = @()
    $files = @()
    if (Test-Path $AdminProfilesDir) {
        $files = @(Get-ChildItem $AdminProfilesDir -Filter "*.json" -File -ErrorAction SilentlyContinue)
    }
    foreach ($file in $files) {
        $name = $file.BaseName
        $lock = Test-AdminProfileLock $name
        if ($lock) {
            $skipped += ("{0} (PID {1})" -f $name, $lock.Pid)
            continue
        }
        try {
            $data = Read-AdminProfileForReset $file.FullName
            $null = Reset-AdminSmartTradingFlags $data
            $lockAgain = Test-AdminProfileLock $name
            if ($lockAgain) {
                $skipped += ("{0} (PID {1})" -f $name, $lockAgain.Pid)
                continue
            }
            if (-not (Write-JsonSafe $file.FullName $data 10)) {
                $failed += $name
                continue
            }
            try {
                Copy-Item -LiteralPath $file.FullName -Destination ($file.FullName + ".bak") -Force -ErrorAction Stop
            } catch {
                if (-not (Write-JsonSafe ($file.FullName + ".bak") $data 10)) {
                    $warnings += $name
                    $failed += ("{0} (backup)" -f $name)
                }
            }
            $updated += $name
        } catch {
            $failed += ("{0} ({1})" -f $name, $_.Exception.Message)
        }
    }
    return @{ Total = $files.Count; Updated = $updated; Skipped = $skipped; Failed = $failed; Warnings = $warnings }
}

function Fill-Boxes {
    $ov = Get-OverrideKeys
    foreach ($k in $Global:AdminBoxes.Keys) {
        $box = $Global:AdminBoxes[$k]
        $lbl = $box.Tag
        if ($box -is [System.Windows.Forms.ComboBox]) {
            $value = [double]$Global:ConfigDefaults[$k]
            if ($Global:Config.ContainsKey($k)) { $value = [double]$Global:Config[$k] }
            Set-AdminComboValue $box $value
        } elseif ($Global:Config.ContainsKey($k)) {
            $box.Text = Format-AdminNumber ([double]$Global:Config[$k])
        }
        if ($ov.ContainsKey($k)) {
            $box.BackColor = $ColorWarn
            if ($null -ne $lbl) {
                $lbl.Text = "* " + $lbl.Text.TrimStart("* ")
                $lbl.ForeColor = $ColorWarn
            }
        } else {
            $box.BackColor = [System.Drawing.Color]::White
            if ($null -ne $lbl) {
                $lbl.Text = $lbl.Text.TrimStart("* ")
                $lbl.ForeColor = [System.Windows.Forms.SystemColors]::ControlText
            }
        }
    }
    $n = (Get-OverrideKeys).Count
    $lblStatus.Text = "Override aktif: $n  |  $AdminWorkCfgPath"
}

function Reload-Config {
    $Global:Config = @{}
    if (Test-Path $AdminConfigPath) { . $AdminConfigPath }
    Fill-Boxes
}

function Save-FromBoxes {
    $obj = @{}
    $existing = Read-JsonSafe $AdminWorkCfgPath $null
    if ($null -ne $existing) {
        if ($existing -is [System.Collections.IDictionary]) {
            foreach ($key in $existing.Keys) { $obj[[string]$key] = $existing[$key] }
        } else {
            foreach ($property in $existing.PSObject.Properties) { $obj[[string]$property.Name] = $property.Value }
        }
    }
    foreach ($key in @($Global:AdminBoxes.Keys)) { $null = $obj.Remove($key) }
    $overrideCount = 0
    foreach ($k in $Global:AdminBoxes.Keys) {
        $box = $Global:AdminBoxes[$k]
        $txt = ([string]$box.Text).Trim()
        if ($box -is [System.Windows.Forms.ComboBox]) {
            $val = [double]::NaN
            foreach ($item in $box.Items) {
                $itemValue = [double]$item.Value
                if ([string]$item.Text -eq $txt -or (Format-AdminNumber $itemValue) -eq $txt) {
                    $val = $itemValue
                    break
                }
            }
            if ([double]::IsNaN($val)) { $val = Convert-AdminNumber $txt }
            if ([double]::IsNaN($val)) {
                [System.Windows.Forms.MessageBox]::Show(("Nilai cooldown tidak valid untuk " + $k + ". Pilih preset atau masukkan angka detik."))
                return
            }
        } else {
            $val = Convert-AdminNumber $txt
            if ([double]::IsNaN($val)) {
                [System.Windows.Forms.MessageBox]::Show(("Nilai tidak valid untuk " + $k + ": '" + $txt + "'. Harus angka (titik atau koma = desimal)."))
                return
            }
        }
        if ($val -le 0) {
            [System.Windows.Forms.MessageBox]::Show(("Nilai untuk " + $k + " harus lebih dari 0 (ditemukan: " + $txt + ")."))
            return
        }
        $defVal = [double]$Global:ConfigDefaults[$k]
        if ([Math]::Abs($val - $defVal) -gt 0.000001) {
            $obj[$k] = $val
            $overrideCount++
        }
    }
    if (-not (Save-WorkConfig $obj)) { return }
    Reload-Config
    [System.Windows.Forms.MessageBox]::Show(("Tersimpan! Override AdminGUI: " + $overrideCount + " nilai. Pengaturan lain dipertahankan; Dashboard akan memuat ulang dalam 3 detik."))
}

$form = New-Object System.Windows.Forms.Form
$form.Text = "Admin ClickTycoonIdle - Tab Kerja & Saham"
$form.Size = New-Object System.Drawing.Size(880, 680)
$form.StartPosition = "CenterScreen"
$form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedSingle
$form.MaximizeBox = $false

$lblHead = New-Object System.Windows.Forms.Label
$lblHead.Text = "Ubah nilai lalu klik Simpan. Tanda * kuning = nilai di-override dari work_config.json (beda dari default)."
$lblHead.Font = New-Object System.Drawing.Font("Segoe UI", 9)
$lblHead.ForeColor = [System.Drawing.Color]::Gray
$lblHead.Location = New-Object System.Drawing.Point(12, 10)
$lblHead.AutoSize = $true
$form.Controls.Add($lblHead)

# Navigasi ala dialog preferensi: panel KIRI daftar kategori, panel KANAN isinya.
$lstNav = New-Object System.Windows.Forms.ListBox
$lstNav.Location = New-Object System.Drawing.Point(12, 34)
$lstNav.Size = New-Object System.Drawing.Size(150, 500)
$lstNav.Font = New-Object System.Drawing.Font("Segoe UI", 9.5)
$form.Controls.Add($lstNav)

$hostAdmin = New-Object System.Windows.Forms.Panel
$hostAdmin.Location = New-Object System.Drawing.Point(168, 34)
$hostAdmin.Size = New-Object System.Drawing.Size(684, 500)
$form.Controls.Add($hostAdmin)

$script:AdminPages = @()

foreach ($g in $GroupDefs) {
    $page = New-Object System.Windows.Forms.Panel
    $page.Dock = [System.Windows.Forms.DockStyle]::Fill
    $page.Visible = $false
    [void]$lstNav.Items.Add($g.Nama)
    $script:AdminPages += $page
    $hostAdmin.Controls.Add($page)

    if ($g.Nama -eq "Saham") {
        $pageSaham = $page

        $lblAt = New-Object System.Windows.Forms.Label
        $lblAt.Text = "Ticker:"
        $lblAt.Location = New-Object System.Drawing.Point(15, 21)
        $lblAt.AutoSize = $true
        $page.Controls.Add($lblAt)
        $txtNewTicker = New-Object System.Windows.Forms.TextBox
        $txtNewTicker.Location = New-Object System.Drawing.Point(70, 15)
        $txtNewTicker.Size = New-Object System.Drawing.Size(70, 24)
        $txtNewTicker.CharacterCasing = [System.Windows.Forms.CharacterCasing]::Upper
        $txtNewTicker.MaxLength = 8
        $page.Controls.Add($txtNewTicker)

        $lblAn = New-Object System.Windows.Forms.Label
        $lblAn.Text = "Nama:"
        $lblAn.Location = New-Object System.Drawing.Point(160, 21)
        $lblAn.AutoSize = $true
        $page.Controls.Add($lblAn)
        $txtNewName = New-Object System.Windows.Forms.TextBox
        $txtNewName.Location = New-Object System.Drawing.Point(210, 15)
        $txtNewName.Size = New-Object System.Drawing.Size(220, 24)
        $page.Controls.Add($txtNewName)

        # Nama otomatis mengikuti ticker saat mengetik (hemat waktu).
        # Kalau user mengedit Nama manual, mirror berhenti sampai field direset.
        $Global:NewNameTouched = $false
        $txtNewTicker.Add_TextChanged({
            try { if (-not $Global:NewNameTouched) { $txtNewName.Text = $txtNewTicker.Text } } catch { }
        })
        $txtNewName.Add_TextChanged({
            try { if ($txtNewName.Text -ne $txtNewTicker.Text) { $Global:NewNameTouched = $true } } catch { }
        })

        $lblAp = New-Object System.Windows.Forms.Label
        $lblAp.Text = "Harga awal (Rp):"
        $lblAp.Location = New-Object System.Drawing.Point(445, 21)
        $lblAp.AutoSize = $true
        $page.Controls.Add($lblAp)
        $txtNewPrice = New-Object System.Windows.Forms.TextBox
        $txtNewPrice.Location = New-Object System.Drawing.Point(555, 15)
        $txtNewPrice.Size = New-Object System.Drawing.Size(90, 24)
        $txtNewPrice.Text = "2000"
        $page.Controls.Add($txtNewPrice)

        $btnAddStock = New-Object System.Windows.Forms.Button
        $btnAddStock.Text = "Tambah Saham"
        $btnAddStock.Location = New-Object System.Drawing.Point(15, 48)
        $btnAddStock.Size = New-Object System.Drawing.Size(140, 30)
        $btnAddStock.BackColor = $ColorSuccess
        $btnAddStock.ForeColor = [System.Drawing.Color]::White
        $btnAddStock.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
        $page.Controls.Add($btnAddStock)

        $lblStockNote = New-Object System.Windows.Forms.Label
        $lblStockNote.Text = "Saham baru langsung aktif di MarketEngine (±1 detik) dan diumumkan di Dashboard Utama tiap profil."
        $lblStockNote.Font = New-Object System.Drawing.Font("Segoe UI", 8)
        $lblStockNote.ForeColor = [System.Drawing.Color]::Gray
        $lblStockNote.Location = New-Object System.Drawing.Point(170, 56)
        $lblStockNote.AutoSize = $true
        $page.Controls.Add($lblStockNote)

        $lblList = New-Object System.Windows.Forms.Label
        $lblList.Text = "Daftar saham (pilih utk edit nama):"
        $lblList.Font = New-Object System.Drawing.Font("Segoe UI", 9, [System.Drawing.FontStyle]::Bold)
        $lblList.ForeColor = $ColorAccent
        $lblList.Location = New-Object System.Drawing.Point(15, 95)
        $lblList.AutoSize = $true
        $page.Controls.Add($lblList)

        $lstStocks = New-Object System.Windows.Forms.ListBox
        $lstStocks.Location = New-Object System.Drawing.Point(15, 118)
        $lstStocks.Size = New-Object System.Drawing.Size(280, 240)
        $page.Controls.Add($lstStocks)

        $lblRen = New-Object System.Windows.Forms.Label
        $lblRen.Text = "Saham yang sudah ada HANYA bisa edit NAMA:"
        $lblRen.Font = New-Object System.Drawing.Font("Segoe UI", 9, [System.Drawing.FontStyle]::Bold)
        $lblRen.ForeColor = [System.Windows.Forms.SystemColors]::ControlText
        $lblRen.Location = New-Object System.Drawing.Point(315, 121)
        $lblRen.AutoSize = $true
        $page.Controls.Add($lblRen)

        $txtRename = New-Object System.Windows.Forms.TextBox
        $txtRename.Location = New-Object System.Drawing.Point(315, 145)
        $txtRename.Size = New-Object System.Drawing.Size(220, 24)
        $page.Controls.Add($txtRename)

        $btnRenameStock = New-Object System.Windows.Forms.Button
        $btnRenameStock.Text = "Simpan Nama"
        $btnRenameStock.Location = New-Object System.Drawing.Point(315, 178)
        $btnRenameStock.Size = New-Object System.Drawing.Size(140, 30)
        $btnRenameStock.BackColor = $ColorAccent
        $btnRenameStock.ForeColor = [System.Drawing.Color]::White
        $btnRenameStock.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
        $page.Controls.Add($btnRenameStock)

        $btnDelistStock = New-Object System.Windows.Forms.Button
        $btnDelistStock.Text = "Delist Terpilih"
        $btnDelistStock.Location = New-Object System.Drawing.Point(465, 178)
        $btnDelistStock.Size = New-Object System.Drawing.Size(140, 30)
        $btnDelistStock.BackColor = $ColorWarn
        $btnDelistStock.ForeColor = [System.Drawing.Color]::Black
        $btnDelistStock.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
        $page.Controls.Add($btnDelistStock)

        $lblDelRule = New-Object System.Windows.Forms.Label
        $lblDelRule.Text = "Saham dihapus otomatis jika 51% semua profil memintanya\r\n(tombol 'Minta Hapus' di web, wajib login profil).\r\nSaham IPO pemain imun vote - delisting lewat tombol Delisting\r\n(di sini / tab IPO Dashboard, kompensasi pemegang otomatis)."
        $lblDelRule.Font = New-Object System.Drawing.Font("Segoe UI", 8)
        $lblDelRule.ForeColor = [System.Drawing.Color]::Gray
        $lblDelRule.Location = New-Object System.Drawing.Point(315, 225)
        $lblDelRule.AutoSize = $true
        $page.Controls.Add($lblDelRule)

        $lblVotes = New-Object System.Windows.Forms.Label
        $lblVotes.Text = ""
        $lblVotes.Font = New-Object System.Drawing.Font("Segoe UI", 9)
        $lblVotes.ForeColor = $ColorWarn
        $lblVotes.Location = New-Object System.Drawing.Point(15, 375)
        $lblVotes.Size = New-Object System.Drawing.Size(660, 90)
        $page.Controls.Add($lblVotes)
    }
    elseif ($g.Nama -eq "Rumah") {
        $heads = @("Tipe", "Harga Jual", "Hebel", "Semen", "Pasir", "Jam Kerja", "Min Pekerja")
        $hx = @(15, 100, 195, 290, 385, 480, 575)
        for ($c = 0; $c -lt $heads.Count; $c++) {
            $hl = New-Object System.Windows.Forms.Label
            $hl.Text = $heads[$c]
            $hl.Font = New-Object System.Drawing.Font("Segoe UI", 9, [System.Drawing.FontStyle]::Bold)
            $hl.ForeColor = $ColorAccent
            $hl.Location = New-Object System.Drawing.Point($hx[$c], 15)
            $hl.AutoSize = $true
            $page.Controls.Add($hl)
        }
        $row = 0
        foreach ($n in @(21, 45, 90, 120)) {
            $y = 42 + $row * 34
            $yy = $y + 3
            $rl = New-Object System.Windows.Forms.Label
            $rl.Text = "Type $n"
            $rl.Font = New-Object System.Drawing.Font("Segoe UI", 9, [System.Drawing.FontStyle]::Bold)
            $rl.ForeColor = [System.Windows.Forms.SystemColors]::ControlText
            $rl.Location = New-Object System.Drawing.Point(15, $yy)
            $rl.AutoSize = $true
            $page.Controls.Add($rl)
            $col = 0
            foreach ($s in @('Cost', 'Hebel', 'Semen', 'Pasir', 'WorkHours', 'MinWorkers')) {
                $key = ("HouseType{0}_{1}" -f $n, $s)
                $bx = $hx[$col + 1]
                $box = New-Object System.Windows.Forms.TextBox
                $box.Location = New-Object System.Drawing.Point($bx, $y)
                $box.Size = New-Object System.Drawing.Size(88, 24)
                $page.Controls.Add($box)
                $Global:AdminBoxes[$key] = $box
                $col++
            }
            $row++
        }
    } else {
        $i = 0
        foreach ($b in $g.Baris) {
            $y = 15 + $i * 36
            $yy = $y + 3
            $lbl = New-Object System.Windows.Forms.Label
            $lbl.Text = ("{0}  [{1}]" -f $b.D, $b.K)
            $lbl.Font = New-Object System.Drawing.Font("Segoe UI", 9)
            $lbl.ForeColor = [System.Windows.Forms.SystemColors]::ControlText
            $lbl.Location = New-Object System.Drawing.Point(15, $yy)
            $lbl.AutoSize = $true
            $page.Controls.Add($lbl)
            if ($b.K -eq 'SmartTradingCooldownSec') {
                $box = New-Object System.Windows.Forms.ComboBox
                $box.DropDownStyle = [System.Windows.Forms.ComboBoxStyle]::DropDown
                $box.DisplayMember = 'Text'
                $box.ValueMember = 'Value'
                [void]$box.Items.Add([PSCustomObject]@{ Text = '15 menit'; Value = 900.0 })
                [void]$box.Items.Add([PSCustomObject]@{ Text = '30 menit'; Value = 1800.0 })
                [void]$box.Items.Add([PSCustomObject]@{ Text = '45 menit'; Value = 2700.0 })
                [void]$box.Items.Add([PSCustomObject]@{ Text = '1 jam'; Value = 3600.0 })
                $box.SelectedIndex = 3
            } else {
                $box = New-Object System.Windows.Forms.TextBox
            }
            $box.Location = New-Object System.Drawing.Point(540, $y)
            $box.Size = New-Object System.Drawing.Size(120, 24)
            $box.Tag = $lbl
            $page.Controls.Add($box)
            $Global:AdminBoxes[$b.K] = $box
            $i++
        }
    }
}

$pageProfil = New-Object System.Windows.Forms.Panel
$pageProfil.Dock = [System.Windows.Forms.DockStyle]::Fill
$pageProfil.Visible = $false
[void]$lstNav.Items.Add("Profil")
$script:AdminPages += $pageProfil
$hostAdmin.Controls.Add($pageProfil)

$lblProfilNote = New-Object System.Windows.Forms.Label
$lblProfilNote.Text = "Profil baru HANYA dibuat via TUI (Start-Game.ps1 -> [N] Profil baru). Web hanya untuk login/pairing.\r\nSatu profil hanya bisa dibuka di satu window (TUI/GUI) - dijaga profile lock.\r\nKlik 2x pada baris profil untuk dialog detail Profil & IPO."
$lblProfilNote.Font = New-Object System.Drawing.Font("Segoe UI", 8)
$lblProfilNote.ForeColor = [System.Drawing.Color]::Gray
$lblProfilNote.Location = New-Object System.Drawing.Point(15, 12)
$lblProfilNote.AutoSize = $true
$pageProfil.Controls.Add($lblProfilNote)

$lvwProfiles = New-Object System.Windows.Forms.ListView
$lvwProfiles.View = [System.Windows.Forms.View]::Details
$lvwProfiles.FullRowSelect = $true
$lvwProfiles.HideSelection = $true
$lvwProfiles.Location = New-Object System.Drawing.Point(15, 48)
$lvwProfiles.Size = New-Object System.Drawing.Size(700, 330)
[void]$lvwProfiles.Columns.Add("No", 40)
[void]$lvwProfiles.Columns.Add("Nama", 150)
[void]$lvwProfiles.Columns.Add("Level", 60)
[void]$lvwProfiles.Columns.Add("Cash (Rp)", 130)
[void]$lvwProfiles.Columns.Add("Terakhir Simpan", 150)
[void]$lvwProfiles.Columns.Add("Status", 160)
$pageProfil.Controls.Add($lvwProfiles)

$btnProfilRefresh = New-Object System.Windows.Forms.Button
$btnProfilRefresh.Text = "Muat Ulang Profil"
$btnProfilRefresh.Location = New-Object System.Drawing.Point(15, 392)
$btnProfilRefresh.Size = New-Object System.Drawing.Size(150, 30)
$btnProfilRefresh.BackColor = $ColorAccent
$btnProfilRefresh.ForeColor = [System.Drawing.Color]::White
$btnProfilRefresh.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$pageProfil.Controls.Add($btnProfilRefresh)

$btnProfilDelete = New-Object System.Windows.Forms.Button
$btnProfilDelete.Text = "Hapus Profil"
$btnProfilDelete.Location = New-Object System.Drawing.Point(175, 392)
$btnProfilDelete.Size = New-Object System.Drawing.Size(150, 30)
$btnProfilDelete.BackColor = [System.Drawing.Color]::FromArgb(180, 60, 60)
$btnProfilDelete.ForeColor = [System.Drawing.Color]::White
$btnProfilDelete.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$pageProfil.Controls.Add($btnProfilDelete)

$lblProfilInfo = New-Object System.Windows.Forms.Label
$lblProfilInfo.Text = ""
$lblProfilInfo.Font = New-Object System.Drawing.Font("Segoe UI", 9)
$lblProfilInfo.ForeColor = $ColorWarn
$lblProfilInfo.Location = New-Object System.Drawing.Point(15, 428)
$lblProfilInfo.AutoSize = $true
$pageProfil.Controls.Add($lblProfilInfo)

function Update-ProfilTabUI {
    $lvwProfiles.Items.Clear()
    $profCount = 0
    if (Test-Path $AdminProfilesDir) {
        foreach ($f in (Get-ChildItem $AdminProfilesDir -Filter "*.json" -File -ErrorAction SilentlyContinue)) {
            $profCount++
            $money = 0.0
            $lvl = 1
            $lastStr = "-"
            try {
                $d = Read-JsonSafe $f.FullName $null
                if ($null -ne $d) {
                    if ($d.Player -and $null -ne $d.Player.Money) { $money = [double]$d.Player.Money }
                    if ($d.Sectors -and $d.Sectors.Clicker -and $d.Sectors.Clicker.Level) { $lvl = [int]$d.Sectors.Clicker.Level }
                    if ($d.Meta -and $d.Meta.LastSaveUtc) {
                        try {
                            $t = [DateTime]::Parse([string]$d.Meta.LastSaveUtc, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
                            $lastStr = $t.ToLocalTime().ToString("yyyy-MM-dd HH:mm")
                        } catch { }
                    }
                }
            } catch { }
            $lock = Test-AdminProfileLock $f.BaseName
            $status = "Bebas"
            if ($lock) { $status = ("TERKUNCI (PID {0})" -f $lock.Pid) }
            $item = New-Object System.Windows.Forms.ListViewItem([string]$profCount)
            [void]$item.SubItems.Add($f.BaseName)
            [void]$item.SubItems.Add([string]$lvl)
            [void]$item.SubItems.Add(("{0:N2}" -f $money))
            [void]$item.SubItems.Add($lastStr)
            [void]$item.SubItems.Add($status)
            if ($lock) { $item.ForeColor = $ColorWarn }
            [void]$lvwProfiles.Items.Add($item)
        }
    }
    $threshold = 0
    if ($profCount -ge 1) { $threshold = [Math]::Ceiling(0.51 * $profCount) }
    $lblProfilInfo.Text = "Profil terdaftar: $profCount  |  Syarat hapus saham: $threshold suara (51%)"
}

$btnProfilRefresh.Add_Click({ Update-ProfilTabUI })

function Read-AdminCompanies {
    $p = Join-Path $AdminRoot "Data\companies.json"
    if (-not (Test-Path $p)) { return @() }
    $parsed = Read-JsonSafe $p $null
    if ($null -eq $parsed) { return @() }
    return @($parsed)
}

function Convert-AdminTimeIsoToLocal([string]$iso) {
    if ([string]::IsNullOrWhiteSpace($iso)) { return "-" }
    try {
        $t = [DateTimeOffset]::Parse($iso, [System.Globalization.CultureInfo]::InvariantCulture).LocalDateTime
        return $t.ToString("dd-MM HH:mm")
    } catch { return "-" }
}

function Get-AdminHistoryQuad([string]$tk) {
    $res = @{ Peak = $null; PeakAt = $null; Trough = $null; TroughAt = $null; FirstAt = $null }
    if ([string]::IsNullOrWhiteSpace($tk)) { return $res }
    if (-not (Test-Path $Global:GameDbPath)) { return $res }
    try {
        $db = Get-GameDb
        if ($null -eq $db) { return $res }
        $params = @{ t = [string]$tk }
        $peak = @(Invoke-DbQuery -Connection $db -Sql "SELECT H, TimeIso FROM stock_history WHERE Ticker = @t ORDER BY H DESC LIMIT 1;" -Params $params)
        if ($peak.Count -gt 0) { $res.Peak = [double]$peak[0].H; $res.PeakAt = [string]$peak[0].TimeIso }
        $trough = @(Invoke-DbQuery -Connection $db -Sql "SELECT L, TimeIso FROM stock_history WHERE Ticker = @t ORDER BY L ASC LIMIT 1;" -Params $params)
        if ($trough.Count -gt 0) { $res.Trough = [double]$trough[0].L; $res.TroughAt = [string]$trough[0].TimeIso }
        $first = @(Invoke-DbQuery -Connection $db -Sql "SELECT TimeIso FROM stock_history WHERE Ticker = @t ORDER BY TimeIso ASC LIMIT 1;" -Params $params)
        if ($first.Count -gt 0) { $res.FirstAt = [string]$first[0].TimeIso }
    } catch { }
    return $res
}

function Get-AdminProfileIpoDetail([string]$tk, $profileData, $companies, $stocks) {
    $lines = @()
    $price = 0.0
    $name = $tk
    $divPaid = 0.0
    foreach ($s in $stocks) {
        if ([string]$s.Ticker -eq $tk) { $price = [double]$s.Price; $name = [string]$s.Name; $divPaid = [double]$s.DivPaid; break }
    }
    $company = $null
    foreach ($c in $companies) {
        if ([string]$c.Ticker -eq $tk) { $company = $c; break }
    }
    $quad = Get-AdminHistoryQuad $tk
    $peak = 0.0
    $peakAt = "-"
    $trough = [double]::MaxValue
    $troughAt = "-"
    if ($null -ne $quad.Peak) { $peak = [double]$quad.Peak; $peakAt = Convert-AdminTimeIsoToLocal ([string]$quad.PeakAt) }
    if ($null -ne $quad.Trough) { $trough = [double]$quad.Trough; $troughAt = Convert-AdminTimeIsoToLocal ([string]$quad.TroughAt) }
    if ($price -gt $peak) { $peak = $price; $peakAt = [DateTime]::Now.ToString("dd-MM HH:mm") }
    if ($price -gt 0 -and $price -lt $trough) { $trough = $price; $troughAt = [DateTime]::Now.ToString("dd-MM HH:mm") }
    if ($trough -eq [double]::MaxValue) { $trough = 0.0 }
    $lines += ("Saham            : {0} ({1})" -f $tk, $name)
    $lines += ("Harga sekarang   : Rp {0:N2}" -f $price)
    $lines += ("Puncak tertinggi : Rp {0:N2}  ({1})" -f $peak, $peakAt)
    $lines += ("Lembah terendah  : Rp {0:N2}  ({1})" -f $trough, $troughAt)
    $age = "-"
    $listed = ""
    if ($null -ne $company) {
        $lp = $company.PSObject.Properties['ListedAt']
        if ($null -ne $lp -and [string]$lp.Value -ne "") { $listed = [string]$lp.Value }
    }
    $lt = $null
    if ($listed -ne "") {
        try { $lt = [DateTimeOffset]::Parse($listed, [System.Globalization.CultureInfo]::InvariantCulture).LocalDateTime } catch { $lt = $null }
    }
    if ($null -eq $lt -and -not [string]::IsNullOrWhiteSpace([string]$quad.FirstAt)) {
        try { $lt = [DateTimeOffset]::Parse([string]$quad.FirstAt, [System.Globalization.CultureInfo]::InvariantCulture).LocalDateTime } catch { $lt = $null }
    }
    if ($null -ne $lt) { $age = ("{0} hari {1} jam" -f [int]([DateTime]::Now - $lt).TotalDays, [int]([DateTime]::Now - $lt).Hours) }
    $lines += ("Usia saham       : {0}" -f $age)
    $buyers = @{}
    $tradesPath = Join-Path $AdminRoot "Data\trades.json"
    if (Test-Path $tradesPath) {
        try {
            $trades = @(Read-JsonSafe $tradesPath @())
            $belt = 0
            for ($i = $trades.Count - 1; $i -ge 0; $i--) {
                $t = $trades[$i]
                if ([string]$t.Ticker -ne $tk -or [string]$t.Side -ne "BELI") { continue }
                $tr = [string]$t.Trader
                if ($tr -ne "") { $buyers[$tr] = $true }
                $belt++
                if ($belt -ge 500) { break }
            }
        } catch { }
    }
    $lines += ("Jumlah pembeli   : {0} profil" -f $buyers.Count)
    $pl = 0.0
    if ($null -ne $profileData) {
        $pf = $profileData.PSObject.Properties['Portfolio']
        if ($null -ne $pf -and $null -ne $pf.Value) {
            $tp = $pf.Value.PSObject.Properties[$tk]
            if ($null -ne $tp) {
                $sh = 0.0
                $avg = 0.0
                try { $sh = [double]$tp.Value.Shares } catch { }
                try { $avg = [double]$tp.Value.AvgPrice } catch { }
                if ($sh -gt 0) { $pl = ($sh * $price) - ($sh * $avg) }
            }
        }
    }
    $lines += ("Keuntungan profil: Rp {0:N2}" -f $pl)
    if ($null -ne $company) {
        $div = 0.0
        $lembar = 0.0
        $owner = ""
        $div = $divPaid
        try { $lembar = [double]$company.Lembar } catch { }
        try { $owner = [string]$company.Owner } catch { }
        $lines += ("Perusahaan       : milik {0} | dividen dibayarkan Rp {1:N2} | {2:N0} lembar" -f $owner, $div, $lembar)
    }
    return ($lines -join [Environment]::NewLine)
}

function Show-AdminProfileDetail([string]$name) {
    $path = Join-Path $AdminProfilesDir ($name + ".json")
    $profileData = $null
    if (Test-Path $path) { $profileData = Read-JsonSafe $path $null }
    $dlg = New-Object System.Windows.Forms.Form
    $dlg.Text = ("Detail Profil - {0}" -f $name)
    $dlg.Width = 920
    $dlg.Height = 700
    $dlg.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterScreen
    $dlg.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $dlg.MaximizeBox = $false
    $dlg.MinimizeBox = $false
    $dlg.BackColor = $ColorBg

    $txtProfil = New-Object System.Windows.Forms.TextBox
    $txtProfil.Multiline = $true
    $txtProfil.ReadOnly = $true
    $txtProfil.ScrollBars = [System.Windows.Forms.ScrollBars]::Vertical
    $txtProfil.Location = New-Object System.Drawing.Point(12, 12)
    $txtProfil.Size = New-Object System.Drawing.Size(880, 120)
    $txtProfil.BackColor = $ColorPanel
    $txtProfil.ForeColor = $ColorText
    $dlg.Controls.Add($txtProfil)

    $lines = @()
    $lines += ("Profil           : {0}" -f $name)
    $money = 0.0
    $lvl = 1
    $play = 0.0
    $lastStr = "-"
    $smart = ""
    if ($null -ne $profileData) {
        try { if ($null -ne $profileData.Player.Money) { $money = [double]$profileData.Player.Money } } catch { }
        try { if ($null -ne $profileData.Sectors.Clicker.Level) { $lvl = [int]$profileData.Sectors.Clicker.Level } } catch { }
        try { if ($null -ne $profileData.Player.PlaytimeSec) { $play = [double]$profileData.Player.PlaytimeSec } } catch { }
        if ($null -ne $profileData.Meta.LastSaveUtc) {
            try {
                $t = [DateTime]::Parse([string]$profileData.Meta.LastSaveUtc, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
                $lastStr = $t.ToLocalTime().ToString("yyyy-MM-dd HH:mm")
            } catch { }
        }
        $fl = $profileData.PSObject.Properties['Flags']
        if ($null -ne $fl -and $null -ne $fl.Value) {
            $su = $fl.Value.PSObject.Properties['SmartUses']
            $cu = $fl.Value.PSObject.Properties['SmartCooldownUntil']
            $uses = 0
            if ($null -ne $su) { $uses = [int]$su.Value }
            if ($null -ne $cu -and [string]$cu.Value -ne "") {
                try {
                    $until = [DateTimeOffset]::Parse([string]$cu.Value, [System.Globalization.CultureInfo]::InvariantCulture).LocalDateTime
                    if ($until -gt [DateTime]::Now) { $smart = ("Smart Trading: uses {0} | cooldown sampai {1}" -f $uses, $until.ToString("HH:mm:ss")) }
                    else { $smart = ("Smart Trading: uses {0} | cooldown SELESAI" -f $uses) }
                } catch { $smart = ("Smart Trading: uses {0}" -f $uses) }
            } else { $smart = ("Smart Trading: uses {0} | tanpa cooldown" -f $uses) }
        }
    }
    $lock = Test-AdminProfileLock $name
    $status = "Bebas"
    if ($lock) { $status = ("TERKUNCI (PID {0})" -f $lock.Pid) }
    $lines += ("Level / Cash     : Lv {0} | Rp {1:N2}" -f $lvl, $money)
    $lines += ("Playtime         : {0:N1} jam" -f ($play / 3600.0))
    $lines += ("Terakhir simpan  : {0}" -f $lastStr)
    $lines += ("Status           : {0}" -f $status)
    if ($smart -ne "") { $lines += $smart }
    $txtProfil.Text = ($lines -join [Environment]::NewLine)

    $lblIpo = New-Object System.Windows.Forms.Label
    $lblIpo.Text = "Saham IPO milik profil (klik baris untuk detail):"
    $lblIpo.AutoSize = $true
    $lblIpo.ForeColor = $ColorText
    $lblIpo.Location = New-Object System.Drawing.Point(12, 142)
    $dlg.Controls.Add($lblIpo)

    $lvwIpo = New-Object System.Windows.Forms.ListView
    $lvwIpo.View = [System.Windows.Forms.View]::Details
    $lvwIpo.FullRowSelect = $true
    $lvwIpo.HideSelection = $false
    $lvwIpo.Location = New-Object System.Drawing.Point(12, 165)
    $lvwIpo.Size = New-Object System.Drawing.Size(880, 140)
    [void]$lvwIpo.Columns.Add("Ticker", 90)
    [void]$lvwIpo.Columns.Add("Nama", 170)
    [void]$lvwIpo.Columns.Add("Harga (Rp)", 140)
    [void]$lvwIpo.Columns.Add("Lembar", 110)
    [void]$lvwIpo.Columns.Add("Dividen (Rp)", 140)
    $dlg.Controls.Add($lvwIpo)

    $txtIpo = New-Object System.Windows.Forms.TextBox
    $txtIpo.Multiline = $true
    $txtIpo.ReadOnly = $true
    $txtIpo.ScrollBars = [System.Windows.Forms.ScrollBars]::Vertical
    $txtIpo.Location = New-Object System.Drawing.Point(12, 315)
    $txtIpo.Size = New-Object System.Drawing.Size(880, 310)
    $txtIpo.BackColor = $ColorPanel
    $txtIpo.ForeColor = $ColorText
    $dlg.Controls.Add($txtIpo)

    $companies = @(Read-AdminCompanies)
    $stocks = @(Get-AdminStocks)
    $owned = @()
    foreach ($c in $companies) {
        if ([string]$c.Owner -eq $name) { $owned += $c }
    }
    foreach ($c in $owned) {
        $tk = [string]$c.Ticker
        $price = 0.0
        $div = 0.0
        foreach ($s in $stocks) { if ([string]$s.Ticker -eq $tk) { $price = [double]$s.Price; $div = [double]$s.DivPaid; break } }
        $lembar = 0.0
        try { $lembar = [double]$c.Lembar } catch { }
        $item = New-Object System.Windows.Forms.ListViewItem($tk)
        [void]$item.SubItems.Add([string]$c.Name)
        [void]$item.SubItems.Add(("{0:N2}" -f $price))
        [void]$item.SubItems.Add(("{0:N0}" -f $lembar))
        [void]$item.SubItems.Add(("{0:N2}" -f $div))
        [void]$lvwIpo.Items.Add($item)
    }
    if ($owned.Count -eq 0) { $txtIpo.Text = "(profil ini belum punya saham IPO)" }

    $updateIpo = {
        $sel = $lvwIpo.SelectedItems
        if (-not $sel -or @($sel).Count -eq 0) { return }
        $tk = [string]$sel[0].Text
        try { $txtIpo.Text = Get-AdminProfileIpoDetail $tk $profileData $companies $stocks } catch { $txtIpo.Text = ("Error: " + $_.Exception.Message) }
    }
    $lvwIpo.Add_SelectedIndexChanged($updateIpo)
    if ($lvwIpo.Items.Count -gt 0) { $lvwIpo.Items[0].Selected = $true; $lvwIpo.Items[0].Focused = $true; & $updateIpo }
    [void]$dlg.ShowDialog()
    $dlg.Dispose()
}

$lvwProfiles.Add_MouseDoubleClick({
    $sel = $lvwProfiles.SelectedItems
    if (-not $sel -or @($sel).Count -eq 0) { return }
    $name = [string]$sel[0].SubItems[1].Text
    Show-AdminProfileDetail $name
})

$btnProfilDelete.Add_Click({
    $sel = $lvwProfiles.SelectedItems
    if (-not $sel -or @($sel).Count -eq 0) { [void][System.Windows.Forms.MessageBox]::Show("Pilih profil dulu di daftar."); return }
    $name = [string]$sel[0].SubItems[1].Text   # kolom Nama (indeks 0 = No)
    $lock = Test-AdminProfileLock $name
    if ($lock) {
        [void][System.Windows.Forms.MessageBox]::Show(("Profil '{0}' sedang berjalan (PID {1}). Tutup dulu window TUI/GUI-nya sebelum menghapus." -f $name, $lock.Pid))
        return
    }
    $ans = [System.Windows.Forms.MessageBox]::Show(("Hapus profil '{0}' secara permanen? File save + .bak akan dihapus. Jumlah profil memengaruhi syarat hapus saham (51%)." -f $name), "Konfirmasi Hapus", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Warning)
    if ($ans -ne [System.Windows.Forms.DialogResult]::Yes) { return }
    $lock2 = Test-AdminProfileLock $name
    if ($lock2) {
        [void][System.Windows.Forms.MessageBox]::Show(("Profil '{0}' baru saja terkunci (PID {1}). Penghapusan dibatalkan." -f $name, $lock2.Pid))
        Update-ProfilTabUI
        return
    }
    $removed = $false
    foreach ($ext in @(".json", ".json.bak", ".json.tmp")) {
        $p = Join-Path $AdminProfilesDir ($name + $ext)
        if (Test-Path $p) {
            try { Remove-Item $p -Force -ErrorAction Stop; $removed = $true } catch { }
        }
    }
    if ($removed) {
        Add-AdminAnnounce ("Profil '{0}' dihapus via AdminGUI" -f $name)
        Update-ProfilTabUI
        Update-StockVotesUI
        [void][System.Windows.Forms.MessageBox]::Show(("Profil '{0}' dihapus." -f $name))
    } else {
        [void][System.Windows.Forms.MessageBox]::Show("Gagal menghapus file profil (bisa karena file terkunci proses lain).")
    }
})

$panelBottom = New-Object System.Windows.Forms.Panel
$panelBottom.Location = New-Object System.Drawing.Point(12, 544)
$panelBottom.Size = New-Object System.Drawing.Size(840, 50)
$form.Controls.Add($panelBottom)
$panelBottom.BringToFront()

function Create-AdminButton($text, $x, $w, $bg) {
    $btn = New-Object System.Windows.Forms.Button
    $btn.Text = $text
    $btn.Location = New-Object System.Drawing.Point($x, 8)
    $btn.Size = New-Object System.Drawing.Size($w, 34)
    $btn.BackColor = $bg
    $btn.ForeColor = [System.Drawing.Color]::White
    $btn.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btn.FlatAppearance.BorderSize = 0
    $btn.Font = New-Object System.Drawing.Font("Segoe UI", 9, [System.Drawing.FontStyle]::Bold)
    return $btn
}

function Update-StockVotesUI {
    $profCount = 0
    try { $profCount = @(Get-ChildItem $AdminProfilesDir -Filter "*.json" -ErrorAction SilentlyContinue).Count } catch { }
    $threshold = 0
    if ($profCount -ge 1) { $threshold = [Math]::Ceiling(0.51 * $profCount) }
    $voteCounts = @{}
    try {
        $objV = Read-JsonSafe $AdminVotesPath $null
        if ($null -ne $objV) {
            foreach ($p in $objV.PSObject.Properties) { $voteCounts[[string]$p.Name] = @($p.Value).Count }
        }
    } catch { }
    $lines = @("Profil terdaftar: $profCount  |  Syarat hapus: $threshold suara (51%)")
    $hasVote = $false
    foreach ($k in $voteCounts.Keys) {
        if ($voteCounts[$k] -gt 0) { $hasVote = $true; $lines += ("- {0}: {1}/{2} suara" -f $k, $voteCounts[$k], $threshold) }
    }
    if (-not $hasVote) { $lines += "Belum ada permintaan hapus." }
    $lblVotes.Text = ($lines -join [Environment]::NewLine)
}

function Update-StockTabUI {
    $lstStocks.Items.Clear()
    foreach ($s in (Get-AdminStocks)) { [void]$lstStocks.Items.Add(($s.Ticker + "  -  " + $s.Name)) }
    Update-StockVotesUI
}

$btnAddStock.Add_Click({
    $ticker = $txtNewTicker.Text.Trim().ToUpper()
    $name = $txtNewName.Text.Trim()
    $price = Convert-AdminNumber $txtNewPrice.Text.Trim()
    if ($ticker -notmatch '^[A-Z0-9]{1,8}$') { [void][System.Windows.Forms.MessageBox]::Show("Ticker hanya huruf/angka, maks 8 karakter."); return }
    if (-not $name) { [void][System.Windows.Forms.MessageBox]::Show("Nama tidak boleh kosong."); return }
    if ($name.Length -gt 40) { $name = $name.Substring(0, 40) }
    if ([double]::IsNaN($price) -or $price -le 0) { [void][System.Windows.Forms.MessageBox]::Show("Harga awal harus angka > 0 (terima titik/koma desimal)."); return }
    $stocks = Read-AdminStocksRaw
    foreach ($s in $stocks) { if ($s.Ticker.ToUpper() -eq $ticker) { [void][System.Windows.Forms.MessageBox]::Show("Saham $ticker sudah ada."); return } }
    $hist = @()
    $p = $price
    $nowS = [DateTime]::Now
    for ($i = 60; $i -ge 1; $i--) {
        $t = $nowS.AddSeconds(-$i * 5)
        $p = $p * (1.0 + ((Get-Random -Minimum -200 -Maximum 201) / 1000000.0))
        if ($p -lt 1.0) { $p = 1.0 }
        $hist += @{ Time = $t.ToString("o"); Price = [Math]::Round($p, 2) }
    }
    # Tulis PERMINTAAN ke antrian - MarketEngine yang memproses (pemilik tunggal stocks.json)
    $req = @{ Action = "AddStock"; Ticker = $ticker; Name = $name; Price = [Math]::Round($p, 2); History = $hist; RequestedAt = [DateTime]::UtcNow.ToString("o") }
    if (-not (Save-AdminStockRequest $req)) {
        [void][System.Windows.Forms.MessageBox]::Show("Gagal menulis stock_requests.json (file mungkin terkunci; coba lagi).")
        return
    }
    Wait-AdminStockApplied -Check { param($s) $s.Ticker -eq $ticker }.GetNewClosure() -Callback {
        param($applied)
        if ($applied) {
            $txtNewTicker.Text = ""; $txtNewName.Text = ""; $Global:NewNameTouched = $false; $txtNewPrice.Text = "2000"
            Update-StockTabUI
            [void][System.Windows.Forms.MessageBox]::Show("Saham $ticker ditambahkan & aktif. Pengumuman tampil di Dashboard Utama tiap profil.")
        } else {
            Update-StockTabUI
            [void][System.Windows.Forms.MessageBox]::Show("Permintaan tercatat, menunggu MarketEngine memproses (pastikan MarketEngine berjalan). Buka lagi tab ini untuk cek.")
        }
    }.GetNewClosure()
})

$btnRenameStock.Add_Click({
    $sel = $lstStocks.SelectedItem
    if (-not $sel) { [void][System.Windows.Forms.MessageBox]::Show("Pilih saham dulu di daftar."); return }
    $ticker = ([string]$sel).Split(" ")[0]
    $newName = $txtRename.Text.Trim()
    if (-not $newName) { [void][System.Windows.Forms.MessageBox]::Show("Nama baru tidak boleh kosong."); return }
    if ($newName.Length -gt 40) { $newName = $newName.Substring(0, 40) }
    $oldName = ""
    $found = $false
    foreach ($s in (Read-AdminStocksRaw)) { if ($s.Ticker -eq $ticker) { $oldName = [string]$s.Name; $found = $true } }
    if (-not $found) { [void][System.Windows.Forms.MessageBox]::Show("Saham $ticker tidak ditemukan."); return }
    if ($newName -eq $oldName) { [void][System.Windows.Forms.MessageBox]::Show("Nama tidak berubah."); return }
    # Tulis PERMINTAAN rename ke antrian - MarketEngine yang memproses
    $req = @{ Action = "RenameStock"; Ticker = $ticker; NewName = $newName; RequestedAt = [DateTime]::UtcNow.ToString("o") }
    if (-not (Save-AdminStockRequest $req)) {
        [void][System.Windows.Forms.MessageBox]::Show("Gagal menulis stock_requests.json (file mungkin terkunci; coba lagi).")
        return
    }
    Wait-AdminStockApplied -Check { param($s) ($s.Ticker -eq $ticker -and $s.Name -eq $newName) }.GetNewClosure() -Callback {
        param($applied)
        if ($applied) {
            Update-StockTabUI
            [void][System.Windows.Forms.MessageBox]::Show("Nama saham $ticker diperbarui. Pengumuman tampil di Dashboard Utama tiap profil.")
        } else {
            Update-StockTabUI
            [void][System.Windows.Forms.MessageBox]::Show("Permintaan tercatat, menunggu MarketEngine memproses (pastikan MarketEngine berjalan). Buka lagi tab ini untuk cek.")
        }
    }.GetNewClosure()
})

function Wait-AdminStockGone {
    param([string]$Ticker, [scriptblock]$Callback, [int]$MaxTries = 20)
    Start-AdminWaitTimer -Ticker $Ticker -Callback $Callback -MaxTries $MaxTries -Gone
}

$btnDelistStock.Add_Click({
    $sel = $lstStocks.SelectedItem
    if (-not $sel) { [void][System.Windows.Forms.MessageBox]::Show("Pilih saham dulu di daftar."); return }
    $ticker = ([string]$sel).Split(" ")[0]
    $ans = [System.Windows.Forms.MessageBox]::Show(("Delisting saham " + $ticker + "?" + [Environment]::NewLine + "Semua pemegang lembar dikompensasi otomatis di harga terakhir via MarketEngine."), ("Konfirmasi Delisting " + $ticker), [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Warning)
    if ($ans -ne [System.Windows.Forms.DialogResult]::Yes) { return }
    $req = @{ Action = "DelistStock"; Ticker = $ticker; Profile = ""; RequestedAt = [DateTime]::UtcNow.ToString("o") }
    if (-not (Save-AdminStockRequest $req)) {
        [void][System.Windows.Forms.MessageBox]::Show("Gagal menulis stock_requests.json (file mungkin terkunci; coba lagi).")
        return
    }
    Wait-AdminStockGone -Ticker $ticker -Callback {
        param($applied)
        Update-StockTabUI
        if ($applied) {
            [void][System.Windows.Forms.MessageBox]::Show(("Saham " + $ticker + " sudah di-delisting. Kompensasi pemegang lembar masuk ke profil masing-masing (kategori Delisting)."))
        } else {
            [void][System.Windows.Forms.MessageBox]::Show(("Permintaan tercatat, menunggu MarketEngine memproses (pastikan MarketEngine berjalan). Saham non-pemain ditolak - gunakan vote hapus."))
        }
    }.GetNewClosure()
})

$lstStocks.Add_SelectedIndexChanged({
    $sel = $lstStocks.SelectedItem
    if ($sel) {
        $tk = ([string]$sel).Split(" ")[0]
        foreach ($s in (Get-AdminStocks)) { if ($s.Ticker -eq $tk) { $txtRename.Text = $s.Name } }
    }
})

$stockTimer = New-Object System.Windows.Forms.Timer
$stockTimer.Interval = 1000
$stockTimer.Add_Tick({
    Process-AdminStockRequestQueue
    try { if ($null -ne $pageSaham -and $pageSaham.Visible) { Update-StockVotesUI } } catch { }
})
$stockTimer.Start()

$lstNav.Add_SelectedIndexChanged({
    try {
        $idx = $lstNav.SelectedIndex
        if ($idx -lt 0 -or $idx -ge @($script:AdminPages).Count) { return }
        for ($i = 0; $i -lt @($script:AdminPages).Count; $i++) { $script:AdminPages[$i].Visible = ($i -eq $idx) }
        $selNama = [string]$lstNav.Items[$idx]
        if ($null -ne $pageProfil -and $selNama -eq "Profil") { Update-ProfilTabUI }
        if ($null -ne $pageSaham -and $selNama -eq "Saham") { Update-StockVotesUI }
    } catch { }
})

# Pilihan awal: kategori pertama (memunculkan panel kanan pertama)
try { $lstNav.SelectedIndex = 0 } catch { }

$btnReload = Create-AdminButton "Muat Ulang" 0 120 $ColorAccent
$btnReload.Add_Click({ Reload-Config; Update-StockTabUI; Update-ProfilTabUI })
$panelBottom.Controls.Add($btnReload)

$btnSave = Create-AdminButton "Simpan" 130 120 $ColorSuccess
$btnSave.Add_Click({ Save-FromBoxes })
$panelBottom.Controls.Add($btnSave)

$btnReset = Create-AdminButton "Hapus Semua Override" 260 190 ([System.Drawing.Color]::FromArgb(180, 60, 60))
$btnReset.Add_Click({
    if (Save-WorkConfig @{}) {
        Reload-Config
        [System.Windows.Forms.MessageBox]::Show("Semua override dihapus - kembali ke default Config.ps1.")
    }
})
$panelBottom.Controls.Add($btnReset)

$btnSmartReset = Create-AdminButton "Reset Smart Trading" 460 190 ([System.Drawing.Color]::FromArgb(180, 60, 60))
$btnSmartReset.Add_Click({
    $files = @()
    if (Test-Path $AdminProfilesDir) { $files = @(Get-ChildItem $AdminProfilesDir -Filter "*.json" -File -ErrorAction SilentlyContinue) }
    if ($files.Count -eq 0) {
        [System.Windows.Forms.MessageBox]::Show("Belum ada file profil di Data\profiles.")
        return
    }
    $answer = [System.Windows.Forms.MessageBox]::Show(("Reset usage Smart Trading untuk SEMUA profil?" + [Environment]::NewLine + [Environment]::NewLine + "Dihapus: sisa penggunaan, cooldown (termasuk cooldown lama), dan flag Smart Trading aktif." + [Environment]::NewLine + "Dipertahankan: cash, saham, preferensi jumlah lembar, flag lain, dan ledger/history." + [Environment]::NewLine + [Environment]::NewLine + "Profil yang sedang terbuka akan dilewati; tutup profil tersebut lalu jalankan Reset lagi."), "Konfirmasi Reset Smart Trading", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Warning)
    if ($answer -ne [System.Windows.Forms.DialogResult]::Yes) { return }
    $result = Reset-AllProfilesSmartTrading
    Update-ProfilTabUI
    $updatedCount = @($result.Updated).Count
    $skippedCount = @($result.Skipped).Count
    $failedCount = @($result.Failed).Count
    $warningCount = @($result.Warnings).Count
    $lines = @(("Total profil: {0}" -f $result.Total), ("Diperbarui: {0} profil" -f $updatedCount), ("Dilewati karena sedang terbuka: {0}" -f $skippedCount), ("Gagal: {0}" -f $failedCount))
    if ($skippedCount -gt 0) { $lines += ("Dilewati: " + ($result.Skipped -join ", ")) }
    if ($failedCount -gt 0) { $lines += ("Gagal: " + ($result.Failed -join ", ")) }
    if ($warningCount -gt 0) { $lines += ("Backup perlu diperiksa: " + ($result.Warnings -join ", ")) }
    $lines += "Cash, saham, preferensi jumlah lembar, flag lain, dan ledger/history tidak diubah."
    if ($skippedCount -gt 0) { $lines += "Tutup profil yang dilewati lalu jalankan Reset lagi." }
    [System.Windows.Forms.MessageBox]::Show(($lines -join [Environment]::NewLine), "Hasil Reset Smart Trading", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information)
})
$panelBottom.Controls.Add($btnSmartReset)

$lblStatus = New-Object System.Windows.Forms.Label
$lblStatus.Text = ""
$lblStatus.Font = New-Object System.Drawing.Font("Segoe UI", 8)
$lblStatus.ForeColor = [System.Drawing.Color]::Gray
$lblStatus.Location = New-Object System.Drawing.Point(660, 18)
$lblStatus.Size = New-Object System.Drawing.Size(170, 34)
$lblStatus.AutoSize = $false
$panelBottom.Controls.Add($lblStatus)

$form.Add_FormClosing({
    $stockTimer.Stop()
    foreach ($timer in $Global:AdminWaitTimers) {
        try { $timer.Stop(); $timer.Dispose() } catch { }
    }
    $Global:AdminWaitTimers.Clear()
    while ($Global:AdminPendingStockRequests.Count -gt 0) {
        $before = $Global:AdminPendingStockRequests.Count
        Process-AdminStockRequestQueue -Blocking
        if ($Global:AdminPendingStockRequests.Count -eq $before) { break }
    }
})

Fill-Boxes
Update-StockTabUI
[void]$form.ShowDialog()
$form.Dispose()
