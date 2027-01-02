# DashboardGUI.ps1 - GUI Utama ClickTycoonIdle (V19 - Tab Kerja)
param([string]$ProfileName = "")
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Windows.Forms.DataVisualization

# --- SINGLETON mode pilih profil: hanya SATU dashboard tanpa -ProfileName ---
# Instance dgn profil dikunci per-profil oleh Lock-GuiProfile (satu profil = satu GUI/TUI).
$script:PickerLock = $null
if ($ProfileName -eq "") {
    $script:PickerLockPath = Join-Path $PSScriptRoot "..\Data\dashboard_picker.lock"
    $_dataDir = Split-Path -Parent $script:PickerLockPath
    if (-not (Test-Path $_dataDir)) { try { New-Item -ItemType Directory -Path $_dataDir | Out-Null } catch {} }
    try {
        $script:PickerLock = [System.IO.File]::Open($script:PickerLockPath, [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
        try { [System.IO.File]::WriteAllText($script:PickerLockPath, "$PID") } catch {}
    } catch {
        $holder = ""
        try { $holder = [System.IO.File]::ReadAllText($script:PickerLockPath).Trim() } catch {}
        if ($holder -eq "") { $holder = "tidak diketahui" }
        try { [System.Windows.Forms.MessageBox]::Show("Dashboard (pilih profil) sudah berjalan (PID $holder). Tutup itu, atau jalankan dengan -ProfileName.", "Sudah Berjalan") | Out-Null } catch { Write-Host "[DashboardGUI] Picker sudah berjalan (PID $holder)" }
        exit 1
    }
}

# --- ANTI-SLEEP ---
if (-not ([System.Management.Automation.PSTypeName]'SleepPreventer').Type) {
    Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public class SleepPreventer {
    [DllImport("kernel32.dll", CharSet = CharSet.Auto, SetLastError = true)]
    public static extern uint SetThreadExecutionState(uint esFlags);
    public const uint ES_CONTINUOUS = 0x80000000;
    public const uint ES_SYSTEM_REQUIRED = 0x00000001;
    public const uint ES_DISPLAY_REQUIRED = 0x00000002;
    public static void PreventSleep() { SetThreadExecutionState(ES_CONTINUOUS | ES_SYSTEM_REQUIRED | ES_DISPLAY_REQUIRED); }
    public static void AllowSleep() { SetThreadExecutionState(ES_CONTINUOUS); }
}
"@
}
[SleepPreventer]::PreventSleep()
Write-Host "[DashboardGUI] Versi antrian v3: eksekusi di luar kunci + kuitansi utk semua hasil (Executed/Held/Failed)" -ForegroundColor Cyan

# --- KONFIGURASI WARNA TEMA ---
$ColorBg       = [System.Drawing.Color]::FromArgb(24, 24, 28)
$ColorPanel    = [System.Drawing.Color]::FromArgb(36, 36, 42)
$ColorText     = [System.Drawing.Color]::FromArgb(220, 220, 225)
$ColorAccent   = [System.Drawing.Color]::FromArgb(0, 150, 255)
$ColorSuccess  = [System.Drawing.Color]::FromArgb(0, 200, 100)
$ColorDanger   = [System.Drawing.Color]::FromArgb(255, 60, 60)
$ColorGrid     = [System.Drawing.Color]::FromArgb(45, 45, 55)

# --- VARIABEL GLOBAL ---
$Global:RootPath = Split-Path -Parent $PSScriptRoot
. (Join-Path $Global:RootPath "Modules\Storage.ps1")
. (Join-Path $Global:RootPath "Modules\UiJsonQueue.ps1")
. (Join-Path $Global:RootPath "Modules\Clicker.ps1")
. (Join-Path $Global:RootPath "Modules\HouseMarket.ps1")
. (Join-Path $Global:RootPath "Modules\StockEconomy.ps1")
. (Join-Path $Global:RootPath "Modules\Mining.ps1")
$Global:ProfilesDir = Join-Path $Global:RootPath "Data\profiles"
$Global:StocksPath  = Join-Path $Global:RootPath "Data\stocks.json"
$Global:QueuePath   = Join-Path $Global:RootPath "Data\queue.json"
$Global:ReceiptsPath = Join-Path $Global:RootPath "Data\receipts.json"
$Global:HouseMarketPath = Join-Path $Global:RootPath "Data\house_market.json"
$Global:QueueLockPath = Join-Path $Global:RootPath "Data\queue.json.lock"
$Global:ProcessedOrderIds = New-Object System.Collections.Generic.List[string]
$Global:QueueSeenIds = New-Object System.Collections.Generic.List[string]
$Global:ConfigPath  = Join-Path $Global:RootPath "Core\Config.ps1"
$Global:WorkConfigPath = Join-Path $Global:RootPath "Data\work_config.json"
$Global:WorkCfgStamp = 0
$Global:WorkCfgCheck = 0
$Global:AnnouncePath = Join-Path $Global:RootPath "Data\announcements.json"
$Global:AnnounceStamp = 0
if (Test-Path $Global:WorkConfigPath) { $Global:WorkCfgStamp = (Get-Item $Global:WorkConfigPath).LastWriteTimeUtc.Ticks }
$Global:ProfilePath = ""
$Global:ActiveProfileName = ""
$Global:ProfileLockPath = ""
$Global:GameState   = $null
$Global:SaveCounter = 0
$Global:SelectedTicker = "AAPL"
$Global:CurrentTimeframe = 60
$Global:IsZoomed = $false
$Global:ZoomLevel = 1.0

# Load Config
$Global:Config = @{}
if (Test-Path $Global:ConfigPath) { . $Global:ConfigPath } 
else { $Global:Config = @{ MathWorkAutoMult=3.0; MathWorkAutoSec=20.0; MathWorkFastBonusClickMult=5.0; MathWorkFastBonusClickSec=15.0; MathWorkRewardBase=1000.0; MathAutoSkipSec=5.0; BuildMaterialCost=500000; BuildLaborCost=200000; BuildWaitMinutes=30; BuildSellMarkupPct=50; HouseType21_Cost=500000.0; HouseType21_Wait=20.0; HouseType45_Cost=1000000.0; HouseType45_Wait=30.0; HouseType90_Cost=2500000.0; HouseType90_Wait=45.0; HouseType120_Cost=5000000.0; HouseType120_Wait=60.0; HouseType21_Hebel=790; HouseType21_Semen=55; HouseType21_Pasir=10; HouseType21_WorkHours=90.0; HouseType21_MinWorkers=3; HouseType45_Hebel=1580; HouseType45_Semen=110; HouseType45_Pasir=20; HouseType45_WorkHours=180.0; HouseType45_MinWorkers=5; HouseType90_Hebel=3950; HouseType90_Semen=275; HouseType90_Pasir=50; HouseType90_WorkHours=270.0; HouseType90_MinWorkers=8; HouseType120_Hebel=7900; HouseType120_Semen=550; HouseType120_Pasir=100; HouseType120_WorkHours=360.0; HouseType120_MinWorkers=10; HebelPrice=300.0; SemenPrice=2000.0; PasirPrice=15000.0; ContractRewardBase=5000.0; AuctionDurationSec=30.0; AuctionMaxMarkupPct=120.0; WorkerBaseCost=25000.0; WorkerCostGrowth=1.35; WorkerXpPerLevel=10.0; WorkerSpeedBonusPerLvl=0.02; SellTaxPct=10.0; SellMaterialBonusPct=2.0; RentYieldPctPerHour=0.10; Facility_Carport_Cost=75000.0; Facility_Carport_RentPct=10.0; Facility_Taman_Cost=150000.0; Facility_Taman_RentPct=15.0; Facility_Kolam_Cost=250000.0; Facility_Kolam_RentPct=25.0; Facility_Rooftop_Cost=400000.0; Facility_Rooftop_RentPct=35.0; Saham_MomentumDetik=30.0 } }

function Get-Cfg([string]$key, [double]$def) {
    try { if ($Global:Config.ContainsKey($key)) { return [double]$Global:Config[$key] } } catch {}
    return $def
}

# Waktu Indonesia Barat (UTC+7) - dipakai untuk log kerja & batas waktu bonus.
function Get-WibNow {
    try { return [System.TimeZoneInfo]::ConvertTimeBySystemTimeZoneId([DateTime]::UtcNow, "SE Asia Standard Time") }
    catch { return [DateTime]::UtcNow.AddHours(7.0) }
}

# --- KUNCI PROFIL (sama dengan TUI: satu profil satu proses) ---
function Get-LockOwnerMessage($name, $lockPath) {
    $owner = "jendela lain"
    try {
        $parts = ([System.IO.File]::ReadAllText($lockPath, [System.Text.Encoding]::UTF8).Trim() -split '\|')
        if ($parts.Count -ge 5) {
            if ($parts[4] -eq 'GUI') { $owner = "DashboardGUI (jendela lain)" }
            elseif ($parts[4] -eq 'TUI') { $owner = "TUI" }
        }
    } catch { }
    return ("Profil '{0}' sedang berjalan di {1}. Tutup dulu, lalu coba lagi (satu profil hanya bisa dibuka di satu tempat: GUI atau TUI)." -f $name, $owner)
}

function Lock-GuiProfile($name) {
    $lp = Join-Path $Global:ProfilesDir ($name + ".lock")
    $content = ("{0}|{1}|{2}|{3}|{4}" -f $PID, $env:COMPUTERNAME, [DateTime]::UtcNow.ToString('o'), [System.Guid]::NewGuid().ToString(), "GUI")
    for ($i = 0; $i -lt 2; $i++) {
        try {
            $fs = [System.IO.File]::Open($lp, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
            $bytes = [System.Text.Encoding]::UTF8.GetBytes($content)
            $fs.Write($bytes, 0, $bytes.Length)
            $fs.Close(); $fs.Dispose()
            $Global:ProfileLockPath = $lp
            return
        } catch {
            $alive = $false
            try {
                $raw = [System.IO.File]::ReadAllText($lp).Trim()
                $lockPid = 0
                if ([int]::TryParse(($raw -split '\|')[0], [ref]$lockPid)) {
                    try { $null = Get-Process -Id $lockPid -ErrorAction Stop; $alive = $true } catch { $alive = $false }
                }
            } catch { $alive = $false }
            if ($alive) { throw (Get-LockOwnerMessage $name $lp) }
            Remove-Item $lp -Force -ErrorAction SilentlyContinue
        }
    }
    throw ("Gagal mengunci profil '{0}'. Coba lagi." -f $name)
}

function Unlock-GuiProfile {
    if ($Global:ProfileLockPath -ne "") {
        Remove-Item $Global:ProfileLockPath -Force -ErrorAction SilentlyContinue
        $Global:ProfileLockPath = ""
    }
}

# --- FUNGSI BANTU DATA ---
function Ensure-GameStateShape($state) {
    if ($null -eq $state) { return $state }
    if ($null -eq $state.PSObject.Properties['Player']) {
        $state | Add-Member -MemberType NoteProperty -Name 'Player' -Value ([PSCustomObject]@{ Money = 0.0; Prestige = 0; Clicks = 0; MathSolved = 0; PlaytimeSec = 0.0 }) -Force
    }
    if ($null -eq $state.PSObject.Properties['Sectors']) {
        $state | Add-Member -MemberType NoteProperty -Name 'Sectors' -Value ([PSCustomObject]@{}) -Force
    }
    if ($null -eq $state.Sectors.PSObject.Properties['Clicker']) {
        $state.Sectors | Add-Member -MemberType NoteProperty -Name 'Clicker' -Value ([PSCustomObject]@{}) -Force
    }
    if ($null -eq $state.Sectors.Clicker.PSObject.Properties['Level']) {
        $state.Sectors.Clicker | Add-Member -MemberType NoteProperty -Name 'Level' -Value 1 -Force
    }
    if ($null -eq $state.Sectors.Clicker.PSObject.Properties['AutoRate']) {
        $state.Sectors.Clicker | Add-Member -MemberType NoteProperty -Name 'AutoRate' -Value 0.0 -Force
    }
    if ($null -eq $state.PSObject.Properties['Flags']) {
        $state | Add-Member -MemberType NoteProperty -Name 'Flags' -Value ([PSCustomObject]@{}) -Force
    }
    $metaProperty = $state.PSObject.Properties['Meta']
    if ($null -eq $metaProperty -or $null -eq $metaProperty.Value) {
        $state | Add-Member -MemberType NoteProperty -Name 'Meta' -Value ([PSCustomObject]@{
            SaveVersion = 1
            CreatedUtc = [DateTime]::UtcNow.ToString("o")
            LastSaveUtc = [DateTime]::UtcNow.ToString("o")
            Sessions = @()
        }) -Force
    }
    return $state
}

function Load-GameData {
    if ($Global:ProfilePath -ne "" -and (Test-Path $Global:ProfilePath)) {
        try {
            $gs = Read-JsonSafe $Global:ProfilePath $null
            if ($null -ne $gs) { $Global:GameState = Ensure-GameStateShape $gs }
        } catch {}
    }
}

function Save-GameData {
    param([switch]$SkipSchedule, [switch]$Blocking)

    if (-not $SkipSchedule -and $null -ne $Global:GameState -and $Global:ProfilePath -ne "" -and (Get-Command Invoke-UiJsonOperation -ErrorAction SilentlyContinue)) {
        $scheduleResult = Invoke-UiJsonOperation -Key 'Dashboard-SaveGame' -LockPaths @("$Global:ProfilePath.lock") -Operation { Save-GameData -SkipSchedule } -Blocking:$Blocking -RetryOnFalse
        if ($scheduleResult.Status -eq 'Completed') { return [bool]$scheduleResult.Result }
        return $false
    }
    if ($null -ne $Global:GameState -and $Global:ProfilePath -ne "") {
        if (Get-Command Sync-ClickerTabIncome -ErrorAction SilentlyContinue) {
            Sync-ClickerTabIncome -NowUtc ([DateTime]::UtcNow) -IsMainTabSelected (Test-DashboardMainTabSelected) -CreditBanked
        }
        if (Get-Command Flush-ClickerPendingGain -ErrorAction SilentlyContinue) { Flush-ClickerPendingGain }
        if (Get-Command Flush-LedgerBuffers -ErrorAction SilentlyContinue) {
            try { Flush-LedgerBuffers } catch { }
        }
        $jsonSaved = $false
        try {
            $Global:GameState.Meta.LastSaveUtc = [DateTime]::UtcNow.ToString('o')
            $jsonSaved = Write-JsonSafe $Global:ProfilePath $Global:GameState 10
        } catch { $jsonSaved = $false }
        if (-not $jsonSaved) { return $false }
        # Fase 5a: cermin profil ke SQLite utk laporan/audit lintas profil (silent-fail)
        try {
            $profName = [string]$Global:ActiveProfileName
            if ($profName -eq "") { try { $profName = [System.IO.Path]::GetFileNameWithoutExtension($Global:ProfilePath) } catch { } }
            if ($profName -ne "") {
                $mirMoney = 0.0
                try { $mirMoney = [double]$Global:GameState.Player.Money } catch { }
                $mirHold = $null
                try { $mirHold = $Global:GameState.Portfolio } catch { }
                Mirror-SeProfile -Profile $profName -Money $mirMoney -Holdings $mirHold
            }
        } catch { }
        return $true
    }
    return $false
}

# --- JENDELA FINANSIAL (mode bergantian / background) ---
# Preferensi disimpan di Data\work_config.json key "FinansialMode": 0 = bergantian (default), 1 = background.
function Get-FinansialMode {
    try {
        if (Test-Path $Global:WorkConfigPath) {
            $raw = Read-JsonSafe $Global:WorkConfigPath $null
            if ($null -ne $raw) {
                $p = $raw.PSObject.Properties['FinansialMode']
                if ($null -ne $p) { if ([int]$p.Value -eq 1) { return 1 } }
            }
        }
    } catch {}
    return 0
}

function Set-FinansialMode([int]$v) {
    try {
        $obj = $null
        if (Test-Path $Global:WorkConfigPath) { $obj = Read-JsonSafe $Global:WorkConfigPath $null }
        if ($null -eq $obj) { $obj = [pscustomobject]@{ FinansialMode = [int]$v } }
        else { $obj | Add-Member -MemberType NoteProperty -Name FinansialMode -Value ([int]$v) -Force }
        Write-JsonSafe $Global:WorkConfigPath $obj 10 | Out-Null
    } catch {}
}

# --- PREFERENSI PASAR SAHAM (per-profil; disimpan di GameState.Meta -> ikut save profil) ---
function Get-MetaValue([string]$k) {
    try {
        $m = $null
        if ($null -ne $Global:GameState) { $m = $Global:GameState.Meta }
        if ($null -eq $m) { return $null }
        if ($m -is [System.Collections.IDictionary]) { if ($m.Contains($k)) { return $m[$k] } else { return $null } }
        $p = $m.PSObject.Properties[$k]
        if ($null -ne $p) { return $p.Value }
    } catch { }
    return $null
}

function Set-MetaValue([string]$k, $v) {
    try {
        $m = $Global:GameState.Meta
        if ($null -eq $m) { return }
        if ($m -is [System.Collections.IDictionary]) { $m[$k] = $v }
        else { $m | Add-Member -MemberType NoteProperty -Name $k -Value $v -Force }
    } catch { }
}

function Get-SmartTradingDefaultQty {
    try {
        $raw = Get-MetaValue 'SmartTradingDefaultQty'
        if ($null -ne $raw) {
            $qty = [int]$raw
            if ($qty -gt 0) { return $qty }
        }
    } catch { }
    try {
        $qty = [int](Get-Cfg 'SmartTradingDefaultQty' 100)
        if ($qty -gt 0) { return $qty }
    } catch { }
    return 100
}

# Mode grafik kartu saham: "live" (default) | "manual" | "off"
function Get-PrefCardGraph {
    $v = Get-MetaValue "PrefCardGraph"
    if ($v -eq "manual" -or $v -eq "off" -or $v -eq "auto") { return [string]$v }
    return "live"
}

# Interval reload otomatis grafik kartu (detik), dipakai mode "auto" (default 10, min 3)
# Tidak ada/tidak valid -> 10; angka valid tapi < 3 -> clamp 3
function Get-PrefCardAutoSec {
    $raw = Get-MetaValue "PrefCardAutoSec"
    if ($null -eq $raw) { return 10 }
    try { $v = [int]$raw } catch { return 10 }
    if ($v -lt 3) { return 3 }
    return $v
}

# Mode grafik besar: "line" (default) | "candle"
function Get-PrefChartStyle {
    if ((Get-MetaValue "PrefChartStyle") -eq "candle") { return "candle" }
    return "line"
}

# Dialog preferensi ala pengaturan: panel kiri daftar kategori, panel kanan isinya
function Show-PrefStockDialog {
    if ($null -eq $Global:GameState) { return }
    $dlg = New-Object System.Windows.Forms.Form
    $dlg.Text = "Preferensi - Pasar Saham"
    $dlg.ClientSize = New-Object System.Drawing.Size(530, 240)
    $dlg.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $dlg.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $dlg.MaximizeBox = $false
    $dlg.MinimizeBox = $false

    # Panel kiri: daftar kategori
    $lst = New-Object System.Windows.Forms.ListBox
    $lst.Location = New-Object System.Drawing.Point(10, 10)
    $lst.Size = New-Object System.Drawing.Size(170, 170)
    $lst.Font = New-Object System.Drawing.Font("Segoe UI", 10)
    [void]$lst.Items.Add("Grafik Kartu Saham")
    [void]$lst.Items.Add("Grafik Besar")
    [void]$lst.Items.Add("Smart Trading")
    $dlg.Controls.Add($lst)

    # Panel kanan 1: mode grafik kartu
    $pnlCard = New-Object System.Windows.Forms.Panel
    $pnlCard.Location = New-Object System.Drawing.Point(190, 10)
    $pnlCard.Size = New-Object System.Drawing.Size(330, 170)
    $dlg.Controls.Add($pnlCard)

    $rbLive = New-Object System.Windows.Forms.RadioButton
    $rbLive.Text = "Live - grafik kartu update otomatis"
    $rbLive.Location = New-Object System.Drawing.Point(10, 15)
    $rbLive.Size = New-Object System.Drawing.Size(310, 24)
    $rbLive.Font = New-Object System.Drawing.Font("Segoe UI", 9.5)
    $pnlCard.Controls.Add($rbLive)

    $rbManual = New-Object System.Windows.Forms.RadioButton
    $rbManual.Text = "Reload manual - update hanya saat diminta"
    $rbManual.Location = New-Object System.Drawing.Point(10, 45)
    $rbManual.Size = New-Object System.Drawing.Size(310, 24)
    $rbManual.Font = New-Object System.Drawing.Font("Segoe UI", 9.5)
    $pnlCard.Controls.Add($rbManual)

    $lblManualNote = New-Object System.Windows.Forms.Label
    $lblManualNote.Text = "(tombol Reload kecil di kanan grafik kartu)"
    $lblManualNote.Location = New-Object System.Drawing.Point(28, 69)
    $lblManualNote.Size = New-Object System.Drawing.Size(290, 18)
    $lblManualNote.ForeColor = [System.Drawing.Color]::Gray
    $pnlCard.Controls.Add($lblManualNote)

    $rbOff = New-Object System.Windows.Forms.RadioButton
    $rbOff.Text = "Tanpa grafik - simbol naik/turun/diam + durasi detik"
    $rbOff.Location = New-Object System.Drawing.Point(10, 95)
    $rbOff.Size = New-Object System.Drawing.Size(310, 24)
    $rbOff.Font = New-Object System.Drawing.Font("Segoe UI", 9.5)
    $pnlCard.Controls.Add($rbOff)

    $rbAuto = New-Object System.Windows.Forms.RadioButton
    $rbAuto.Text = "Reload otomatis setiap"
    $rbAuto.Location = New-Object System.Drawing.Point(10, 125)
    $rbAuto.Size = New-Object System.Drawing.Size(200, 24)
    $rbAuto.Font = New-Object System.Drawing.Font("Segoe UI", 9.5)
    $pnlCard.Controls.Add($rbAuto)

    $txtAutoSec = New-Object System.Windows.Forms.TextBox
    $txtAutoSec.Location = New-Object System.Drawing.Point(212, 126)
    $txtAutoSec.Size = New-Object System.Drawing.Size(45, 23)
    $pnlCard.Controls.Add($txtAutoSec)

    $lblAutoSec = New-Object System.Windows.Forms.Label
    $lblAutoSec.Text = "detik (min 3)"
    $lblAutoSec.Location = New-Object System.Drawing.Point(262, 130)
    $lblAutoSec.Size = New-Object System.Drawing.Size(90, 18)
    $lblAutoSec.ForeColor = [System.Drawing.Color]::Gray
    $pnlCard.Controls.Add($lblAutoSec)

    # Panel kanan 2: mode grafik besar (gantinya tombol Candle di atas grafik)
    $pnlChart = New-Object System.Windows.Forms.Panel
    $pnlChart.Location = New-Object System.Drawing.Point(190, 10)
    $pnlChart.Size = New-Object System.Drawing.Size(330, 170)
    $pnlChart.Visible = $false
    $dlg.Controls.Add($pnlChart)

    $rbLine = New-Object System.Windows.Forms.RadioButton
    $rbLine.Text = "Garis"
    $rbLine.Location = New-Object System.Drawing.Point(10, 15)
    $rbLine.Size = New-Object System.Drawing.Size(300, 24)
    $rbLine.Font = New-Object System.Drawing.Font("Segoe UI", 9.5)
    $pnlChart.Controls.Add($rbLine)

    $rbCandle = New-Object System.Windows.Forms.RadioButton
    $rbCandle.Text = "Candlestick"
    $rbCandle.Location = New-Object System.Drawing.Point(10, 45)
    $rbCandle.Size = New-Object System.Drawing.Size(300, 24)
    $rbCandle.Font = New-Object System.Drawing.Font("Segoe UI", 9.5)
    $pnlChart.Controls.Add($rbCandle)

    # Panel kanan 3: Smart Trading (per profil)
    $pnlSmart = New-Object System.Windows.Forms.Panel
    $pnlSmart.Location = New-Object System.Drawing.Point(190, 10)
    $pnlSmart.Size = New-Object System.Drawing.Size(330, 170)
    $pnlSmart.Visible = $false
    $dlg.Controls.Add($pnlSmart)

    $lblSmartQty = New-Object System.Windows.Forms.Label
    $lblSmartQty.Text = "Default jumlah lembar tiap beli (lembar):"
    $lblSmartQty.Location = New-Object System.Drawing.Point(10, 15)
    $lblSmartQty.AutoSize = $true
    $pnlSmart.Controls.Add($lblSmartQty)

    $cboSmartQty = New-Object System.Windows.Forms.ComboBox
    $cboSmartQty.DropDownStyle = [System.Windows.Forms.ComboBoxStyle]::DropDownList
    foreach ($q in @(10, 100, 200, 400)) { [void]$cboSmartQty.Items.Add([string]$q) }
    $cboSmartQty.Location = New-Object System.Drawing.Point(10, 45)
    $cboSmartQty.Size = New-Object System.Drawing.Size(120, 24)
    $pnlSmart.Controls.Add($cboSmartQty)

    # Isi awal dari preferensi tersimpan (per-profil)
    $curCard = Get-PrefCardGraph
    if ($curCard -eq "manual") { $rbManual.Checked = $true } elseif ($curCard -eq "off") { $rbOff.Checked = $true } elseif ($curCard -eq "auto") { $rbAuto.Checked = $true } else { $rbLive.Checked = $true }
    $txtAutoSec.Text = [string](Get-PrefCardAutoSec)
    if ((Get-PrefChartStyle) -eq "candle") { $rbCandle.Checked = $true } else { $rbLine.Checked = $true }
    $smartQty = Get-SmartTradingDefaultQty
    $cboSmartQty.SelectedItem = [string][int]$smartQty
    if ($null -eq $cboSmartQty.SelectedItem) { $cboSmartQty.SelectedIndex = 1 }

    $lst.Add_SelectedIndexChanged({
        try {
            $pnlCard.Visible = ($lst.SelectedIndex -eq 0)
            $pnlChart.Visible = ($lst.SelectedIndex -eq 1)
            $pnlSmart.Visible = ($lst.SelectedIndex -eq 2)
        } catch { }
    })
    $lst.SelectedIndex = 0

    $btnOk = New-Object System.Windows.Forms.Button
    $btnOk.Text = "Simpan"
    $btnOk.Location = New-Object System.Drawing.Point(190, 195)
    $btnOk.Size = New-Object System.Drawing.Size(100, 30)
    $dlg.Controls.Add($btnOk)
    $btnBatal = New-Object System.Windows.Forms.Button
    $btnBatal.Text = "Batal"
    $btnBatal.Location = New-Object System.Drawing.Point(300, 195)
    $btnBatal.Size = New-Object System.Drawing.Size(100, 30)
    $dlg.Controls.Add($btnBatal)

    $btnOk.Add_Click({
        try {
            $mode = "live"
            if ($rbManual.Checked) { $mode = "manual" } elseif ($rbOff.Checked) { $mode = "off" } elseif ($rbAuto.Checked) { $mode = "auto" }
            $style = "line"
            if ($rbCandle.Checked) { $style = "candle" }
            Set-MetaValue "PrefCardGraph" $mode
            Set-MetaValue "PrefChartStyle" $style
            $sq = Get-SmartTradingDefaultQty
            try { $sq = [int]$cboSmartQty.SelectedItem } catch { }
            if ($sq -le 0) { $sq = Get-SmartTradingDefaultQty }
            Set-MetaValue 'SmartTradingDefaultQty' $sq
            if ($mode -eq "auto") {
                $nSec = 10
                try { $nSec = [int]$txtAutoSec.Text.Trim() } catch { $nSec = 10 }
                if ($nSec -lt 3) { $nSec = 3 }
                Set-MetaValue "PrefCardAutoSec" $nSec
                $Global:CardAutoLast = [DateTime]::Now
            }
            Save-GameData
            $Global:ChartCandles = ($style -eq "candle")
            Apply-CardGraphModeAll
            try { Request-ChartRedraw; Update-Chart } catch { }
            $dlg.DialogResult = [System.Windows.Forms.DialogResult]::OK
            $dlg.Close()
        } catch { }
    })
    $btnBatal.Add_Click({
        $dlg.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
        $dlg.Close()
    })

    $Global:UIDialogOpen = $true
    try { [void]$dlg.ShowDialog($form) } finally { $Global:UIDialogOpen = $false }
}

# Teks peringatan memori (dipakai alert saat pindah ke mode background): memori proses + % RAM sistem.
function Get-MemoryAlertText {
    $procMb = 0.0; $pct = 0.0
    try {
        $p = Get-Process -Id $PID
        $procMb = [Math]::Round($p.WorkingSet64 / 1MB, 1)
    } catch {}
    try {
        $os = Get-CimInstance Win32_OperatingSystem
        $totalKb = [double]$os.TotalVisibleMemorySize
        $freeKb = [double]$os.FreePhysicalMemory
        if ($totalKb -gt 0) { $pct = [Math]::Round(100.0 * ($totalKb - $freeKb) / $totalKb, 1) }
    } catch {}
    return ("Memori proses Dashboard: {0} MB | RAM sistem terpakai: {1}%" -f $procMb, $pct)
}

# Mode background: return $true bila Jendela Finansial sudah ditutup (prosesnya mati)
# -> Dashboard harus dimunculkan lagi. Membersihkan file penanda + reset flag.
function Test-FinansialReturn {
    if (-not $Global:FinansialHidden) { return $false }
    if (-not (Test-Path $Global:FinansialPidPath)) { return $false }
    $fp = 0
    try { $fp = [int](([System.IO.File]::ReadAllText($Global:FinansialPidPath).Trim()) -split '\|')[0] } catch { $fp = 0 }
    if ($fp -le 0) { return $false }
    $alive = $false
    try { $alive = ($null -ne (Get-Process -Id $fp -ErrorAction SilentlyContinue)) } catch {}
    if ($alive) { return $false }
    try { Remove-Item $Global:FinansialPidPath -Force -ErrorAction SilentlyContinue } catch {}
    $Global:FinansialHidden = $false
    return $true
}

# Buka Jendela Finansial sesuai preferensi (FinansialMode).
function Open-FinansialWindow {
    if ($Global:ActiveProfileName -eq "") { return }
    $mode = "switch"
    if ((Get-FinansialMode) -eq 1) { $mode = "background" }
    Save-GameData
    try {
        Start-Process -FilePath "powershell" -WorkingDirectory $Global:RootPath -WindowStyle Hidden -ArgumentList @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", (Join-Path $Global:RootPath "Core\FinancialGUI.ps1"), "-ProfileName", $Global:ActiveProfileName, "-Mode", $mode) | Out-Null
    } catch {
        [System.Windows.Forms.MessageBox]::Show("Gagal membuka jendela Finansial: " + $_.Exception.Message) | Out-Null
        return
    }
    if ($mode -eq "background") {
        $Global:FinansialHidden = $true
        $form.Hide()   # Dashboard tetap hidup (timer jalan), hanya disembunyikan
    } else {
        $form.Close()  # FormClosing: Save-GameData + Unlock-GuiProfile; Financial dibuka -> Dashboard exit
    }
}

$Global:StocksCache = $null
$Global:StocksCacheTime = [DateTime]::MinValue
$Global:EngineCheckCounter = 0
$Global:FinansialHidden = $false
$Global:FinansialPidPath = Join-Path $Global:RootPath "Data\finansial.pid"

function Load-StocksData {
    if ($null -ne $Global:StocksCache -and ([DateTime]::Now - $Global:StocksCacheTime).TotalMilliseconds -lt 5000) { return $Global:StocksCache }
    $parsed = Read-JsonSafe $Global:StocksPath $null
    if ($null -ne $parsed) {
        $Global:StocksCache = $parsed
        $Global:StocksCacheTime = [DateTime]::Now
        return $parsed
    }
    # GAGAL baca (file korup/hilang & .bak tak membantu): pakai cache terakhir
    # yang baik (stale-while-revalidate) - JANGAN kirim array kosong, agar
    # Sync-StockCards tidak menghapus SEMUA kartu saham saat file bermasalah.
    if ($null -ne $Global:StocksCache) { return $Global:StocksCache }
    return @()
}

function Test-MarketEngineAlive {
    try {
        if (-not (Test-Path $Global:StocksPath)) { return $false }
        return (([DateTime]::Now - (Get-Item $Global:StocksPath).LastWriteTime).TotalSeconds -lt 15)
    } catch { return $false }
}

function Ensure-MarketEngine {
    if (Test-MarketEngineAlive) { return }
    $enginePath = Join-Path $Global:RootPath "Core\MarketEngine.ps1"
    try {
        Start-Process -FilePath "powershell" -ArgumentList @("-ExecutionPolicy", "Bypass", "-WindowStyle", "Hidden", "-File", $enginePath) -WindowStyle Hidden | Out-Null
        Write-Host "[GUI] Market engine tidak terdeteksi -> dijalankan otomatis (harga & grafik aktif)."
    } catch {
        Write-Host "[GUI][WARN] Gagal menjalankan market engine: $($_.Exception.Message)"
    }
}

# =====================================================================
# FORM PEMILIHAN PROFIL
# =====================================================================
$formLogin = New-Object System.Windows.Forms.Form
$formLogin.Text = "Pilih Profil - ClickTycoonIdle"
$formLogin.Size = New-Object System.Drawing.Size(400, 500)
$formLogin.StartPosition = "CenterScreen"
$formLogin.BackColor = $ColorBg
$formLogin.ForeColor = $ColorText
$formLogin.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
$formLogin.MaximizeBox = $false

$lblTitle = New-Object System.Windows.Forms.Label
$lblTitle.Text = "Pilih Profil Anda"
$lblTitle.Font = New-Object System.Drawing.Font("Segoe UI", 16, [System.Drawing.FontStyle]::Bold)
$lblTitle.ForeColor = $ColorAccent
$lblTitle.Location = New-Object System.Drawing.Point(20, 20)
$lblTitle.AutoSize = $true
$formLogin.Controls.Add($lblTitle)

$listBoxProfiles = New-Object System.Windows.Forms.ListBox
$listBoxProfiles.Location = New-Object System.Drawing.Point(20, 60)
$listBoxProfiles.Size = New-Object System.Drawing.Size(340, 300)
$listBoxProfiles.BackColor = $ColorPanel
$listBoxProfiles.ForeColor = $ColorText
$listBoxProfiles.Font = New-Object System.Drawing.Font("Segoe UI", 12)
$listBoxProfiles.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
$formLogin.Controls.Add($listBoxProfiles)

if (Test-Path $Global:ProfilesDir) {
    $files = Get-ChildItem -Path $Global:ProfilesDir -Filter "*.json" | Select-Object -ExpandProperty BaseName
    foreach ($f in $files) { $listBoxProfiles.Items.Add($f) | Out-Null }
}

if ($ProfileName -ne "") {
    $autoMatch = $false
    foreach ($f in $listBoxProfiles.Items) {
        if ($f -eq $ProfileName) { $autoMatch = $true; break }
    }
    if ($autoMatch) {
        try {
            Lock-GuiProfile $ProfileName
            $Global:ActiveProfileName = $ProfileName
            $Global:ProfilePath = Join-Path $Global:ProfilesDir ($ProfileName + ".json")
            Write-Host ("[DashboardGUI] Auto-login profil '{0}' (parameter -ProfileName)" -f $ProfileName) -ForegroundColor Cyan
            # JANGAN Close() di sini: form belum pernah ditampilkan -> Close() = Dispose()
            # -> ShowDialog() nanti melempar ObjectDisposedException "Cannot access a disposed object".
            # ShowDialog di bawah dilewati via guard (ActiveProfileName sudah terisi).
        } catch {
            [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, "Profil Sedang Dipakai")
        }
    } else {
        [System.Windows.Forms.MessageBox]::Show(("Profil '{0}' tidak ditemukan di Data\profiles" -f $ProfileName), "Auto-Login Gagal")
    }
}

$btnLogin = New-Object System.Windows.Forms.Button
$btnLogin.Text = "Masuk Game"
$btnLogin.Location = New-Object System.Drawing.Point(20, 380)
$btnLogin.Size = New-Object System.Drawing.Size(340, 50)
$btnLogin.BackColor = $ColorAccent
$btnLogin.ForeColor = [System.Drawing.Color]::White
$btnLogin.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnLogin.FlatAppearance.BorderSize = 0
$btnLogin.Font = New-Object System.Drawing.Font("Segoe UI", 12, [System.Drawing.FontStyle]::Bold)
$btnLogin.Add_Click({
    if ($listBoxProfiles.SelectedIndex -ge 0) {
        $name = $listBoxProfiles.SelectedItem.ToString()
        try {
            Lock-GuiProfile $name
            $Global:ActiveProfileName = $name
            $Global:ProfilePath = Join-Path $Global:ProfilesDir ($name + ".json")
            Write-Host ("[WEB BELI] Mulai memantau antrian Data\queue.json untuk profil '{0}'" -f $Global:ActiveProfileName) -ForegroundColor Cyan
            $formLogin.Close()
        } catch {
            [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, "Profil Sedang Dipakai")
        }
    } else {
        [System.Windows.Forms.MessageBox]::Show("Silakan pilih profil terlebih dahulu!")
    }
})
$formLogin.Controls.Add($btnLogin)
# Auto-login (-ProfileName): form picker TIDAK perlu ditampilkan (dan TIDAK boleh
# ShowDialog setelah form di-dispose). Hanya tampilkan bila belum login (pilih manual).
if ($Global:ActiveProfileName -eq "") { $formLogin.ShowDialog() | Out-Null }
else { try { $formLogin.Dispose() } catch {} }

# Lepas lock picker: lanjut sebagai profil (dikunci per-profil) atau batal (bebaskan slot picker)
if ($null -ne $script:PickerLock) { try { $script:PickerLock.Close(); $script:PickerLock.Dispose() } catch {}; $script:PickerLock = $null }

if ($Global:ActiveProfileName -eq "") { return }
Load-GameData

# =====================================================================
# FORM UTAMA
# =====================================================================
$form = New-Object System.Windows.Forms.Form
$form.Text = "ClickTycoonIdle - Dashboard (" + $Global:ActiveProfileName + ")"
$form.Size = New-Object System.Drawing.Size(1200, 900)
$form.StartPosition = "CenterScreen"
$form.BackColor = $ColorBg
$form.ForeColor = $ColorText

$tabControl = New-Object System.Windows.Forms.TabControl
$tabControl.Dock = [System.Windows.Forms.DockStyle]::Fill
$tabControl.Font = New-Object System.Drawing.Font("Segoe UI", 10, [System.Drawing.FontStyle]::Bold)
$form.Controls.Add($tabControl)

# Menubar atas: tempat SATU-SATUNYA tombol Logout (tombol Logout lama di tab dihapus).
# MenuStrip di-add SETELAH tabControl (Dock Fill): kontrol terakhir di-add di-layout
# lebih dulu, jadi menubar mengklaim strip atas dan tabControl mengisi sisanya.
$menuMain = New-Object System.Windows.Forms.MenuStrip
$menuMain.Dock = [System.Windows.Forms.DockStyle]::Top
$menuMain.BackColor = [System.Drawing.Color]::FromArgb(36, 36, 42)
$menuMain.ShowItemToolTips = $false
# Info status di paling KIRI menubar (di-update oleh Update-AllUI):
# cash + clicker level + auto income + stock buff + click buff.
$miStats = New-Object System.Windows.Forms.ToolStripLabel
$miStats.Text = "Cash: -  |  Lv -  |  Auto: -  |  Stock: -  |  Click: -"
$miStats.ForeColor = [System.Drawing.Color]::Gainsboro
$miStats.Font = New-Object System.Drawing.Font("Segoe UI", 9)
$miStats.Padding = New-Object System.Windows.Forms.Padding(8, 0, 16, 0)
[void]$menuMain.Items.Add($miStats)
$miLogout = New-Object System.Windows.Forms.ToolStripMenuItem
$miLogout.Text = "Logout"
$miLogout.ForeColor = [System.Drawing.Color]::FromArgb(255, 130, 130)
$miLogout.Font = New-Object System.Drawing.Font("Segoe UI", 9, [System.Drawing.FontStyle]::Bold)
# Logout di paling KANAN menubar.
$miLogout.Alignment = [System.Windows.Forms.ToolStripItemAlignment]::Right
$miLogout.Add_Click({
    $Global:ActiveProfileName = ""
    $Global:ProfilePath = ""
    $form.Close()
})
[void]$menuMain.Items.Add($miLogout)
$form.Controls.Add($menuMain)

# =====================================================================
# TAB 1: DASHBOARD UTAMA
# =====================================================================
$tabMain = New-Object System.Windows.Forms.TabPage
$tabMain.Text = "  Dashboard Utama  "
$tabMain.BackColor = $ColorPanel
$tabControl.TabPages.Add($tabMain)

$lblProfileDash = New-Object System.Windows.Forms.Label
$lblProfileDash.Text = "Profil: " + $Global:ActiveProfileName
$lblProfileDash.Font = New-Object System.Drawing.Font("Segoe UI", 16, [System.Drawing.FontStyle]::Bold)
$lblProfileDash.ForeColor = $ColorSuccess
$lblProfileDash.Location = New-Object System.Drawing.Point(30, 30)
$lblProfileDash.AutoSize = $true
$tabMain.Controls.Add($lblProfileDash)

$lblCashDash = New-Object System.Windows.Forms.Label
$lblCashDash.Text = "Cash: Rp 0"
$lblCashDash.Font = New-Object System.Drawing.Font("Segoe UI", 24, [System.Drawing.FontStyle]::Bold)
$lblCashDash.ForeColor = $ColorAccent
$lblCashDash.Location = New-Object System.Drawing.Point(30, 70)
$lblCashDash.AutoSize = $true
$tabMain.Controls.Add($lblCashDash)

$lblNetWorth = New-Object System.Windows.Forms.Label
$lblNetWorth.Text = "Net Worth: Rp 0"
$lblNetWorth.Font = New-Object System.Drawing.Font("Segoe UI", 14)
$lblNetWorth.Location = New-Object System.Drawing.Point(30, 120)
$lblNetWorth.AutoSize = $true
$tabMain.Controls.Add($lblNetWorth)

$lblAssets = New-Object System.Windows.Forms.Label
$lblAssets.Text = "Assets: Rp 0"
$lblAssets.Font = New-Object System.Drawing.Font("Segoe UI", 14)
$lblAssets.Location = New-Object System.Drawing.Point(30, 150)
$lblAssets.AutoSize = $true
$tabMain.Controls.Add($lblAssets)

$lblClickLvl = New-Object System.Windows.Forms.Label
$lblClickLvl.Text = "Clicker Level: 1"
$lblClickLvl.Font = New-Object System.Drawing.Font("Segoe UI", 12, [System.Drawing.FontStyle]::Bold)
$lblClickLvl.Location = New-Object System.Drawing.Point(30, 200)
$lblClickLvl.AutoSize = $true
$tabMain.Controls.Add($lblClickLvl)

$lblClickVal = New-Object System.Windows.Forms.Label
$lblClickVal.Text = "Click Value: Rp 1"
$lblClickVal.Font = New-Object System.Drawing.Font("Segoe UI", 12)
$lblClickVal.Location = New-Object System.Drawing.Point(30, 230)
$lblClickVal.AutoSize = $true
$tabMain.Controls.Add($lblClickVal)

$lblAutoRate = New-Object System.Windows.Forms.Label
$lblAutoRate.Text = "Auto Income: Rp 0/s"
$lblAutoRate.Font = New-Object System.Drawing.Font("Segoe UI", 12)
$lblAutoRate.Location = New-Object System.Drawing.Point(30, 260)
$lblAutoRate.AutoSize = $true
$tabMain.Controls.Add($lblAutoRate)

$lblBuffInfo = New-Object System.Windows.Forms.Label
$lblBuffInfo.Text = "Stock Buff: Tidak Ada"
$lblBuffInfo.Font = New-Object System.Drawing.Font("Segoe UI", 12, [System.Drawing.FontStyle]::Bold)
$lblBuffInfo.ForeColor = [System.Drawing.Color]::Orange
$lblBuffInfo.Location = New-Object System.Drawing.Point(30, 290)
$lblBuffInfo.AutoSize = $true
$tabMain.Controls.Add($lblBuffInfo)

$lblClickBuffInfo = New-Object System.Windows.Forms.Label
$lblClickBuffInfo.Text = "Click Buff: Tidak Ada"
$lblClickBuffInfo.Font = New-Object System.Drawing.Font("Segoe UI", 12, [System.Drawing.FontStyle]::Bold)
$lblClickBuffInfo.ForeColor = [System.Drawing.Color]::Orange
$lblClickBuffInfo.Location = New-Object System.Drawing.Point(30, 325)
$lblClickBuffInfo.AutoSize = $true
$tabMain.Controls.Add($lblClickBuffInfo)

$lblAnnounce = New-Object System.Windows.Forms.Label
$lblAnnounce.Text = "PENGUMUMAN:"
$lblAnnounce.Font = New-Object System.Drawing.Font("Segoe UI", 9)
$lblAnnounce.ForeColor = [System.Drawing.Color]::FromArgb(130, 200, 255)
$lblAnnounce.Location = New-Object System.Drawing.Point(30, 365)
$lblAnnounce.Size = New-Object System.Drawing.Size(340, 230)
$tabMain.Controls.Add($lblAnnounce)

# Font tombol "efektif": teks diukur dengan TextRenderer (ikut DPI/skala layar);
# bila tidak muat di lebar tombol, font diturunkan bertahap 12 -> 7 pt sampai tampil utuh.
# Ini mencegah teks tombol terpotong pada skala tampilan Windows di atas 100%.
function Get-FitButtonFont([string]$text, [int]$w) {
    try {
        $maxW = $w - 12
        $size = 12.0
        while ($size -gt 7.0) {
            $f = New-Object System.Drawing.Font("Segoe UI", $size, [System.Drawing.FontStyle]::Bold)
            $tw = [Math]::Ceiling([System.Windows.Forms.TextRenderer]::MeasureText($text, $f).Width)
            if ($tw -le $maxW) { return $f }
            $size -= 0.5
        }
        return (New-Object System.Drawing.Font("Segoe UI", 7.0, [System.Drawing.FontStyle]::Bold))
    } catch {
        try { return (New-Object System.Drawing.Font("Segoe UI", 9, [System.Drawing.FontStyle]::Bold)) } catch { return $null }
    }
}

function Create-ActionButton($text, $x, $y, $w, $h, $bgColor) {
    $btn = New-Object System.Windows.Forms.Button
    $btn.Text = $text
    $btn.Location = New-Object System.Drawing.Point($x, $y)
    $btn.Size = New-Object System.Drawing.Size($w, $h)
    $btn.BackColor = $bgColor
    $btn.ForeColor = [System.Drawing.Color]::White
    $btn.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btn.FlatAppearance.BorderSize = 0
    $fitFont = Get-FitButtonFont $text $w
    if ($null -ne $fitFont) { $btn.Font = $fitFont }
    else { $btn.Font = New-Object System.Drawing.Font("Segoe UI", 12, [System.Drawing.FontStyle]::Bold) }
    $btn.Cursor = [System.Windows.Forms.Cursors]::Hand
    return $btn
}

# Font tombol menu "efektif": teks menu diukur; bila tidak muat di lebar tombol,
# font diturunkan bertahap (12 -> 7 pt) sampai tampil UTUH tanpa terpotong.
# Teks yang sudah muat tidak diubah. Aman bila pengukuran gagal (fallback 9 pt).
function Set-MenuButtonFont($btn) {
    $f = Get-FitButtonFont $btn.Text $btn.Width
    if ($null -ne $f) { $btn.Font = $f }
}

$btnClick = Create-ActionButton "KLIK SAYA!" 400 70 200 100 $ColorAccent
$btnClick.Add_Click({
    if ($null -eq $Global:GameState) { return }
    $lvl = [int]$Global:GameState.Sectors.Clicker.Level
    $buff = 1.0
    if ($null -ne $Global:GameState.Flags.PSObject.Properties['ClickBuffUntil']) {
        try { $until = [DateTime]::Parse($Global:GameState.Flags.ClickBuffUntil, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind); if ([DateTime]::UtcNow -lt $until) { $buff = [double]$Global:GameState.Flags.ClickBuffMult } } catch {}
    }
    if ($null -ne $Global:GameState.Flags.PSObject.Properties['StockBuffUntil']) {
        try { $until = [DateTime]::Parse($Global:GameState.Flags.StockBuffUntil, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind); if ([DateTime]::UtcNow -lt $until) { $buff *= [double]$Global:GameState.Flags.StockBuffMult } } catch {}
    }
    $gain = [Math]::Max(1.0, [double]$lvl) * $buff
    $Global:GameState.Player.Money += $gain
    Add-LedgerBuffered "Klik" $gain "agregat per menit"
    $Global:GameState.Player.Clicks += 1
    Update-AllUI
})
$tabMain.Controls.Add($btnClick)

$btnUpgrade = Create-ActionButton "Upgrade Clicker" 400 190 200 50 $ColorSuccess
$btnUpgrade.Add_Click({
    if (Get-Command Sync-ClickerTabIncome -ErrorAction SilentlyContinue) {
        Sync-ClickerTabIncome -NowUtc ([DateTime]::UtcNow) -IsMainTabSelected (Test-DashboardMainTabSelected)
    }
    $lvl = [int]$Global:GameState.Sectors.Clicker.Level
    $cost = Get-ClickerUpgradeCost -Level $lvl -Base (Get-Cfg 'ClickerUpgradeBase' 10.0) -Multiplier (Get-Cfg 'ClickerUpgradeMul' 1.15)
    if ($Global:GameState.Player.Money -ge $cost) {
        Add-PlayerMoney (-$cost) "UpgradeClicker" ("clicker ke level " + ($lvl + 1))
        $Global:GameState.Sectors.Clicker.Level += 1
        $Global:GameState.Sectors.Clicker.AutoRate = Get-ClickerAutoRate -Level $Global:GameState.Sectors.Clicker.Level -PerLevel (Get-Cfg 'ClickerAutoPerLvl' 0.2)
        if (Get-Command Sync-ClickerTabIncome -ErrorAction SilentlyContinue) {
            Sync-ClickerTabIncome -NowUtc ([DateTime]::UtcNow) -IsMainTabSelected (Test-DashboardMainTabSelected)
        }
        Update-AllUI
    } else {
        [System.Windows.Forms.MessageBox]::Show("Uang tidak cukup! Butuh Rp " + ("{0:N2}" -f $cost))
    }
})
$tabMain.Controls.Add($btnUpgrade)

$lblClickerConfig = New-Object System.Windows.Forms.Label
$lblClickerConfig.Location = New-Object System.Drawing.Point(400, 250)
$lblClickerConfig.Size = New-Object System.Drawing.Size(390, 55)
$lblClickerConfig.Font = New-Object System.Drawing.Font("Segoe UI", 9)
$lblClickerConfig.ForeColor = [System.Drawing.Color]::Gray
$tabMain.Controls.Add($lblClickerConfig)

# Tampilkan harga upgrade clicker di tombol (dari konfigurasi).
function Update-ClickerUI {
    if ($null -eq $Global:GameState) { return }
    $lvl = [int]$Global:GameState.Sectors.Clicker.Level
    $base = Get-Cfg 'ClickerUpgradeBase' 10.0
    $multiplier = Get-Cfg 'ClickerUpgradeMul' 1.15
    $perLevel = Get-Cfg 'ClickerAutoPerLvl' 0.2
    $cost = Get-ClickerUpgradeCost -Level $lvl -Base $base -Multiplier $multiplier
    $btnUpgrade.Text = "Upgrade Clicker`n(Rp {0:N0})" -f $cost
    $btnUpgrade.Enabled = ([double]$Global:GameState.Player.Money -ge $cost)
    $configInfo = Get-ClickerConfigDiagnostic -Base $base -Multiplier $multiplier -PerLevel $perLevel
    $lblClickerConfig.Text = $configInfo.Text
    if ($configInfo.IsOverride) { $lblClickerConfig.ForeColor = [System.Drawing.Color]::Orange }
    else { $lblClickerConfig.ForeColor = [System.Drawing.Color]::Gray }
}

# =====================================================================
# TAB 2: PASAR SAHAM
# =====================================================================
$tabStock = New-Object System.Windows.Forms.TabPage
$tabStock.Text = "  Pasar Saham  "
$tabStock.BackColor = $ColorPanel
$tabControl.TabPages.Add($tabStock)

$mainLayout = New-Object System.Windows.Forms.TableLayoutPanel
$mainLayout.Dock = [System.Windows.Forms.DockStyle]::Fill
$mainLayout.RowCount = 4
$mainLayout.ColumnCount = 1
$mainLayout.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, 210)))  # kartu saham (belum dibeli)
$mainLayout.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 40)))   # tabel saham (yang dimiliki)
$mainLayout.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, 50)))  # toolbar
$mainLayout.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 100)))  # grafik
$tabStock.Controls.Add($mainLayout)

$dgvStocks = New-Object System.Windows.Forms.DataGridView
$dgvStocks.Dock = [System.Windows.Forms.DockStyle]::Fill
$dgvStocks.BackgroundColor = $ColorPanel
$dgvStocks.BorderStyle = [System.Windows.Forms.BorderStyle]::None
$dgvStocks.RowHeadersVisible = $false
$dgvStocks.AllowUserToAddRows = $false
$dgvStocks.ReadOnly = $true
$dgvStocks.SelectionMode = [System.Windows.Forms.DataGridViewSelectionMode]::FullRowSelect
$dgvStocks.MultiSelect = $false
$dgvStocks.AutoSizeColumnsMode = [System.Windows.Forms.DataGridViewAutoSizeColumnsMode]::AllCells
$dgvStocks.Font = New-Object System.Drawing.Font("Segoe UI", 11)
$dgvStocks.ColumnHeadersDefaultCellStyle.BackColor = $ColorBg
$dgvStocks.ColumnHeadersDefaultCellStyle.ForeColor = $ColorAccent
$dgvStocks.ColumnHeadersDefaultCellStyle.Font = New-Object System.Drawing.Font("Segoe UI", 11, [System.Drawing.FontStyle]::Bold)
$dgvStocks.EnableHeadersVisualStyles = $false
$dgvStocks.DefaultCellStyle.BackColor = $ColorPanel
$dgvStocks.DefaultCellStyle.ForeColor = $ColorText
$dgvStocks.DefaultCellStyle.SelectionBackColor = [System.Drawing.Color]::FromArgb(0, 100, 200)
$dgvStocks.DefaultCellStyle.SelectionForeColor = [System.Drawing.Color]::White
$dgvStocks.AlternatingRowsDefaultCellStyle.BackColor = [System.Drawing.Color]::FromArgb(42, 42, 50)
$panelTable = New-Object System.Windows.Forms.Panel
$panelTable.Dock = [System.Windows.Forms.DockStyle]::Fill
$panelTable.BackColor = $ColorPanel
$mainLayout.Controls.Add($panelTable, 0, 1)

$panelTable.Controls.Add($dgvStocks)

$dgvStocks.Columns.Add("No", "No") | Out-Null
$dgvStocks.Columns.Add("Ticker", "Ticker") | Out-Null
$dgvStocks.Columns.Add("HargaBeli", "Harga Beli") | Out-Null
$dgvStocks.Columns.Add("HargaSkrg", "Harga Skrg") | Out-Null
$dgvStocks.Columns.Add("Dimiliki", "Dimiliki") | Out-Null
$dgvStocks.Columns.Add("NilaiSaham", "Nilai Saham") | Out-Null
$dgvStocks.Columns.Add("PL", "P/L (Rp)") | Out-Null
$dgvStocks.Columns.Add("Tren", "Tren") | Out-Null
$dgvStocks.Columns.Add("Sinyal", "Sinyal") | Out-Null

# =====================================================================
# KARTU SAHAM (yang BELUM dibeli) - saham yang sudah dimiliki tetap di tabel
# =====================================================================
$Global:StockCards = @{}
$Global:CardSelTicker = ""
$Global:CardChartTick = 0
$Global:CardAutoLast = $null
# Stagger redraw kartu: jangan gambar semua kartu dalam satu tick (burst 31 kartu = 1-3 dtk UI freeze)
$Global:CardStaggerPos = 0
$Global:CardStaggerDue = $true
# Saat dialog modal terbuka (mis. Preferensi), tick 1 dtk TETAP berjalan di message loop modal -
# flag ini melewati update UI berat agar dialog tetap bisa diklik.
$Global:UIDialogOpen = $false

$panelCards = New-Object System.Windows.Forms.Panel
$panelCards.Dock = [System.Windows.Forms.DockStyle]::Fill
$panelCards.BackColor = $ColorPanel
$mainLayout.Controls.Add($panelCards, 0, 0)

$flowCards = New-Object System.Windows.Forms.FlowLayoutPanel
$flowCards.Dock = [System.Windows.Forms.DockStyle]::Fill
$flowCards.AutoScroll = $true
$flowCards.BackColor = $ColorPanel
# Scroll horisontal: semua kartu dalam satu baris, overflow ke kanan -> scrollbar horisontal
$flowCards.FlowDirection = [System.Windows.Forms.FlowDirection]::LeftToRight
$flowCards.WrapContents = $false
$hScrollPad = New-Object System.Drawing.Size(10, 0)
$flowCards.AutoScrollMargin = $hScrollPad
$panelCards.Controls.Add($flowCards)

# Header panel kartu: judul + tombol layar penuh / pulihkan
$cardsHeader = New-Object System.Windows.Forms.Panel
$cardsHeader.Dock = [System.Windows.Forms.DockStyle]::Top
$cardsHeader.Height = 28
$cardsHeader.BackColor = $ColorBg
$panelCards.Controls.Add($cardsHeader)

$lblCardsTitle = New-Object System.Windows.Forms.Label
$lblCardsTitle.Text = "Kartu Saham (belum dibeli) - klik = pilih, klik kanan = menu beli"
$lblCardsTitle.Font = New-Object System.Drawing.Font("Segoe UI", 9, [System.Drawing.FontStyle]::Bold)
$lblCardsTitle.ForeColor = $ColorAccent
$lblCardsTitle.Location = New-Object System.Drawing.Point(8, 6)
$lblCardsTitle.AutoSize = $true
$cardsHeader.Controls.Add($lblCardsTitle)

$btnCardsMax = New-Object System.Windows.Forms.Button
$btnCardsMax.Text = "[ ] Layar Penuh"
$btnCardsMax.Dock = [System.Windows.Forms.DockStyle]::Right
$btnCardsMax.Width = 120
$btnCardsMax.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnCardsMax.FlatAppearance.BorderSize = 0
$btnCardsMax.BackColor = [System.Drawing.Color]::FromArgb(50, 50, 60)
$btnCardsMax.ForeColor = [System.Drawing.Color]::White
$btnCardsMax.Font = New-Object System.Drawing.Font("Segoe UI", 9, [System.Drawing.FontStyle]::Bold)
$btnCardsMax.Cursor = [System.Windows.Forms.Cursors]::Hand
$btnCardsMax.Add_Click({ Set-CardsMaximized (-not $Global:CardsMaximized) })

# Host sisi kanan header: countdown reload grafik kartu (di kiri tombol Layar Penuh)
# PENTING urutan Add di WinForms: kontrol yang ditambahkan PERTAMA di-layout TERAKHIR
# (mengambil sisa ruang). Jadi kontrol Dock Fill WAJIB di-add sebelum kontrol edge,
# bila tidak label Fill memenuhi seluruh host dan ujungnya tertutup tombol edge
# (teks "reload grafik dalam N dtk" tersembunyi di bawah tombol Layar Penuh).
$cntHost = New-Object System.Windows.Forms.Panel
$cntHost.Dock = [System.Windows.Forms.DockStyle]::Right
$cntHost.Width = 300
$cntHost.BackColor = $ColorBg
$cardsHeader.Controls.Add($cntHost)

$lblCardCountdown = New-Object System.Windows.Forms.Label
$lblCardCountdown.Text = ""
$lblCardCountdown.Font = New-Object System.Drawing.Font("Segoe UI", 9, [System.Drawing.FontStyle]::Bold)
$lblCardCountdown.ForeColor = [System.Drawing.Color]::Orange
$lblCardCountdown.TextAlign = [System.Drawing.ContentAlignment]::MiddleRight
$lblCardCountdown.Dock = [System.Windows.Forms.DockStyle]::Fill
$lblCardCountdown.Visible = $false
$cntHost.Controls.Add($lblCardCountdown)
$cntHost.Controls.Add($btnCardsMax)

$Global:CardsMaximized = $false
function Set-CardsMaximized([bool]$on) {
    try {
        if ($on) {
            # panel kartu memenuhi layar (tabel, toolbar, grafik disembunyikan)
            $mainLayout.RowStyles[0] = (New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 100))
            $mainLayout.RowStyles[1] = (New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, 0))
            $mainLayout.RowStyles[2] = (New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, 0))
            $mainLayout.RowStyles[3] = (New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, 0))
        } else {
            $mainLayout.RowStyles[0] = (New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, 210))
            $mainLayout.RowStyles[1] = (New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 40))
            $mainLayout.RowStyles[2] = (New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, 50))
            $mainLayout.RowStyles[3] = (New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 100))
        }
        $Global:CardsMaximized = $on
        if ($on) { $btnCardsMax.Text = "[x] Pulihkan" } else { $btnCardsMax.Text = "[ ] Layar Penuh" }
    } catch {
        Write-Host "[STOCK][ERROR] Set-CardsMaximized: $($_.Exception.Message)" -ForegroundColor Yellow
    }
}

# Menu klik kanan pada kartu: opsi beli muncul dekat kartu (menggantikan strip bawah).
# Tanpa styling kustom -> memakai tampilan bawaan Windows (seperti menu konteks VB).
$Global:menuCardBuy = New-Object System.Windows.Forms.ContextMenuStrip
foreach ($q in @(1, 10, 50, 100, 200, 400)) {
    $mi = $Global:menuCardBuy.Items.Add("Beli $q lembar")
    $mi.Tag = $q
    $mi.Add_Click({
        $tk = $Global:CardSelTicker
        if ($tk -eq "") { return }
        if (-not (Do-Buy ([int]$this.Tag) $tk)) {
            [System.Windows.Forms.MessageBox]::Show(("Uang tidak cukup untuk Beli {0} lembar {1}." -f $this.Tag, $tk))
        }
    })
}

$null = $Global:menuCardBuy.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
$Global:miSmart = $Global:menuCardBuy.Items.Add("Smart Trading")
$Global:miSmart.Tag = "SmartTrading"
$Global:miSmart.Add_Click({
    $tk = $Global:CardSelTicker
    if ($tk -eq "") { return }
    Invoke-SmartTrading $tk
})

# --- PENDING BUY (klik kanan kartu): beli saham yg masuk tabel dgn status DIAM ---
# Posisi PENDING BUY tidak dihitung ke total portofolio. Tanpa premium -> otomatis
# dihitung saat profit > Premium_WaitProfitPct (GRATIS). Dengan fitur [Menunggu Profit]
# (klik kanan baris PENDING BUY di tabel) -> dihitung + biaya Premium_WaitProfitFeePct
# % dari profit. Sekali pakai per saham.
$null = $Global:menuCardBuy.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
$hdrPB = $Global:menuCardBuy.Items.Add("Pending buy (diam sampai profit):")
$hdrPB.Enabled = $false
foreach ($q in @(1, 10, 50, 100)) {
    $mi = $Global:menuCardBuy.Items.Add("Pending buy $q lembar")
    $mi.Tag = @{ PB = $q }
    $mi.Add_Click({
        $tk = $Global:CardSelTicker
        if ($tk -eq "") { return }
        $q = [int]$this.Tag.PB
        if (Get-PremFlag ("PremPB_" + $tk)) {
            [System.Windows.Forms.MessageBox]::Show(("$tk sudah PENDING BUY (menunggu profit)."))
            return
        }
        if (-not (Do-Buy $q $tk)) {
            [System.Windows.Forms.MessageBox]::Show(("Uang tidak cukup untuk Pending buy {0} lembar {1}." -f $q, $tk))
            return
        }
        Set-PremFlag ("PremPB_" + $tk) $true
        [System.Windows.Forms.MessageBox]::Show(("{0}: {1} lembar masuk tabel dgn status PENDING BUY (diam, tidak dihitung).`nOtomatis dihitung saat profit > {2:F1}%.`nKlik kanan barisnya di tabel -> Premium -> [Menunggu Profit] utk fitur premium (biaya {3}% dari profit)." -f $tk, $q, [double](Get-Cfg 'Premium_WaitProfitPct' 1.0), [double](Get-Cfg 'Premium_WaitProfitFeePct' 10.77)))
    })
}

# Format rupiah: 1234567 -> "Rp 1.234.567" (manual, tidak tergantung culture).
# $murni = $true -> tanpa awalan "Rp" (mis. "1.234.567")
function Format-Rupiah([double]$amount, [bool]$murni = $false) {
    $s = [string][long][Math]::Round($amount, 0)
    $neg = $s.StartsWith("-")
    if ($neg) { $s = $s.Substring(1) }
    $out = ""
    while ($s.Length -gt 3) { $out = "." + $s.Substring($s.Length - 3) + $out; $s = $s.Substring(0, $s.Length - 3) }
    if ($neg) { return "-Rp $s$out" }
    if ($murni) { return "$s$out" }
    return "Rp $s$out"
}

# Cash profil yang aman dibaca: Money umumnya angka, tapi bila suatu saat tersimpan
# sebagai teks (round-trip data), cast [double] langsung bisa melempar exception ->
# handler menu mati dan label "(cash kurang)" lama tidak pernah diperbarui (stale).
function Get-PlayerMoney {
    try {
        $m = $null
        if ($null -ne $Global:GameState -and $null -ne $Global:GameState.PSObject.Properties['Player']) {
            $pp = $Global:GameState.Player.PSObject.Properties['Money']
            if ($null -ne $pp) { $m = $pp.Value }
        }
        if ($null -eq $m) { return 0.0 }
        if ($m -is [double] -or $m -is [int] -or $m -is [long] -or $m -is [single] -or $m -is [decimal]) { return [double]$m }
        $v = 0.0
        $sv = ([string]$m).Trim()
        if ($sv -ne "") {
            if ([double]::TryParse($sv, [System.Globalization.NumberStyles]::Any, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$v)) { return $v }
            if ([double]::TryParse($sv, [System.Globalization.NumberStyles]::Any, [System.Globalization.CultureInfo]::CurrentCulture, [ref]$v)) { return $v }
        }
    } catch {}
    return 0.0
}

# Total beli = harga x qty + fee bila saham pemain (rumus sama dengan Do-Buy)
function Get-StockBuyTotal($stock, [int]$qty) {
    $cost = $stock.Price * $qty
    $ipP = $stock.PSObject.Properties['IsPlayer']
    if ($null -ne $ipP -and $ipP.Value) {
        $cost = $cost + [Math]::Round($cost * ((Get-Cfg 'Saham_DividenPct' 5.0) / 100.0), 2)
    }
    return $cost
}

# Tanda proses sebelum menu beli/jual muncul (klik kanan kartu/tabel saham):
# cursor JAM PASIR (WaitCursor) selama persiapan ($work, mis. memanaskan cache harga).
# Tidak ada popup/DoEvents lagi: Form popup dulu mengganggu urutan pesan klik kanan
# sehingga menu konteks tabel (Beli lagi/Jual) tidak muncul. Kini cukup cursor saja.
function Show-StockMenuLoading([scriptblock]$work) {
    try {
        [System.Windows.Forms.Cursor]::Current = [System.Windows.Forms.Cursors]::WaitCursor
        try { $form.Cursor = [System.Windows.Forms.Cursors]::WaitCursor } catch { }
        if ($null -ne $work) { & $work }
    } catch { }
    try { [System.Windows.Forms.Cursor]::Current = [System.Windows.Forms.Cursors]::Default } catch { }
    try { $form.Cursor = [System.Windows.Forms.Cursors]::Default } catch { }
}

# ===== MOMENTUM SAHAM (Beli Naik / Jual Turun) =====
# Harga satu titik history (dukung {C}, {Price}, atau angka polos)
function Get-HistPricePt($pt) {
    if ($null -eq $pt) { return 0.0 }
    if ($pt -is [double] -or $pt -is [int] -or $pt -is [decimal]) { return [double]$pt }
    $cValue = Get-EntryField $pt 'C'
    if ($null -ne $cValue) { return [double]$cValue }
    $priceValue = Get-EntryField $pt 'Price'
    if ($null -ne $priceValue) { return [double]$priceValue }
    return 0.0
}

# Saham yang NAIK/TURUN TERUS-MENERUS selama jendela detik terakhir
# (config Saham_MomentumDetik, default 30). Memakai field Time tiap titik history;
# butuh >= 2 titik dalam jendela. Naik = tiap pasangan berurutan pCur > pPrev.
function Get-MomentumStocks([bool]$rising) {
    $result = @()
    try {
        $win = [int](Get-Cfg 'Saham_MomentumDetik' 30.0)
        if ($win -lt 2) { $win = 2 }
        $cutoff = [DateTime]::Now.AddSeconds(-$win).AddSeconds(-2)
        foreach ($s in (Load-StocksData)) {
            $histPts = @(Get-HistoryFor $s -Force)
            if ($histPts.Count -eq 0) { continue }
            # hemat: data per-menit - 90 titik terakhir jauh melebihi window detik
            if ($histPts.Count -gt 90) { $histPts = @($histPts[($histPts.Count - 90)..($histPts.Count - 1)]) }
            $pts = @()
            foreach ($pt in $histPts) {
                $t = $null
                try {
                    $tP = $pt.PSObject.Properties['Time']
                    if ($null -ne $tP -and $null -ne $tP.Value) {
                        $t = [DateTime]::Parse([string]$tP.Value, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind).ToLocalTime()
                    }
                } catch { $t = $null }
                if ($null -ne $t -and $t -ge $cutoff) { $pts += ,@($t, (Get-HistPricePt $pt)) }
            }
            if ($pts.Count -lt 2) { continue }
            $ok = $true
            for ($i = 1; $i -lt $pts.Count; $i++) {
                $pp = [double]$pts[$i-1][1]; $pc = [double]$pts[$i][1]
                if ($pp -le 0 -or $pc -le 0) { $ok = $false; break }
                if ($rising) { if ($pc -le $pp) { $ok = $false; break } }
                else { if ($pc -ge $pp) { $ok = $false; break } }
            }
            if ($ok) { $result += $s }
        }
    } catch { }
    return $result
}

# Beli $qty lembar dari SETIAP saham yang naik terus N detik terakhir
function Buy-MomentumStocks([int]$qty) {
    $list = @(Get-MomentumStocks $true)
    if ($list.Count -eq 0) {
        [System.Windows.Forms.MessageBox]::Show(("Tidak ada saham yang naik terus-menerus {0} detik terakhir." -f [int](Get-Cfg 'Saham_MomentumDetik' 30.0)))
        return
    }
    $bought = @(); $failed = @()
    foreach ($s in $list) {
        if (Do-Buy $qty ([string]$s.Ticker)) { $bought += [string]$s.Ticker } else { $failed += [string]$s.Ticker }
    }
    $msg = "Dibeli $qty lembar: " + $(if ($bought.Count -gt 0) { $bought -join ", " } else { "-" })
    if ($failed.Count -gt 0) { $msg += [Environment]::NewLine + "Gagal (cash kurang): " + ($failed -join ", ") }
    Update-AllUI
    [System.Windows.Forms.MessageBox]::Show($msg)
}

# Jual SEMUA lembar dari saham terbeli yang turun terus N detik terakhir
function Sell-MomentumAll {
    $falling = @()
    foreach ($s in @(Get-MomentumStocks $false)) { $falling += [string]$s.Ticker }
    $owned = @()
    if ($null -ne $Global:GameState.PSObject.Properties['Portfolio']) {
        foreach ($tk in @($Global:GameState.Portfolio.PSObject.Properties | ForEach-Object { $_.Name })) {
            $port = $Global:GameState.Portfolio.$tk
            if ($port.Shares -gt 0 -and $falling -contains [string]$tk) { $owned += [string]$tk }
        }
    }
    if ($owned.Count -eq 0) {
        [System.Windows.Forms.MessageBox]::Show(("Tidak ada saham terbeli yang turun terus-menerus {0} detik terakhir." -f [int](Get-Cfg 'Saham_MomentumDetik' 30.0)))
        return
    }
    $rows = @()
    foreach ($tk in $owned) {
        $port = $Global:GameState.Portfolio.$tk
        $rows += ("{0} ({1} lembar)" -f $tk, [int]$port.Shares)
    }
    $dr = [System.Windows.Forms.MessageBox]::Show(("Jual SEMUA lembar dari:" + [Environment]::NewLine + ($rows -join ", ") + "?"), "Konfirmasi Jual", [System.Windows.Forms.MessageBoxButtons]::YesNo)
    if ($dr -ne [System.Windows.Forms.DialogResult]::Yes) { return }
    $stocks = Load-StocksData
    $totalEarn = 0.0
    foreach ($tk in $owned) {
        $port = $Global:GameState.Portfolio.$tk
        $s = $stocks | Where-Object { $_.Ticker -eq $tk } | Select-Object -First 1
        if (-not $s) { continue }
        $earn = $s.Price * $port.Shares
        Add-PlayerMoney $earn "JualSaham" ("JUAL TURUN $([int]$port.Shares) lembar $tk")
        Send-TradeLog (@{ Ticker = [string]$tk; Side = "JUAL"; Qty = [double]$port.Shares; Price = [double]$s.Price; Trader = [string]$Global:ActiveProfileName }) | Out-Null
        $totalEarn += $earn
        $port.Shares = 0; $port.AvgPrice = 0
    }
    Update-AllUI
    [System.Windows.Forms.MessageBox]::Show("Total didapat: Rp " + ("{0:N2}" -f $totalEarn))
}

# Menu pilih qty utk tombol Beli Naik (1~400): dipakai ke SEMUA saham yang lolos scan.
# Tampilan bawaan Windows (tanpa styling kustom).
$Global:menuBuyMomentum = New-Object System.Windows.Forms.ContextMenuStrip
$hdrM = $Global:menuBuyMomentum.Items.Add("Saham naik terus:")
$hdrM.Enabled = $false
$Global:hdrMomentum = $hdrM
foreach ($q in @(1, 10, 50, 100, 200, 400)) {
    $miM = $Global:menuBuyMomentum.Items.Add("Beli {0} lembar (semua saham naik)" -f $q)
    $miM.Tag = $q
    $miM.Add_Click({
        Buy-MomentumStocks ([int]$this.Tag)
    })
}

# ===== BUKU BESAR (ledger SQLite, skema v3) =====
# Semua perubahan uang dicatat: Add-PlayerMoney = mutasi Money + catat ledger sekaligus.
# Arus frekuensi tinggi (klik, auto-klik, sewa per detik) dibuffer lalu ditulis agregat tiap 60 dtk.
function Add-PlayerMoney([double]$delta, [string]$category, [string]$detail) {
    if ($delta -eq 0) { return }
    $Global:GameState.Player.Money += $delta
    $dir = "MASUK"
    if ($delta -lt 0) { $dir = "KELUAR" }
    try { Add-LedgerEntry -Category $category -Direction $dir -Amount ([Math]::Abs($delta)) -Detail $detail -Profile $Global:ActiveProfileName } catch { }
}

# ===== FITUR PREMIUM SAHAM (config: Premium_*) =====
# RALAT 2: biaya = PERSEN dari PROFIT (bukan nominal tetap); aktivasi via tombol
# [Fitur Premium] (dialog) atau klik kanan item di tabel saham terbeli.
# State per-ticker disimpan di GameState.Flags (ikut file save profil):
#   PremSL_<TICKER> = 1 -> stop loss aktif (sekali pakai)
#   PremWP_<TICKER> = 1 -> menunggu profit (posisi pending, tidak dihitung)
function Get-PremFlag([string]$key) {
    try {
        if ($null -eq $Global:GameState -or $null -eq $Global:GameState.PSObject.Properties['Flags']) { return $false }
        $p = $Global:GameState.Flags.PSObject.Properties[$key]
        if ($null -eq $p) { return $false }
        return (([string]$p.Value) -eq "1")
    } catch { return $false }
}
function Set-PremFlag([string]$key, [bool]$on) {
    try {
        $fl = $Global:GameState.Flags
        if ($null -eq $fl) { return }
        $fl | Add-Member -MemberType NoteProperty -Name $key -Value ([int]([bool]$on)) -Force
    } catch { }
}

function Get-FlagValue([string]$key, $default = $null) {
    try {
        if ($null -eq $Global:GameState -or $null -eq $Global:GameState.PSObject.Properties['Flags']) { return $default }
        $p = $Global:GameState.Flags.PSObject.Properties[$key]
        if ($null -eq $p) { return $default }
        return $p.Value
    } catch { return $default }
}
function Set-FlagValue([string]$key, $value) {
    try {
        $fl = $Global:GameState.Flags
        if ($null -eq $fl) { return }
        $fl | Add-Member -MemberType NoteProperty -Name $key -Value $value -Force
    } catch { }
}

# Profit puncak (Rp) & harga puncak per ticker selama Stop Loss aktif.
# Biaya = Premium_StopLossFeePct % dari profit puncak; pemicu = turun > Premium_StopLossDropPct dari harga puncak.
$Global:PremSLPeak = @{}
$Global:PremSLPeakPx = @{}

# Mesin premium: dipanggil tiap tick Update-AllUI (~1 detik).
# State (GameState.Flags, ikut save profil):
#   PremSL_<TICKER> = 1 -> stop loss aktif (sekali pakai)
#   PremPB_<TICKER> = 1 -> PENDING BUY: posisi diam, tidak dihitung ke total
#   PremWP_<TICKER> = 1 -> menunggu profit utk posisi PENDING BUY (premium, sekali pakai)
# Perilaku PENDING BUY: tanpa PremWP -> otomatis dihitung saat profit > Premium_WaitProfitPct
# (GRATIS); dengan PremWP -> dihitung + biaya Premium_WaitProfitFeePct % dari profit.
# Log event game NON-BLOCKING (pengganti MessageBox modal untuk alert otomatis).
# MessageBox modal mengunci UI thread sampai user menekan OK - saat event otomatis
# (STOP LOSS dsb.) terjadi saat user tidak di depan keyboard, game membeku bermenit-menit
# (tercatat di perf_gui.log: satu tick 979 dtk). Di sini baris masuk ke tab "Log"
# (monitor, auto-scroll) dan console; tidak pernah memblokir.
function Write-GameEventLog([string]$Message) {
    try {
        $line = ("[{0:HH:mm:ss}] {1}" -f [DateTime]::Now, $Message)
        if ($null -eq $script:GameEventLines) { $script:GameEventLines = New-Object System.Collections.Generic.List[string] }
        $script:GameEventLines.Add($line)
        while ($script:GameEventLines.Count -gt 1000) { $script:GameEventLines.RemoveAt(0) }
        $tb = $script:txtGameLog
        if ($null -ne $tb -and -not $tb.IsDisposed) {
            $tb.AppendText($line + [Environment]::NewLine)
            if ($tb.Lines.Length -gt 1200) { $tb.Text = ($script:GameEventLines -join [Environment]::NewLine) + [Environment]::NewLine }
            $tb.SelectionStart = $tb.TextLength
            $tb.ScrollToCaret()
        }
        Write-Host $line
    } catch { }
}

# Perilaku STOP LOSS (RALAT 3 - trailing): saat profit berlangsung lalu grafik turun
# > Premium_StopLossDropPct % dari harga puncak -> jual SEMUA; biaya =
# Premium_StopLossFeePct % dari profit puncak selama fitur aktif (tak pernah profit -> tidak pernah terpicu).
function Update-PremiumStocks($stocks) {
    if ($null -eq $Global:GameState) { return }
    if ($null -eq $Global:PremSLPeak) { $Global:PremSLPeak = @{} }
    if ($null -eq $Global:PremSLPeakPx) { $Global:PremSLPeakPx = @{} }
    $slSet = @{}; $pbSet = @{}; $wpSet = @{}
    try {
        $fl = $Global:GameState.Flags
        if ($null -ne $fl) {
            foreach ($p in $fl.PSObject.Properties) {
                if (([string]$p.Value) -ne "1") { continue }
                if ($p.Name.StartsWith("PremSL_")) { $slSet[$p.Name.Substring(7)] = $true }
                elseif ($p.Name.StartsWith("PremPB_")) { $pbSet[$p.Name.Substring(7)] = $true }
                elseif ($p.Name.StartsWith("PremWP_")) { $wpSet[$p.Name.Substring(7)] = $true }
            }
        }
    } catch { }
    if ($slSet.Count -eq 0 -and $pbSet.Count -eq 0 -and $wpSet.Count -eq 0) { return }
    $slDropPct = [double](Get-Cfg 'Premium_StopLossDropPct' 1.0)
    $wpProfitPct = [double](Get-Cfg 'Premium_WaitProfitPct' 1.0)
    $slFeePct = [double](Get-Cfg 'Premium_StopLossFeePct' 10.55)
    $wpFeePct = [double](Get-Cfg 'Premium_WaitProfitFeePct' 10.77)
    foreach ($s in @($stocks)) {
        $tk = [string]$s.Ticker
        $isSL = $slSet.ContainsKey($tk); $isPB = $pbSet.ContainsKey($tk); $isWP = $wpSet.ContainsKey($tk)
        if (-not $isSL -and -not $isPB -and -not $isWP) { continue }
        $shares = 0; $avg = 0.0
        try {
            if ($null -ne $Global:GameState.PSObject.Properties['Portfolio']) {
                $pp = $Global:GameState.Portfolio.PSObject.Properties[$tk]
                if ($null -ne $pp) { $shares = [int]$pp.Value.Shares; $avg = [double]$pp.Value.AvgPrice }
            }
        } catch { }
        if ($shares -lt 1 -or $avg -le 0) {
            # posisi tidak ada / harga beli nol -> fitur tidak jadi terpakai, matikan tanpa biaya
            if ($isSL) { Set-PremFlag ("PremSL_" + $tk) $false; try { $Global:PremSLPeak.Remove($tk) } catch { }; try { $Global:PremSLPeakPx.Remove($tk) } catch { } }
            if ($isPB) { Set-PremFlag ("PremPB_" + $tk) $false }
            if ($isWP) { Set-PremFlag ("PremWP_" + $tk) $false }
            continue
        }
        $pct = (([double]$s.Price - $avg) / $avg) * 100.0
        $profit = ([double]$s.Price - $avg) * $shares
        # ---------- STOP LOSS: catat profit & harga puncak selama fitur aktif ----------
        if ($isSL) {
            $peakNow = 0.0
            try { if ($Global:PremSLPeak.ContainsKey($tk)) { $peakNow = [double]$Global:PremSLPeak[$tk] } } catch { }
            if ($profit -gt $peakNow) {
                $Global:PremSLPeak[$tk] = $profit
                $Global:PremSLPeakPx[$tk] = [double]$s.Price
            }
        }
        # ---------- STOP LOSS (RALAT 3 - trailing): profit berlangsung lalu grafik
        # turun > Premium_StopLossDropPct % dari harga puncak -> jual SEMUA ----------
        if ($isSL) {
            $peakPx = 0.0
            try { if ($Global:PremSLPeakPx.ContainsKey($tk)) { $peakPx = [double]$Global:PremSLPeakPx[$tk] } } catch { }
            $peakPr = 0.0
            try { if ($Global:PremSLPeak.ContainsKey($tk)) { $peakPr = [double]$Global:PremSLPeak[$tk] } } catch { }
            $dropPct = 0.0
            if ($peakPx -gt 0) { $dropPct = (($peakPx - [double]$s.Price) / $peakPx) * 100.0 }
            if ($peakPr -gt 0 -and $dropPct -ge $slDropPct) {
                Set-PremFlag ("PremSL_" + $tk) $false
                try { $Global:PremSLPeak.Remove($tk) } catch { }
                try { $Global:PremSLPeakPx.Remove($tk) } catch { }
                $prevTk = $Global:SelectedTicker
                $Global:SelectedTicker = $tk
                try { Do-Sell 0 } finally { $Global:SelectedTicker = $prevTk }
                $slFee = $peakPr * ($slFeePct / 100.0)
                if ($slFee -gt 0) {
                    Add-PlayerMoney (-1.0 * $slFee) "PremStopLoss" ("Stop loss terpakai: $tk auto-jual semua")
                    try { Write-GameEventLog (("STOP LOSS {0}: Profit berlangsung lalu grafik turun {1:F2}% dari puncak {2} (melewati batas {3:F1}%) -> SEMUA lembar langsung dijual. Profit puncak {4} -> biaya premium {5}% = {6} dibayar." -f $tk, $dropPct, (Format-Rupiah $peakPx), $slDropPct, (Format-Rupiah $peakPr), $slFeePct, (Format-Rupiah $slFee))) } catch { }
                } else {
                    try { Write-GameEventLog (("STOP LOSS {0}: Profit berlangsung lalu grafik turun {1:F2}% dari puncak {2} (melewati batas {3:F1}%) -> SEMUA lembar langsung dijual. Biaya premium GRATIS." -f $tk, $dropPct, (Format-Rupiah $peakPx), $slDropPct)) } catch { }
                }
            }
        }
        # ---------- PENDING BUY: profit > target -> posisi DIHITUNG ----------
        if ($isPB -and $pct -ge $wpProfitPct) {
            $wpFee = 0.0
            if ($isWP) { $wpFee = $profit * ($wpFeePct / 100.0) }
            if ($wpFee -le 0.0 -or (Get-PlayerMoney) -ge $wpFee) {
                Set-PremFlag ("PremPB_" + $tk) $false
                if ($isWP) { Set-PremFlag ("PremWP_" + $tk) $false }
                if ($wpFee -gt 0) {
                    Add-PlayerMoney (-1.0 * $wpFee) "PremWaitProfit" ("Menunggu profit selesai: $tk resmi dihitung")
                    try { Write-GameEventLog (("PENDING BUY {0}: Profit {1:F2}% (melewati target {2:F1}%) -> kini DIHITUNG normal. Profit {3} -> biaya premium {4}% = {5} dibayar." -f $tk, $pct, $wpProfitPct, (Format-Rupiah $profit), $wpFeePct, (Format-Rupiah $wpFee))) } catch { }
                } else {
                    try { Write-GameEventLog (("PENDING BUY {0}: Profit {1:F2}% (melewati target {2:F1}%) -> kini DIHITUNG normal (tanpa biaya)." -f $tk, $pct, $wpProfitPct)) } catch { }
                }
            }
        }
        # ---------- PremWP tanpa PENDING BUY (kompatibilitas state profil lama) ----------
        elseif ($isWP -and $pct -ge $wpProfitPct) {
            $wpFee = $profit * ($wpFeePct / 100.0)
            if ((Get-PlayerMoney) -ge $wpFee) {
                Set-PremFlag ("PremWP_" + $tk) $false
                Add-PlayerMoney (-1.0 * $wpFee) "PremWaitProfit" ("Menunggu profit selesai: $tk resmi dihitung")
                try { Write-GameEventLog (("MENUNGGU PROFIT {0}: Profit {1:F2}% (melewati target {2:F1}%) -> kini DIHITUNG normal. Profit {3} -> biaya premium {4}% = {5} dibayar." -f $tk, $pct, $wpProfitPct, (Format-Rupiah $profit), $wpFeePct, (Format-Rupiah $wpFee))) } catch { }
            }
        }
    }
}

function Convert-SmartTradingUtc([string]$value) {
    $parsed = [DateTimeOffset]::Parse($value, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::AssumeUniversal)
    return $parsed.UtcDateTime
}

function Get-SmartTradingAvailability {
    $maxUses = [int](Get-Cfg 'SmartTradingMaxUses' 10)
    if ($maxUses -lt 1) { $maxUses = 1 }
    $uses = [int](Get-FlagValue 'SmartUses' $maxUses)
    $cooldownUntil = Get-FlagValue 'SmartCooldownUntil' $null
    $cooldownStarted = Get-FlagValue 'SmartCooldownStartedUtc' $null
    $onCooldown = $false
    $remainingSec = 0.0
    if ($null -ne $cooldownUntil -or $null -ne $cooldownStarted) {
        try {
            $cooldownSec = [double](Get-Cfg 'SmartTradingCooldownSec' 3600.0)
            if ([double]::IsNaN($cooldownSec) -or $cooldownSec -le 0) { $cooldownSec = 3600.0 }
            if ($null -ne $cooldownStarted) {
                $started = Convert-SmartTradingUtc ([string]$cooldownStarted)
                $until = $started.AddSeconds($cooldownSec)
                $cooldownUntil = $until.ToString("o")
                Set-FlagValue 'SmartCooldownUntil' $cooldownUntil
            } else {
                $until = Convert-SmartTradingUtc ([string]$cooldownUntil)
            }
            $onCooldown = [DateTime]::UtcNow -lt $until
            if ($onCooldown) {
                $remainingSec = [Math]::Max(0.0, ($until - [DateTime]::UtcNow).TotalSeconds)
            } else {
                Set-FlagValue 'SmartUses' $maxUses
                Set-FlagValue 'SmartCooldownUntil' $null
                Set-FlagValue 'SmartCooldownStartedUtc' $null
                $uses = $maxUses
                $cooldownUntil = $null
                $cooldownStarted = $null
            }
        } catch {
            Set-FlagValue 'SmartCooldownUntil' $null
            Set-FlagValue 'SmartCooldownStartedUtc' $null
            $cooldownUntil = $null
            $cooldownStarted = $null
            $onCooldown = $false
            $remainingSec = 0.0
            if ($uses -le 0) {
                Set-FlagValue 'SmartUses' $maxUses
                $uses = $maxUses
            }
        }
    }
    if ($uses -le 0 -and $null -eq $cooldownUntil -and $null -eq $cooldownStarted) {
        Set-FlagValue 'SmartUses' $maxUses
        $uses = $maxUses
    }
    return @{ Uses = $uses; MaxUses = $maxUses; CooldownUntil = $cooldownUntil; OnCooldown = $onCooldown; RemainingSec = $remainingSec }
}

function Invoke-SmartTrading([string]$ticker) {
    if ($ticker -eq "") { return }
    $stocks = Load-StocksData
    $stock = $stocks | Where-Object { $_.Ticker -eq $ticker } | Select-Object -First 1
    if (-not $stock) { return }
    $avail = Get-SmartTradingAvailability
    if ($avail.Uses -le 0 -or $avail.OnCooldown) {
        [System.Windows.Forms.MessageBox]::Show("Smart Trading sedang cooldown atau habis penggunaan.")
        return
    }
    $maxUses = $avail.MaxUses
    $uses = $avail.Uses
    if ($null -ne (Get-FlagValue ("PremST_" + $ticker) $null)) {
        [System.Windows.Forms.MessageBox]::Show("Smart Trading sudah aktif untuk $ticker.")
        return
    }
    $harga = [double](Get-Cfg 'SmartTradingPrice' 50000.0)
    $qty = Get-SmartTradingDefaultQty
    $step = [double](Get-Cfg 'SmartTradingPriceStep' 5000.0)
    $totalCost = $harga + ($qty - 1) * $step
    if ((Get-PlayerMoney) -lt $totalCost) {
        [System.Windows.Forms.MessageBox]::Show("Cash tidak cukup untuk Smart Trading.")
        return
    }
    Add-PlayerMoney (-$totalCost) "SmartTrading" ("smart trading $ticker $qty lembar - total Rp $totalCost")
    if ($null -eq $Global:GameState.PSObject.Properties['Portfolio']) {
        $Global:GameState | Add-Member -MemberType NoteProperty -Name "Portfolio" -Value (New-Object PSObject)
    }
    if ($null -eq $Global:GameState.Portfolio.PSObject.Properties[$ticker]) {
        $Global:GameState.Portfolio | Add-Member -MemberType NoteProperty -Name $ticker -Value ([PSCustomObject]@{ Shares = 0; AvgPrice = 0.0 })
    }
    $port = $Global:GameState.Portfolio.$ticker
    $oldTotal = $port.AvgPrice * $port.Shares
    $port.Shares += $qty
    $port.AvgPrice = ($oldTotal + ([double]$stock.Price * $qty)) / $port.Shares
    Set-FlagValue ("PremST_" + $ticker) "Pending"
    Set-FlagValue ("PremSTBuy_" + $ticker) ([double]$stock.Price)
    Set-FlagValue ("PremSTPeak_" + $ticker) ([double]$stock.Price)
    $newUses = $uses - 1
    Set-FlagValue 'SmartUses' $newUses
    if ($newUses -le 0) {
        $cooldownSec = [double](Get-Cfg 'SmartTradingCooldownSec' 3600.0)
        if ([double]::IsNaN($cooldownSec) -or $cooldownSec -le 0) { $cooldownSec = 3600.0 }
        $started = [DateTime]::UtcNow
        $until = $started.AddSeconds($cooldownSec)
        Set-FlagValue 'SmartCooldownStartedUtc' $started.ToString("o")
        Set-FlagValue 'SmartCooldownUntil' $until.ToString("o")
    }
    Update-AllUI
    [System.Windows.Forms.MessageBox]::Show("Smart Trading aktif untuk $ticker ($qty lembar, total Rp $totalCost). Sisa penggunaan: $newUses.")
}

function Update-SmartTrading($stocks) {
    if ($null -eq $Global:GameState) { return }
    $riseTrig = [double](Get-Cfg 'SmartTradingRiseTrigger' 1.0)
    $dropTrig = [double](Get-Cfg 'SmartTradingDropTrigger' 1.0)
    foreach ($s in @($stocks)) {
        $tk = [string]$s.Ticker
        $status = Get-FlagValue ("PremST_" + $tk) $null
        if ($null -eq $status) { continue }
        $buyPrice = [double](Get-FlagValue ("PremSTBuy_" + $tk) 0.0)
        $peakPrice = [double](Get-FlagValue ("PremSTPeak_" + $tk) 0.0)
        $currentPrice = [double]$s.Price
        if ($status -eq "Pending") {
            if ($currentPrice -ge $buyPrice + $riseTrig) {
                Set-FlagValue ("PremST_" + $tk) "Running"
                Set-FlagValue ("PremSTPeak_" + $tk) $currentPrice
            }
        } elseif ($status -eq "Running") {
            if ($currentPrice -gt $peakPrice) {
                Set-FlagValue ("PremSTPeak_" + $tk) $currentPrice
                $peakPrice = $currentPrice
            }
            if ($currentPrice -le $peakPrice - $dropTrig) {
                Set-FlagValue ("PremST_" + $tk) $null
                Set-FlagValue ("PremSTBuy_" + $tk) $null
                Set-FlagValue ("PremSTPeak_" + $tk) $null
                $prevTk = $Global:SelectedTicker
                $Global:SelectedTicker = $tk
                try { Do-Sell 0 } finally { $Global:SelectedTicker = $prevTk }
                Write-GameEventLog ("Smart Trading {0}: grafik turun Rp {1} dari puncak -> semua lembar dijual." -f $tk, $dropTrig)
            }
        }
    }
}

$Global:LedgerAccum = @{}
$Global:LedgerAccumDetail = @{}
$Global:LedgerLastFlushUtc = [DateTime]::UtcNow
function Add-LedgerBuffered([string]$category, [double]$delta, [string]$detail) {
    if ($delta -eq 0) { return }
    if ($Global:LedgerAccum.ContainsKey($category)) { $Global:LedgerAccum[$category] += $delta }
    else { $Global:LedgerAccum[$category] = $delta; $Global:LedgerAccumDetail[$category] = $detail }
}
function Flush-LedgerBuffers {
    try {
        foreach ($k in @($Global:LedgerAccum.Keys)) {
            $v = [double]$Global:LedgerAccum[$k]
            if ([Math]::Abs($v) -ge 0.01) {
                $dir = "MASUK"
                if ($v -lt 0) { $dir = "KELUAR" }
                Add-LedgerEntry -Category $k -Direction $dir -Amount ([Math]::Abs($v)) -Detail ([string]$Global:LedgerAccumDetail[$k]) -Profile $Global:ActiveProfileName
            }
            $null = $Global:LedgerAccum.Remove($k)
        }
    } catch { }
    $Global:LedgerLastFlushUtc = [DateTime]::UtcNow
}

# Saat menu kartu dibuka: perbarui nominal Rp sesuai harga terkini
$Global:menuCardBuy.Add_Opening({
    param($sender, $e)
    # Sinkron isi menu dengan kartu yang diklik: SourceControl = kontrol tempat menu dibuka
    # (di-set oleh menuCardBuy.Show($sender, $e.Location)). Tanpa ini, CardSelTicker bisa
    # basi dari pembukaan sebelumnya -> menu menampilkan ticker/harga kartu yang salah.
    $tk = $Global:CardSelTicker
    try {
        $src = $sender.SourceControl
        if ($null -ne $src -and $null -ne $src.Tag -and ([string]$src.Tag) -ne "") {
            $tk = [string]$src.Tag
            $Global:CardSelTicker = $tk
        }
    } catch { }
    if ($tk -eq "") { $e.Cancel = $true; return }
    $stock = Load-StocksData | Where-Object { $_.Ticker -eq $tk } | Select-Object -First 1
    if (-not $stock) { $e.Cancel = $true; return }
    $money = Get-PlayerMoney
    foreach ($mi in $Global:menuCardBuy.Items) {
        if ($mi.Tag -isnot [int]) { continue }
        try {
            $total = Get-StockBuyTotal $stock ([int]$mi.Tag)
            if ($money -lt $total) {
                # Cash tidak cukup -> label merah + tanda "(cash kurang)"
                $mi.ForeColor = $ColorDanger
                $mi.Text = ("Beli {0} lembar {1} - {2} (cash kurang)" -f [int]$mi.Tag, $tk, (Format-Rupiah $total))
            } else {
                $mi.ForeColor = [System.Windows.Forms.SystemColors]::ControlText
                $mi.Text = ("Beli {0} lembar {1} - {2}" -f [int]$mi.Tag, $tk, (Format-Rupiah $total))
            }
        } catch {
            # Gagal hitung item ini -> label NETRAL (tanpa "(cash kurang)") supaya
            # label kurang dari pembukaan menu sebelumnya tidak ikut stale.
            try {
                $mi.ForeColor = [System.Windows.Forms.SystemColors]::ControlText
                $mi.Text = ("Beli {0} lembar" -f [int]$mi.Tag)
            } catch { }
        }
    }
    # Update Smart Trading menu item
    if ($null -ne $Global:miSmart) {
        $avail = Get-SmartTradingAvailability
        if ($avail.Uses -le 0 -or $avail.OnCooldown) {
            $Global:miSmart.Enabled = $false
            $Global:miSmart.Text = "Smart Trading (habis/cooldown)"
        } else {
            $Global:miSmart.Enabled = $true
            $Global:miSmart.Text = ("Smart Trading (sisa {0}/{1})" -f $avail.Uses, $avail.MaxUses)
        }
    }
})

# ===== Menu klik kanan tabel saham terbeli: Beli lagi / Jual =====
# Tanpa styling kustom -> tampilan bawaan Windows. Header memuat nama ticker + jumlah
# lembar yang dimiliki, agar tidak tertukar dengan pilihan qty "Beli +N lembar".
$Global:OwnedMenuTicker = ""
$Global:menuOwned = New-Object System.Windows.Forms.ContextMenuStrip
$hdrBeli = $Global:menuOwned.Items.Add("Beli lagi:")
$hdrBeli.Enabled = $false
$Global:hdrOwnedBeli = $hdrBeli
foreach ($q in @(1, 50, 100, 200, 400)) {
    $mi = $Global:menuOwned.Items.Add("Beli +$q lembar")
    $mi.Tag = @{ Side = "B"; Qty = $q }
    $mi.Add_Click({
        $tk = $Global:OwnedMenuTicker
        if ($tk -eq "") { return }
        $t = $this.Tag
        if (-not (Do-Buy ([int]$t.Qty) $tk)) {
            [System.Windows.Forms.MessageBox]::Show(("Uang tidak cukup untuk Beli {0} lembar {1}." -f $t.Qty, $tk))
        }
    })
}
$null = $Global:menuOwned.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
$hdrJual = $Global:menuOwned.Items.Add("Jual:")
$hdrJual.Enabled = $false
$Global:hdrOwnedJual = $hdrJual
$miSell1 = $Global:menuOwned.Items.Add("Jual 1 lembar")
$miSell1.Tag = @{ Side = "Q"; Qty = 1 }
$miSellH = $Global:menuOwned.Items.Add("Jual 50%")
$miSellH.Tag = @{ Side = "H" }
$miSellA = $Global:menuOwned.Items.Add("Jual semua")
$miSellA.Tag = @{ Side = "A" }
foreach ($mi in @($miSell1, $miSellH, $miSellA)) {
    $mi.Add_Click({
        $tk = $Global:OwnedMenuTicker
        if ($tk -eq "") { return }
        $t = $this.Tag
        if ($t.Side -eq "H") {
            # 50%: hitung eksplisit, jangan sampai jatuh ke "jual semua"
            $half = 0
            if ($null -ne $Global:GameState.PSObject.Properties['Portfolio']) {
                $pp = $Global:GameState.Portfolio.PSObject.Properties[$tk]
                if ($null -ne $pp) { $half = [Math]::Floor($pp.Value.Shares / 2) }
            }
            if ($half -lt 1) {
                [System.Windows.Forms.MessageBox]::Show(("Tidak bisa jual 50% {0}: lembar kurang dari 2." -f $tk))
                return
            }
            $prev = $Global:SelectedTicker
            $Global:SelectedTicker = $tk
            try { Do-Sell $half } finally { $Global:SelectedTicker = $prev }
        } else {
            # Side Q = 1 lembar; Side A = semua (Do-Sell 0)
            $prev = $Global:SelectedTicker
            $Global:SelectedTicker = $tk
            try { Do-Sell ([int]$t.Qty) } finally { $Global:SelectedTicker = $prev }
        }
    })
}

# --- PREMIUM: Stop Loss & Menunggu Profit (klik kanan tabel saham terbeli) ---
# Kedua fitur SEKALI PAKAI per saham, utk saham YANG SUDAH DIBELI (RALAT 2:
# biaya = persen dari profit; klik kanan kartu dihapus; aktivasi juga bisa via
# tombol [Fitur Premium] di toolbar -> dialog).
$null = $Global:menuOwned.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
$hdrPrem = $Global:menuOwned.Items.Add("Premium:")
$hdrPrem.Enabled = $false
$Global:hdrOwnedPrem = $hdrPrem
$Global:miPremSL = $Global:menuOwned.Items.Add("Stop Loss (sekali pakai)")
$Global:miPremSL.Tag = @{ Prem = "SL" }
$Global:miPremSL.Add_Click({
    $tk = $Global:OwnedMenuTicker
    if ($tk -eq "") { return }
    if (Get-PremFlag ("PremSL_" + $tk)) {
        [System.Windows.Forms.MessageBox]::Show(("Stop Loss $tk sudah aktif (sekali pakai)."))
        return
    }
    Set-PremFlag ("PremSL_" + $tk) $true
    try { $Global:PremSLPeak.Remove($tk) } catch { }
    try { $Global:PremSLPeakPx.Remove($tk) } catch { }
    [System.Windows.Forms.MessageBox]::Show(("Stop Loss AKTIF utk {0} (sekali pakai).`nSyarat (trailing): saat profit berlangsung, grafik turun > {1:F1}% dari harga puncak -> SEMUA lembar langsung dijual.`nBiaya premium {2}% dari PROFIT puncak dibayar saat terpakai." -f $tk, [double](Get-Cfg 'Premium_StopLossDropPct' 1.0), [double](Get-Cfg 'Premium_StopLossFeePct' 10.55)))
})
$Global:miPremWP = $Global:menuOwned.Items.Add("Menunggu Profit (sekali pakai)")
$Global:miPremWP.Tag = @{ Prem = "WP" }
$Global:miPremWP.Add_Click({
    $tk = $Global:OwnedMenuTicker
    if ($tk -eq "") { return }
    if (Get-PremFlag ("PremWP_" + $tk)) {
        [System.Windows.Forms.MessageBox]::Show(("Menunggu Profit $tk sudah aktif (sekali pakai)."))
        return
    }
    if (-not (Get-PremFlag ("PremPB_" + $tk))) {
        [System.Windows.Forms.MessageBox]::Show(("Menunggu Profit hanya utk saham dgn status PENDING BUY.`nKlik kanan kartu $tk -> Pending buy dulu."))
        return
    }
    Set-PremFlag ("PremWP_" + $tk) $true
    [System.Windows.Forms.MessageBox]::Show(("Menunggu Profit AKTIF utk {0} (sekali pakai).`nPosisi tetap PENDING BUY (tidak dihitung ke total).`nSaat profit melewati {1:F1}% dari harga beli, posisi dihitung normal dan biaya premium {2}% dari profit dibayar." -f $tk, [double](Get-Cfg 'Premium_WaitProfitPct' 1.0), [double](Get-Cfg 'Premium_WaitProfitFeePct' 10.77)))
})

# Saat menu tabel dibuka: perbarui nominal Rp (beli) & hasil jual sesuai harga terkini
$Global:menuOwned.Add_Opening({
    param($sender, $e)
    $tk = $Global:OwnedMenuTicker
    if ($tk -eq "") { $e.Cancel = $true; return }
    $stock = Load-StocksData | Where-Object { $_.Ticker -eq $tk } | Select-Object -First 1
    if (-not $stock) { $e.Cancel = $true; return }
    $shares = 0.0
    if ($null -ne $Global:GameState.PSObject.Properties['Portfolio']) {
        $pp = $Global:GameState.Portfolio.PSObject.Properties[$tk]
        if ($null -ne $pp) { $shares = $pp.Value.Shares }
    }
    # Header memuat ticker + jumlah lembar milik user (sumber sama dgn kolom Dimiliki)
    try {
        $Global:hdrOwnedBeli.Text = ("Beli lagi - {0}:" -f $tk)
        $Global:hdrOwnedJual.Text = ("Jual - {0} (anda punya {1} lembar):" -f $tk, [int]$shares)
        $Global:hdrOwnedPrem.Text = ("Premium - {0}:" -f $tk)
    } catch { }
    # Item premium: segarkan teks/status di luar loop qty
    try {
        if (Get-PremFlag ("PremSL_" + $tk)) {
            $Global:miPremSL.Text = "Stop Loss - AKTIF (sekali pakai)"
            $Global:miPremSL.Enabled = $false
        } else {
            $Global:miPremSL.Text = ("Stop Loss (sekali pakai - turun >{0}% dari puncak saat profit; biaya {1}% dari profit)" -f [double](Get-Cfg 'Premium_StopLossDropPct' 1.0), [double](Get-Cfg 'Premium_StopLossFeePct' 10.55))
            $Global:miPremSL.Enabled = $true
        }
    } catch { }
    try {
        if (Get-PremFlag ("PremWP_" + $tk)) {
            $Global:miPremWP.Text = "Menunggu Profit - AKTIF (sekali pakai)"
            $Global:miPremWP.Enabled = $false
        } elseif (Get-PremFlag ("PremPB_" + $tk)) {
            $Global:miPremWP.Text = ("Menunggu Profit (utk PENDING BUY - biaya {0}% dari profit saat selesai)" -f [double](Get-Cfg 'Premium_WaitProfitFeePct' 10.77))
            $Global:miPremWP.Enabled = $true
        } else {
            $Global:miPremWP.Text = "Menunggu Profit - (klik kanan kartu -> Pending buy dulu)"
            $Global:miPremWP.Enabled = $false
        }
    } catch { }
    foreach ($mi in $Global:menuOwned.Items) {
        try {
            $t = $mi.Tag
            if ($null -eq $t) { continue }
            if ($null -ne $t.Prem) { continue }
            if ($t.Side -eq "B") {
                $total = Get-StockBuyTotal $stock ([int]$t.Qty)
                if ((Get-PlayerMoney) -lt $total) {
                    # Cash tidak cukup -> label merah + tanda "(cash kurang)"
                    $mi.ForeColor = $ColorDanger
                    $mi.Text = ("Beli +{0} lembar - {1} (cash kurang)" -f [int]$t.Qty, (Format-Rupiah $total))
                } else {
                    $mi.ForeColor = [System.Windows.Forms.SystemColors]::ControlText
                    $mi.Text = ("Beli +{0} lembar - {1}" -f [int]$t.Qty, (Format-Rupiah $total))
                }
            } elseif ($t.Side -eq "H") {
                $half = [Math]::Floor($shares / 2)
                if ($half -lt 1) { $mi.Text = "Jual 50% - (lembar kurang dari 2)"; $mi.Enabled = $false }
                else { $mi.Enabled = $true; $mi.Text = ("Jual 50% ({0} lembar) - {1}" -f $half, (Format-Rupiah ($stock.Price * $half))) }
            } elseif ($t.Side -eq "Q") {
                $mi.Text = ("Jual 1 lembar - {0}" -f (Format-Rupiah $stock.Price))
            } else {
                $mi.Text = ("Jual semua ({0} lembar) - {1}" -f [int]$shares, (Format-Rupiah ($stock.Price * $shares)))
            }
        } catch { }
    }
})
$dgvStocks.ContextMenuStrip = $Global:menuOwned
$dgvStocks.Add_MouseUp({
    param($sender, $e)
    if ($e.Button -ne [System.Windows.Forms.MouseButtons]::Right) { return }
    $Global:OwnedMenuTicker = ""
    try {
        $hit = $dgvStocks.HitTest($e.X, $e.Y)
        if ($hit.RowIndex -ge 0) {
            $dgvStocks.ClearSelection()
            $dgvStocks.Rows[$hit.RowIndex].Selected = $true
            $Global:OwnedMenuTicker = [string]$dgvStocks.Rows[$hit.RowIndex].Tag
            # Tanda proses/loading + panaskan cache harga sebelum menu opsi muncul
            Show-StockMenuLoading { $null = Load-StocksData }
        }
    } catch { }
})

# Toolbar
$panelToolbar = New-Object System.Windows.Forms.Panel
$panelToolbar.Dock = [System.Windows.Forms.DockStyle]::Fill
$panelToolbar.BackColor = $ColorPanel
$panelToolbar.Padding = New-Object System.Windows.Forms.Padding(10, 5, 10, 5)
$mainLayout.Controls.Add($panelToolbar, 0, 2)

function Create-TfButton($text, $x, $tfMinutes) {
    $btn = New-Object System.Windows.Forms.Button
    $btn.Text = $text
    $btn.Location = New-Object System.Drawing.Point($x, 5)
    $btn.Size = New-Object System.Drawing.Size(70, 30)
    $btn.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btn.FlatAppearance.BorderSize = 0
    $btn.Font = New-Object System.Drawing.Font("Segoe UI", 9, [System.Drawing.FontStyle]::Bold)
    $btn.ForeColor = [System.Drawing.Color]::White
    $btn.Tag = $tfMinutes
    $btn.Add_Click({
        $Global:CurrentTimeframe = [int]$this.Tag
        foreach ($ctrl in $panelToolbar.Controls) {
            if ($ctrl -is [System.Windows.Forms.Button] -and $ctrl.Text -ne "Logout" -and $ctrl.Text -ne "Reset" -and $ctrl.Text -ne "Candle") { $ctrl.BackColor = [System.Drawing.Color]::FromArgb(50, 50, 50) }
        }
        $this.BackColor = [System.Drawing.Color]::Purple
        $Global:IsZoomed = $false
        $Global:ZoomLevel = 1.0
        Request-ChartRedraw
        Update-Chart
    })
    return $btn
}

$btn1M = Create-TfButton "1 Mnt" 10 1
$btn5M = Create-TfButton "5 Mnt" 90 5
$btn15M = Create-TfButton "15 Mnt" 170 15
$btn1H = Create-TfButton "1 Jam" 250 60
$btn12H = Create-TfButton "12 Jam" 330 720
$btn1D = Create-TfButton "1 Hari" 410 1440


$panelToolbar.Controls.Add($btn1M)
$panelToolbar.Controls.Add($btn5M)
$panelToolbar.Controls.Add($btn15M)
$panelToolbar.Controls.Add($btn1H)
$panelToolbar.Controls.Add($btn12H)
$panelToolbar.Controls.Add($btn1D)
$btnStockPref = New-Object System.Windows.Forms.Button
$btnStockPref.Text = "Preferensi..."
$btnStockPref.Location = New-Object System.Drawing.Point(490, 5)
$btnStockPref.Size = New-Object System.Drawing.Size(110, 30)
$btnStockPref.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnStockPref.FlatAppearance.BorderSize = 0
$btnStockPref.Font = New-Object System.Drawing.Font("Segoe UI", 9, [System.Drawing.FontStyle]::Bold)
$btnStockPref.ForeColor = [System.Drawing.Color]::White
$btnStockPref.BackColor = [System.Drawing.Color]::FromArgb(50, 50, 50)
$btnStockPref.Cursor = [System.Windows.Forms.Cursors]::Hand
$btnStockPref.Add_Click({ Show-PrefStockDialog })
$panelToolbar.Controls.Add($btnStockPref)

# ===== Dialog [Fitur Premium]: aktivasi Stop Loss / Menunggu Profit =====
# Kedua fitur SEKALI PAKAI per saham, untuk saham yang SUDAH DIBELI (RALAT 2).
function Show-PremiumDialog {
    try {
        if ($null -eq $Global:GameState) { return }
        # daftar ticker yang dimiliki (Shares >= 1)
        $owned = @()
        if ($null -ne $Global:GameState.PSObject.Properties['Portfolio']) {
            foreach ($pp in $Global:GameState.Portfolio.PSObject.Properties) {
                try { if ([int]$pp.Value.Shares -ge 1) { $owned += [string]$pp.Name } } catch { }
            }
        }
        if ($owned.Count -eq 0) {
            try { [System.Windows.Forms.MessageBox]::Show("Belum punya saham. Beli dulu lewat Pasar Saham, lalu aktifkan fitur premium.") } catch { }
            return
        }
        $Global:UIDialogOpen = $true
        $dlg = New-Object System.Windows.Forms.Form
        $dlg.Text = "Fitur Premium Saham"
        $dlg.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
        $dlg.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
        $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
        $dlg.ClientSize = New-Object System.Drawing.Size(370, 216)
        $lbl1 = New-Object System.Windows.Forms.Label
        $lbl1.Text = "Pilih saham yang anda miliki:"
        $lbl1.Location = New-Object System.Drawing.Point(12, 12)
        $lbl1.AutoSize = $true
        $dlg.Controls.Add($lbl1)
        $cmb = New-Object System.Windows.Forms.ComboBox
        $cmb.DropDownStyle = [System.Windows.Forms.ComboBoxStyle]::DropDownList
        $cmb.Location = New-Object System.Drawing.Point(14, 32)
        $cmb.Size = New-Object System.Drawing.Size(340, 24)
        foreach ($t in ($owned | Sort-Object)) { $null = $cmb.Items.Add($t) }
        $cmb.SelectedIndex = 0
        $dlg.Controls.Add($cmb)
        $lblNote = New-Object System.Windows.Forms.Label
        $lblNote.Text = "Kedua fitur SEKALI PAKAI per saham (nonaktif otomatis setelah terpakai)."
        $lblNote.ForeColor = [System.Drawing.Color]::Firebrick
        $lblNote.Location = New-Object System.Drawing.Point(12, 64)
        $lblNote.AutoSize = $true
        $dlg.Controls.Add($lblNote)
        $cbSL = New-Object System.Windows.Forms.CheckBox
        $cbSL.Text = ("Aktifkan Stop Loss (turun > {0:F1}% dari puncak saat profit -> jual semua; biaya {1}% dari profit)" -f [double](Get-Cfg 'Premium_StopLossDropPct' 1.0), [double](Get-Cfg 'Premium_StopLossFeePct' 10.55))
        $cbSL.Location = New-Object System.Drawing.Point(14, 88)
        $cbSL.Size = New-Object System.Drawing.Size(344, 30)
        $dlg.Controls.Add($cbSL)
        $cbWP = New-Object System.Windows.Forms.CheckBox
        $cbWP.Text = ("Aktifkan Menunggu Profit (profit > {0:F1}% -> dihitung; biaya {1}% dari profit)" -f [double](Get-Cfg 'Premium_WaitProfitPct' 1.0), [double](Get-Cfg 'Premium_WaitProfitFeePct' 10.77))
        $cbWP.Location = New-Object System.Drawing.Point(14, 122)
        $cbWP.Size = New-Object System.Drawing.Size(344, 30)
        $dlg.Controls.Add($cbWP)
        $btnOk = New-Object System.Windows.Forms.Button
        $btnOk.Text = "Aktifkan"
        $btnOk.Location = New-Object System.Drawing.Point(172, 172)
        $btnOk.Size = New-Object System.Drawing.Size(90, 30)
        $dlg.Controls.Add($btnOk)
        $btnBatal = New-Object System.Windows.Forms.Button
        $btnBatal.Text = "Batal"
        $btnBatal.Location = New-Object System.Drawing.Point(268, 172)
        $btnBatal.Size = New-Object System.Drawing.Size(86, 30)
        $dlg.Controls.Add($btnBatal)
        $btnBatal.Add_Click({ try { $dlg.Close() } catch { } })
        $btnOk.Add_Click({
            try {
                $tk = ""
                try { if ($cmb.SelectedIndex -ge 0) { $tk = [string]$cmb.SelectedItem } } catch { }
                if ($tk -eq "") { return }
                $msgs = @()
                if ($cbSL.Checked) {
                    if (Get-PremFlag ("PremSL_" + $tk)) { $msgs += ("Stop Loss $tk sudah aktif (sekali pakai).") }
                    else {
                        Set-PremFlag ("PremSL_" + $tk) $true
                        try { $Global:PremSLPeak.Remove($tk) } catch { }
                        try { $Global:PremSLPeakPx.Remove($tk) } catch { }
                        $msgs += ("Stop Loss AKTIF utk $tk (sekali pakai).")
                    }
                }
                if ($cbWP.Checked) {
                    if (Get-PremFlag ("PremWP_" + $tk)) { $msgs += ("Menunggu Profit $tk sudah aktif (sekali pakai).") }
                    elseif (-not (Get-PremFlag ("PremPB_" + $tk))) { $msgs += ("Menunggu Profit hanya utk saham PENDING BUY. Klik kanan kartu $tk -> Pending buy dulu.") }
                    else {
                        Set-PremFlag ("PremWP_" + $tk) $true
                        $msgs += ("Menunggu Profit AKTIF utk $tk (sekali pakai) - dihitung + biaya saat profit > target.")
                    }
                }
                if ($msgs.Count -gt 0) { try { [System.Windows.Forms.MessageBox]::Show(($msgs -join "`n")) } catch { } }
                try { $dlg.Close() } catch { }
            } catch { }
        })
        try { [void]$dlg.ShowDialog($form) } finally { $Global:UIDialogOpen = $false }
    } catch {
        Write-Host "[STOCK][ERROR] Show-PremiumDialog: $($_.Exception.Message)" -ForegroundColor Yellow
    }
}

$btn1H.BackColor = [System.Drawing.Color]::Purple
foreach ($b in @($btn1M, $btn5M, $btn15M, $btn12H, $btn1D)) { $b.BackColor = [System.Drawing.Color]::FromArgb(50, 50, 50) }

# Panel Grafik
$panelBottom = New-Object System.Windows.Forms.Panel
$panelBottom.Dock = [System.Windows.Forms.DockStyle]::Fill
$panelBottom.BackColor = $ColorPanel
$panelBottom.Width = 1180
$panelBottom.Height = 600
$mainLayout.Controls.Add($panelBottom, 0, 3)

$chart = New-Object System.Windows.Forms.DataVisualization.Charting.Chart
$chart.Dock = [System.Windows.Forms.DockStyle]::Fill
$chart.BackColor = $ColorPanel
$chartArea = New-Object System.Windows.Forms.DataVisualization.Charting.ChartArea
$chartArea.BackColor = $ColorPanel
$chartArea.AxisX.LabelStyle.ForeColor = $ColorText
$chartArea.AxisY.LabelStyle.ForeColor = $ColorText
$chartArea.AxisX.MajorGrid.LineColor = $ColorGrid
$chartArea.AxisY.MajorGrid.LineColor = $ColorGrid
$chartArea.AxisX.IsMarginVisible = $true
$chartArea.AxisY.IsStartedFromZero = $false
$chart.ChartAreas.Add($chartArea)

$series = New-Object System.Windows.Forms.DataVisualization.Charting.Series
$series.ChartType = [System.Windows.Forms.DataVisualization.Charting.SeriesChartType]::Line
$series.XValueType = [System.Windows.Forms.DataVisualization.Charting.ChartValueType]::DateTime
$series.BorderWidth = 2
$series.Color = $ColorAccent
$series.MarkerStyle = [System.Windows.Forms.DataVisualization.Charting.MarkerStyle]::Circle
$series.MarkerSize = 5
$series.MarkerColor = $ColorAccent
$chart.Series.Add($series)
# Candlestick (Opsi A): badan naik hijau, turun merah
$series["PriceUpColor"] = "Green"
$series["PriceDownColor"] = "Red"
$Global:ChartCandles = ((Get-PrefChartStyle) -eq "candle")

$panelBottom.Controls.Add($chart)

$panelOverlay = New-Object System.Windows.Forms.Panel
$panelOverlay.Dock = [System.Windows.Forms.DockStyle]::Right
$panelOverlay.Width = 320
$panelOverlay.BackColor = $ColorPanel
$panelOverlay.Padding = New-Object System.Windows.Forms.Padding(2)
$panelBottom.Controls.Add($panelOverlay)

# Konten overlay memakai FlowLayoutPanel vertikal + AutoScroll:
# blok Cash ada di paling atas, tombol-tombol mengalir ke bawah.
# Bila tinggi panel kurang, muncul scrollbar - tombol IPO tidak terpotong lagi.
$flowOverlay = New-Object System.Windows.Forms.FlowLayoutPanel
$flowOverlay.Dock = [System.Windows.Forms.DockStyle]::Fill
$flowOverlay.FlowDirection = [System.Windows.Forms.FlowDirection]::TopDown
$flowOverlay.WrapContents = $false
$flowOverlay.AutoScroll = $true
$panelOverlay.Controls.Add($flowOverlay)

$lblCashInfo = New-Object System.Windows.Forms.Label
$lblCashInfo.Text = "Cash: Rp 0"
$lblCashInfo.Font = New-Object System.Drawing.Font("Segoe UI", 14, [System.Drawing.FontStyle]::Bold)
$lblCashInfo.ForeColor = $ColorAccent
$lblCashInfo.AutoSize = $true
$lblCashInfo.Margin = New-Object System.Windows.Forms.Padding(8, 4, 8, 2)
$flowOverlay.Controls.Add($lblCashInfo)

$lblStockVal = New-Object System.Windows.Forms.Label
$lblStockVal.Text = "Nilai Saham: Rp 0"
$lblStockVal.Font = New-Object System.Drawing.Font("Segoe UI", 10)
$lblStockVal.AutoSize = $true
$lblStockVal.Margin = New-Object System.Windows.Forms.Padding(8, 2, 8, 2)
$flowOverlay.Controls.Add($lblStockVal)

$lblPL = New-Object System.Windows.Forms.Label
$lblPL.Text = "Total P/L: Rp 0"
$lblPL.Font = New-Object System.Drawing.Font("Segoe UI", 11, [System.Drawing.FontStyle]::Bold)
$lblPL.AutoSize = $true
$lblPL.Margin = New-Object System.Windows.Forms.Padding(8, 2, 8, 2)
$flowOverlay.Controls.Add($lblPL)

$lblBuffStock = New-Object System.Windows.Forms.Label
$lblBuffStock.Text = "Stock Buff: -"
$lblBuffStock.Font = New-Object System.Drawing.Font("Segoe UI", 10, [System.Drawing.FontStyle]::Bold)
$lblBuffStock.ForeColor = [System.Drawing.Color]::Orange
$lblBuffStock.AutoSize = $true
$lblBuffStock.Margin = New-Object System.Windows.Forms.Padding(8, 2, 8, 2)
$flowOverlay.Controls.Add($lblBuffStock)

$flowBuy = New-Object System.Windows.Forms.FlowLayoutPanel
$flowBuy.Size = New-Object System.Drawing.Size(288, 42)
$flowBuy.Margin = New-Object System.Windows.Forms.Padding(8, 2, 8, 2)
$flowBuy.BackColor = $ColorPanel
$flowOverlay.Controls.Add($flowBuy)

$flowSell = New-Object System.Windows.Forms.FlowLayoutPanel
$flowSell.Size = New-Object System.Drawing.Size(288, 114)
$flowSell.Margin = New-Object System.Windows.Forms.Padding(8, 2, 8, 2)
$flowSell.BackColor = $ColorPanel
$flowOverlay.Controls.Add($flowSell)

function Create-FlowButton($text, $bgColor) {
    $btn = New-Object System.Windows.Forms.Button
    $btn.Text = $text
    $btn.Size = New-Object System.Drawing.Size(90, 35)
    $btn.Margin = New-Object System.Windows.Forms.Padding(2)
    $btn.BackColor = $bgColor
    $btn.ForeColor = [System.Drawing.Color]::White
    $btn.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btn.FlatAppearance.BorderSize = 0
    $btn.Font = New-Object System.Drawing.Font("Segoe UI", 9, [System.Drawing.FontStyle]::Bold)
    $btn.Cursor = [System.Windows.Forms.Cursors]::Hand
    return $btn
}

# Tombol momentum (menggantikan 6 tombol Beli + 4 tombol Jual lama):
# - Beli saham yang NAIK terus-menerus selama N detik (menu pilih qty 1~400)
# - Jual SEMUA lembar saham yang TURUN terus-menerus selama N detik
# - Jual Semua (tetap ada)
$btnBuyMomentum = Create-FlowButton "Beli Naik 30 dtk" $ColorAccent
$btnBuyMomentum.Size = New-Object System.Drawing.Size(284, 36)
$btnBuyMomentum.Margin = New-Object System.Windows.Forms.Padding(2)
$flowBuy.Controls.Add($btnBuyMomentum)

$btnSellMomentum = Create-FlowButton "Jual Turun 30 dtk" $ColorDanger
$btnSellMomentum.Size = New-Object System.Drawing.Size(284, 36)
$btnSellMomentum.Margin = New-Object System.Windows.Forms.Padding(2)
$flowSell.Controls.Add($btnSellMomentum)

$btnSellAll = Create-FlowButton "Jual Semua" $ColorDanger
$btnSellAll.Size = New-Object System.Drawing.Size(284, 36)
$btnSellAll.Margin = New-Object System.Windows.Forms.Padding(2)
$flowSell.Controls.Add($btnSellAll)

# =====================================================================
# TAB 3: IPO (info keadaan saham + tombol IPO Perusahaan)
# =====================================================================
$tabIpo = New-Object System.Windows.Forms.TabPage
$tabIpo.Text = "  IPO  "
$tabIpo.BackColor = $ColorPanel
$tabControl.TabPages.Add($tabIpo)

$ipoLayout = New-Object System.Windows.Forms.TableLayoutPanel
$ipoLayout.Dock = [System.Windows.Forms.DockStyle]::Fill
$ipoLayout.RowCount = 3
$ipoLayout.ColumnCount = 1
$ipoLayout.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, 46)))
$ipoLayout.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 45)))
$ipoLayout.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 100)))
$tabIpo.Controls.Add($ipoLayout)

$flowIpoTop = New-Object System.Windows.Forms.FlowLayoutPanel
$flowIpoTop.Dock = [System.Windows.Forms.DockStyle]::Fill
$flowIpoTop.FlowDirection = [System.Windows.Forms.FlowDirection]::LeftToRight
$ipoLayout.Controls.Add($flowIpoTop, 0, 0)

$btnIpoTab = Create-FlowButton "IPO Perusahaan" $ColorSuccess
$btnIpoTab.Size = New-Object System.Drawing.Size(170, 34)
$btnIpoTab.Margin = New-Object System.Windows.Forms.Padding(4, 6, 4, 2)
$flowIpoTop.Controls.Add($btnIpoTab)
$btnIpoTab.Add_Click({ Start-IpoDialog })

$btnIpoDelist = Create-FlowButton "Delisting" $ColorDanger
$btnIpoDelist.Size = New-Object System.Drawing.Size(120, 34)
$btnIpoDelist.Margin = New-Object System.Windows.Forms.Padding(4, 6, 4, 2)
$flowIpoTop.Controls.Add($btnIpoDelist)
$btnIpoDelist.Add_Click({
    try {
        if ($Global:ActiveProfileName -eq "") { return }
        $tkD = ""
        foreach ($c in @(Get-Companies)) {
            $opD = $c.PSObject.Properties['Owner']
            if ($null -eq $opD -or ([string]$opD.Value) -ine $Global:ActiveProfileName) { continue }
            $stD = $c.PSObject.Properties['Status']
            if ($null -ne $stD -and ([string]$stD.Value) -ne "AKTIF") { continue }
            $tkD = [string]$c.Ticker
            break
        }
        if ($tkD -eq "") { [void][System.Windows.Forms.MessageBox]::Show("Profil ini tidak punya saham IPO aktif yang bisa di-delisting."); return }
        $ansD = [System.Windows.Forms.MessageBox]::Show(("Delisting saham " + $tkD + "?" + [Environment]::NewLine + "Semua pemegang lembar dikompensasi otomatis di harga terakhir, saham hilang dari pasar, dan profil bisa IPO lagi (ticker lain)."), ("Konfirmasi Delisting " + $tkD), [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Warning)
        if ($ansD -ne [System.Windows.Forms.DialogResult]::Yes) { return }
        if (Send-DelistRequest (@{ Profile = $Global:ActiveProfileName; Ticker = $tkD })) {
            [void][System.Windows.Forms.MessageBox]::Show(("Permintaan delisting " + $tkD + " dikirim - MarketEngine memprosesnya dalam beberapa detik. Kompensasi pemegang lembar masuk ke profil masing-masing (kategori Delisting)."))
        } else {
            [void][System.Windows.Forms.MessageBox]::Show("Gagal menulis antrian permintaan (stock_requests.json). Coba lagi.")
        }
    } catch { }
})

$lblIpoHint = New-Object System.Windows.Forms.Label
$lblIpoHint.Text = "Hanya menampilkan saham IPO milik profil yang login."
$lblIpoHint.ForeColor = [System.Drawing.Color]::Gray
$lblIpoHint.AutoSize = $true
$lblIpoHint.Margin = New-Object System.Windows.Forms.Padding(10, 14, 4, 2)
$flowIpoTop.Controls.Add($lblIpoHint)

$dgvIpo = New-Object System.Windows.Forms.DataGridView
$dgvIpo.Dock = [System.Windows.Forms.DockStyle]::Fill
$dgvIpo.BackgroundColor = $ColorPanel
$dgvIpo.BorderStyle = [System.Windows.Forms.BorderStyle]::None
$dgvIpo.RowHeadersVisible = $false
$dgvIpo.AllowUserToAddRows = $false
$dgvIpo.ReadOnly = $true
$dgvIpo.SelectionMode = [System.Windows.Forms.DataGridViewSelectionMode]::FullRowSelect
$dgvIpo.MultiSelect = $false
$dgvIpo.AutoSizeColumnsMode = [System.Windows.Forms.DataGridViewAutoSizeColumnsMode]::AllCells
$dgvIpo.Font = New-Object System.Drawing.Font("Segoe UI", 10)
$dgvIpo.ColumnHeadersDefaultCellStyle.BackColor = $ColorBg
$dgvIpo.ColumnHeadersDefaultCellStyle.ForeColor = $ColorAccent
$dgvIpo.EnableHeadersVisualStyles = $false
$dgvIpo.DefaultCellStyle.BackColor = $ColorPanel
$dgvIpo.DefaultCellStyle.ForeColor = $ColorText
foreach ($colDef in @(@("No","No"), @("Ticker","Ticker"), @("Nama","Nama"), @("Harga","Harga"), @("Chg","% vs 1 jam"), @("Status","Status"), @("Milik","Milik"))) {
    $colIpo = New-Object System.Windows.Forms.DataGridViewTextBoxColumn
    $colIpo.Name = $colDef[0]
    $colIpo.HeaderText = $colDef[1]
    $colIpo.ReadOnly = $true
    $colIpo.SortMode = [System.Windows.Forms.DataGridViewColumnSortMode]::NotSortable
    [void]$dgvIpo.Columns.Add($colIpo)
}
$ipoLayout.Controls.Add($dgvIpo, 0, 1)

$lblIpoDetail = New-Object System.Windows.Forms.Label
$lblIpoDetail.Dock = [System.Windows.Forms.DockStyle]::Fill
$lblIpoDetail.Text = "(pilih saham di tabel untuk melihat detail keadaan saham)"
$lblIpoDetail.Font = New-Object System.Drawing.Font("Consolas", 10)
$lblIpoDetail.ForeColor = $ColorText
$lblIpoDetail.BackColor = $ColorBg
$lblIpoDetail.Padding = New-Object System.Windows.Forms.Padding(8)
$ipoLayout.Controls.Add($lblIpoDetail, 0, 2)

$Global:IpoTradesStamp = 0
$Global:IpoTradesCache = @()

# Log transaksi (trades.json, 500 terakhir) dengan cache mtime
function Get-IpoTrades {
    try {
        if (Test-Path $Global:TradesPath) {
            $mt = (Get-Item $Global:TradesPath).LastWriteTimeUtc.Ticks
            if ($mt -ne $Global:IpoTradesStamp) {
                $Global:IpoTradesStamp = $mt
                $parsed = Read-JsonSafe $Global:TradesPath @()
                if ($null -eq $parsed) { $parsed = @() }
                $Global:IpoTradesCache = @($parsed)
            }
        } else { $Global:IpoTradesCache = @() }
    } catch { }
    return $Global:IpoTradesCache
}

# Tabel IPO: sinkron baris dengan daftar saham + update nilai
function Sync-IpoRows {
    try {
        # Hanya saham IPO milik profil yang login (1 IPO per profil -> maks 1 baris)
        $prof = ""
        try { $prof = [string]$Global:ActiveProfileName } catch { }
        $all = @(Load-StocksData)
        $stocks = @($all | Where-Object {
            $op2 = $_.PSObject.Properties['Owner']
            ($null -ne $op2) -and ([string]$op2.Value -ne "") -and ([string]$op2.Value -ieq $prof)
        })
        $owned = Get-OwnedTickerSet
        $live = @{}
        foreach ($s in @($stocks)) { $live[[string]$s.Ticker] = $s }
        for ($i = $dgvIpo.Rows.Count - 1; $i -ge 0; $i--) {
            $tk = [string]$dgvIpo.Rows[$i].Tag
            if (-not $live.ContainsKey($tk)) { $dgvIpo.Rows.RemoveAt($i) }
        }
        foreach ($tk in $live.Keys) {
            $found = $false
            foreach ($r in $dgvIpo.Rows) { if ([string]$r.Tag -eq $tk) { $found = $true; break } }
            if (-not $found) {
                $idx = $dgvIpo.Rows.Add("", "", "", "", "", "", "")
                $dgvIpo.Rows[$idx].Tag = $tk
            }
        }
        $no = 1
        foreach ($row in $dgvIpo.Rows) {
            $tk = [string]$row.Tag
            $s = $live[$tk]
            if ($null -eq $s) { continue }
            $price = 0.0
            try { $price = [double]$s.Price } catch { }
            $chg = 0.0
            $haveChg = $false
            try {
                $hist = @(Get-HistoryFor $s)
                if ($hist.Count -gt 0) {
                    $base = 0.0
                    $haveBase = $false
                    $cutoff = [DateTime]::Now.AddMinutes(-60.0)
                    foreach ($pt in $hist) {
                        $p = Get-HistPricePt $pt
                        if ($p -le 0) { continue }
                        $t = $null
                        try {
                            $tP = $pt.PSObject.Properties['Time']
                            if ($null -ne $tP -and $null -ne $tP.Value) {
                                $ts = [string]$tP.Value
                                if ($ts -match '^\d{10,13}$') {
                                    if ($ts.Length -eq 13) { $t = [DateTimeOffset]::FromUnixTimeMilliseconds([long]$ts).LocalDateTime }
                                    else { $t = [DateTimeOffset]::FromUnixTimeSeconds([long]$ts).LocalDateTime }
                                } elseif ($ts -match '^\d{4}-\d{2}-\d{2}T') {
                                    $t = [DateTime]::Parse($ts, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind).ToLocalTime()
                                } else { try { $t = [DateTime]::Parse($ts) } catch { $t = $null } }
                            }
                        } catch { $t = $null }
                        if ($null -eq $t -or $t -ge $cutoff) { $base = $p; $haveBase = $true; break }
                    }
                    if ($haveBase -and $base -gt 0 -and $price -gt 0) { $chg = (($price - $base) / $base) * 100.0; $haveChg = $true }
                }
            } catch { }
            $name = ""
            try { $name = [string]$s.Name } catch { }
            $status = "Bursa"
            $op = $s.PSObject.Properties['Owner']
            if ($null -ne $op -and [string]$op.Value -ne "") { $status = ("IPO ({0})" -f [string]$op.Value) }
            $milik = "-"
            if ($owned.ContainsKey($tk)) { $milik = "Ya" }
            $chgTxt = "-"
            if ($haveChg) { $chgTxt = ("{0:+0.00;-0.00;0.00}%" -f $chg) }
            $row.Cells["No"].Value = $no
            $row.Cells["Ticker"].Value = $tk
            $row.Cells["Nama"].Value = $name
            $row.Cells["Harga"].Value = ("Rp {0:N2}" -f $price)
            $row.Cells["Chg"].Value = $chgTxt
            $chgColor = $ColorText
            if ($haveChg -and $chg -gt 0) { $chgColor = $ColorSuccess }
            elseif ($haveChg -and $chg -lt 0) { $chgColor = $ColorDanger }
            $row.Cells["Chg"].Style.ForeColor = $chgColor
            $row.Cells["Status"].Value = $status
            $row.Cells["Milik"].Value = $milik
            $no++
        }
        if ($dgvIpo.Rows.Count -gt 0 -and $dgvIpo.SelectedRows.Count -eq 0) { $dgvIpo.Rows[0].Selected = $true }
    } catch {
        Write-Host "[IPO][ERROR] Sync-IpoRows: $($_.Exception.Message)" -ForegroundColor Yellow
    }
}

function Get-PortfolioPosition([string]$tk) {
    if ($null -eq $Global:GameState) { return $null }
    $portfolio = $Global:GameState.Portfolio
    if ($null -eq $portfolio) { return $null }
    $e = $null
    if ($portfolio -is [System.Collections.IDictionary]) {
        if ($portfolio.ContainsKey($tk)) { $e = $portfolio[$tk] }
    } else {
        $p = $portfolio.PSObject.Properties[$tk]
        if ($null -ne $p) { $e = $p.Value }
        else {
            foreach ($entry in @($portfolio)) {
                if ($null -ne $entry -and [string]$entry.Ticker -eq $tk) { $e = $entry; break }
            }
        }
    }
    if ($null -eq $e) { return $null }
    $sh = 0.0
    $avg = 0.0
    try { $sh = [double]$e.Shares } catch { }
    try { $avg = [double]$e.AvgPrice } catch { }
    return @{ Shares = $sh; AvgPrice = $avg }
}

# Detail keadaan saham: puncak/lembah, usia, jumlah pembeli, keuntungan profil
function Get-IpoStockDetail([string]$tk) {
    $d = @{ Price = 0.0; Peak = 0.0; PeakAt = "-"; Trough = 0.0; TroughAt = "-"; Age = "-"; Buyers = 0; Owner = ""; DivPaid = 0.0; Shares = 0.0; PL = 0.0 }
    try {
        $stocks = Load-StocksData
        $s = $stocks | Where-Object { [string]$_.Ticker -eq $tk } | Select-Object -First 1
        if ($null -eq $s) { return $d }
        try { $d.Price = [double]$s.Price } catch { }
        $op = $s.PSObject.Properties['Owner']
        if ($null -ne $op) { $d.Owner = [string]$op.Value }
        $peak = 0.0
        $peakAt = $null
        $trough = [double]::MaxValue
        $troughAt = $null
        $earliest = $null
        $selHist = @(Get-HistoryFor $s)
        if ($selHist.Count -gt 0) {
            foreach ($pt in $selHist) {
                $p = Get-HistPricePt $pt
                $t = $null
                try {
                    $tP = $pt.PSObject.Properties['Time']
                    if ($null -ne $tP -and $null -ne $tP.Value) {
                        $ts = [string]$tP.Value
                        if ($ts -match '^\d{10,13}$') {
                            if ($ts.Length -eq 13) { $t = [DateTimeOffset]::FromUnixTimeMilliseconds([long]$ts).LocalDateTime }
                            else { $t = [DateTimeOffset]::FromUnixTimeSeconds([long]$ts).LocalDateTime }
                        } elseif ($ts -match '^\d{4}-\d{2}-\d{2}T') {
                            $t = [DateTime]::Parse($ts, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind).ToLocalTime()
                        } else { try { $t = [DateTime]::Parse($ts) } catch { $t = $null } }
                    }
                } catch { $t = $null }
                if ($p -gt $peak) { $peak = $p; $peakAt = $t }
                if ($p -gt 0 -and $p -lt $trough) { $trough = $p; $troughAt = $t }
                if ($null -ne $t -and ($null -eq $earliest -or $t -lt $earliest)) { $earliest = $t }
            }
        }
        if ($d.Price -gt $peak) { $peak = $d.Price; $peakAt = [DateTime]::Now }
        if ($d.Price -gt 0 -and $d.Price -lt $trough) { $trough = $d.Price; $troughAt = [DateTime]::Now }
        $d.Peak = $peak
        $d.Trough = $trough
        if ($null -ne $peakAt) { try { $d.PeakAt = $peakAt.ToString("dd-MM HH:mm") } catch { } }
        if ($null -ne $troughAt) { try { $d.TroughAt = $troughAt.ToString("dd-MM HH:mm") } catch { } }
        # usia: ListedAt utk IPO pemain (companies.json); fallback = titik history terawal
        foreach ($c in (Get-Companies)) {
            if ([string]$c.Ticker -ne $tk) { continue }
            $lp = $c.PSObject.Properties['ListedAt']
            if ($null -ne $lp -and [string]$lp.Value -ne "") {
                try {
                    $lt = [DateTime]::Parse([string]$lp.Value, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind).ToLocalTime()
                    $d.Age = ("{0} hari {1} jam" -f [int]([DateTime]::Now - $lt).TotalDays, [int]([DateTime]::Now - $lt).Hours)
                } catch { }
            }
            $dp = $c.PSObject.Properties['DivPaid']
            if ($null -ne $dp) { try { $d.DivPaid = [double]$dp.Value } catch { } }
            $shp = $c.PSObject.Properties['Lembar']
            if ($null -ne $shp) { try { $d.Shares = [double]$shp.Value } catch { } }
            if ($d.Owner -eq "") {
                $cop = $c.PSObject.Properties['Owner']
                if ($null -ne $cop) { $d.Owner = [string]$cop.Value }
            }
            break
        }
        if ($d.Age -eq "-" -and $null -ne $earliest) {
            try {
                $span = [DateTime]::Now - $earliest
                $d.Age = ("~{0} hari {1} jam (dari data grafik)" -f [int]$span.TotalDays, $span.Hours)
            } catch { }
        }
        # jumlah pembeli = profil berbeda dgn transaksi BELI (log 500 transaksi terakhir)
        $buyers = @{}
        foreach ($t in (Get-IpoTrades)) {
            if ([string]$t.Ticker -ne $tk) { continue }
            if ([string]$t.Side -ne "BELI") { continue }
            $tr = [string]$t.Trader
            if ($tr -ne "") { $buyers[$tr] = $true }
        }
        $d.Buyers = $buyers.Count
        # keuntungan profil yang login atas saham ini
        try {
            $pos = Get-PortfolioPosition $tk
            if ($null -ne $pos -and $pos.Shares -gt 0) { $d.PL = ($pos.Shares * $d.Price) - ($pos.Shares * $pos.AvgPrice) }
        } catch { }
    } catch { }
    return $d
}

function Update-IpoDetail {
    try {
        $tk = ""
        if ($dgvIpo.SelectedRows.Count -gt 0) { $tk = [string]$dgvIpo.SelectedRows[0].Tag }
        if ($dgvIpo.Rows.Count -eq 0) {
            $lblIpoDetail.Text = "(profil ini belum punya saham IPO - daftarkan lewat tombol IPO Perusahaan)"
            return
        }
        if ($tk -eq "") {
            $lblIpoDetail.Text = "(pilih saham di tabel untuk melihat detail keadaan saham)"
            return
        }
        $d = Get-IpoStockDetail $tk
        $name = ""
        try {
            $s2 = Load-StocksData | Where-Object { [string]$_.Ticker -eq $tk } | Select-Object -First 1
            if ($null -ne $s2) { $name = [string]$s2.Name }
        } catch { }
        $lines = @()
        $lines += ("Saham            : {0} ({1})" -f $tk, $name)
        $lines += ("Harga sekarang   : Rp {0:N2}" -f $d.Price)
        $lines += ("Puncak tertinggi : Rp {0:N2}  ({1})" -f $d.Peak, $d.PeakAt)
        $lines += ("Lembah terendah  : Rp {0:N2}  ({1})" -f $d.Trough, $d.TroughAt)
        $lines += ("Usia saham       : {0}" -f $d.Age)
        $lines += ("Jumlah pembeli   : {0} profil (dari log transaksi terakhir)" -f $d.Buyers)
        $lines += ("Keuntungan anda  : Rp {0:N2}" -f $d.PL)
        if ($d.Owner -ne "") { $lines += ("Perusahaan       : milik {0} | dividen dibayarkan Rp {1:N2} | {2:N0} lembar" -f $d.Owner, $d.DivPaid, $d.Shares) }
        $lblIpoDetail.Text = ($lines -join [Environment]::NewLine)
    } catch { }
}

# =====================================================================
# TAB 4: KERJA
# =====================================================================
$tabWork = New-Object System.Windows.Forms.TabPage
$tabWork.Text = "  Kerja  "
$tabWork.BackColor = $ColorPanel
$tabControl.TabPages.Add($tabWork)

# --- TAB FINANSIAL: opsi mode + tombol buka Jendela Finansial (neraca & buku besar) ---
$tabFin = New-Object System.Windows.Forms.TabPage
$tabFin.Text = "  Finansial  "
$tabFin.BackColor = $ColorPanel
# Padding pada tab page memberi margin panel tertanam dari tepi window;
# hanya memengaruhi kontrol Dock (panel tertanam), tidak kontrol ber-Location.
$tabFin.Padding = New-Object System.Windows.Forms.Padding -ArgumentList 12
$tabControl.TabPages.Add($tabFin)

$lblFinTitle = New-Object System.Windows.Forms.Label
$lblFinTitle.Text = "Jendela Finansial: Neraca & Buku Besar (langsung dari SQLite)"
$lblFinTitle.Location = New-Object System.Drawing.Point(20, 20)
$lblFinTitle.AutoSize = $true
$lblFinTitle.Font = New-Object System.Drawing.Font("Segoe UI", 12, [System.Drawing.FontStyle]::Bold)
$lblFinTitle.ForeColor = $ColorAccent
$tabFin.Controls.Add($lblFinTitle)

$script:FinUiReady = $false
$rbFinSwitch = New-Object System.Windows.Forms.RadioButton
$rbFinSwitch.Text = "Bergantian (default): Dashboard exit saat Finansial terbuka - memori dibebaskan"
$rbFinSwitch.Location = New-Object System.Drawing.Point(20, 60)
$rbFinSwitch.AutoSize = $true
$rbFinSwitch.ForeColor = $ColorText
$tabFin.Controls.Add($rbFinSwitch)

$rbFinBg = New-Object System.Windows.Forms.RadioButton
$rbFinBg.Text = "Background: Dashboard tetap berjalan di belakang (memori TIDAK dibebaskan)"
$rbFinBg.Location = New-Object System.Drawing.Point(20, 88)
$rbFinBg.AutoSize = $true
$rbFinBg.ForeColor = $ColorText
$tabFin.Controls.Add($rbFinBg)

$btnFinOpen = Create-ActionButton "Buka Jendela Finansial" 20 125 260 45 $ColorSuccess
$tabFin.Controls.Add($btnFinOpen)

$lblFinInfo = New-Object System.Windows.Forms.Label
$lblFinInfo.Text = "Saat Jendela Finansial ditutup: mode Bergantian membuka Dashboard lagi otomatis;"
$lblFinInfo.Location = New-Object System.Drawing.Point(20, 185)
$lblFinInfo.AutoSize = $true
$lblFinInfo.ForeColor = $ColorText
$tabFin.Controls.Add($lblFinInfo)

$lblFinInfo2 = New-Object System.Windows.Forms.Label
$lblFinInfo2.Text = "mode Background menampilkan kembali Dashboard yang tersembunyi."
$lblFinInfo2.Location = New-Object System.Drawing.Point(20, 205)
$lblFinInfo2.AutoSize = $true
$lblFinInfo2.ForeColor = $ColorText
$tabFin.Controls.Add($lblFinInfo2)

# Set radio dari preferensi tersimpan SEBELUM handler dipasang (agar tidak menulis ulang config saat load)
if ((Get-FinansialMode) -eq 1) { $rbFinBg.Checked = $true } else { $rbFinSwitch.Checked = $true }

# Pindah ke mode Background -> ALERT + angka memori (persen RAM + memori proses)
$rbFinBg.Add_CheckedChanged({
    if (-not $script:FinUiReady) { return }
    if ($rbFinBg.Checked) {
        $memText = Get-MemoryAlertText
        $msg = "Mode Background: Dashboard TETAP berjalan di belakang (memori tidak dibebaskan)." + [Environment]::NewLine + [Environment]::NewLine + $memText + [Environment]::NewLine + [Environment]::NewLine + "Gunakan mode ini?"
        $res = [System.Windows.Forms.MessageBox]::Show($msg, "Mode Background", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Warning)
        if ($res -ne [System.Windows.Forms.DialogResult]::Yes) {
            $script:FinUiReady = $false
            $rbFinSwitch.Checked = $true
            $script:FinUiReady = $true
            Set-FinansialMode 0
        } else {
            Set-FinansialMode 1
        }
    }
})
$rbFinSwitch.Add_CheckedChanged({
    if (-not $script:FinUiReady) { return }
    if ($rbFinSwitch.Checked) { Set-FinansialMode 0 }
})
$script:FinUiReady = $true
$btnFinOpen.Add_Click({ Open-FinansialWindow })

# --- MODE TERTANAM: Neraca & Buku Besar langsung di Dashboard (tanpa jendela FinancialGUI).
# Tujuan: test beban load - data hanya dimuat ON-DEMAND (tombol Muat/Refresh), tanpa timer.
$btnFinEmbed = Create-ActionButton "Muat di sini (test beban)" 20 240 260 45 $ColorAccent
$tabFin.Controls.Add($btnFinEmbed)

$lblFinEmbedNote = New-Object System.Windows.Forms.Label
$lblFinEmbedNote.Text = "Neraca & Buku Besar kini tampil langsung di tab ini (dimuat otomatis saat tab dibuka). Tombol Tutup menampilkan opsi jendela terpisah."
$lblFinEmbedNote.ForeColor = [System.Drawing.Color]::Gray
$lblFinEmbedNote.Location = New-Object System.Drawing.Point(20, 295)
$lblFinEmbedNote.AutoSize = $true
$tabFin.Controls.Add($lblFinEmbedNote)

$panelFinEmbed = New-Object System.Windows.Forms.Panel
$panelFinEmbed.Dock = [System.Windows.Forms.DockStyle]::Fill
$panelFinEmbed.BackColor = $ColorPanel
$panelFinEmbed.Visible = $false
$tabFin.Controls.Add($panelFinEmbed)

$finEmbedTop = New-Object System.Windows.Forms.Panel
$finEmbedTop.Dock = [System.Windows.Forms.DockStyle]::Top
$finEmbedTop.Height = 46
$finEmbedTop.BackColor = $ColorBg
# CATATAN urutan Controls.Add: di WinForms kontrol yang ditambahkan TERAKHIR
# di-dock PELING DULU. Maka TabControl (Fill) harus ditambahkan lebih dulu dan
# panel judul (Top) lebih akhir - jika terbalik, Fill menempati seluruh panel dan
# bar sub tab TabControl tertutup panel judul (bug lama yang membuat sub tab
# Neraca/Buku Besar/SAHAM/NONSAHAM tidak terlihat).
# Add($finEmbedTop) dipindah ke setelah Add($tabsFinEmbed) di bawah.

$btnFinEmbedClose = Create-ActionButton "Tutup" 0 0 90 34 $ColorBg
$btnFinEmbedClose.Dock = [System.Windows.Forms.DockStyle]::Right
$finEmbedTop.Controls.Add($btnFinEmbedClose)
$btnFinEmbedRefresh = Create-ActionButton "Refresh" 0 0 110 34 $ColorSuccess
$btnFinEmbedRefresh.Dock = [System.Windows.Forms.DockStyle]::Right
$finEmbedTop.Controls.Add($btnFinEmbedRefresh)

$lblFinEmbedTitle = New-Object System.Windows.Forms.Label
$lblFinEmbedTitle.Text = "Finansial (tertanam) - Neraca, Buku Besar, SAHAM & NONSAHAM (ledger SQLite, waktu lokal host)"
$lblFinEmbedTitle.Dock = [System.Windows.Forms.DockStyle]::Fill
$lblFinEmbedTitle.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
$lblFinEmbedTitle.ForeColor = $ColorAccent
$finEmbedTop.Controls.Add($lblFinEmbedTitle)

$tabsFinEmbed = New-Object System.Windows.Forms.TabControl
$tabsFinEmbed.Dock = [System.Windows.Forms.DockStyle]::Fill
$panelFinEmbed.Controls.Add($tabsFinEmbed)
# Tambahkan panel judul SETELAH TabControl agar di-dock lebih dulu di atas;
# TabControl (Fill) mengisi sisa ruang DI BAWAHNYA sehingga bar sub tab terlihat.
$panelFinEmbed.Controls.Add($finEmbedTop)

# --- Sub-tab NERACA (ringkasan per kategori) ---
$tabFinEmbedNeraca = New-Object System.Windows.Forms.TabPage
$tabFinEmbedNeraca.Text = "  Neraca  "
$tabFinEmbedNeraca.BackColor = $ColorPanel
# Padding memberi margin tabel dari tepi sub tab/window. Docking kanonik:
# ListView (Fill) ditambahkan lebih dulu, totals (Top) lebih akhir.
$tabFinEmbedNeraca.Padding = New-Object System.Windows.Forms.Padding -ArgumentList 12
$tabsFinEmbed.TabPages.Add($tabFinEmbedNeraca)

$lblFinEmbedTotals = New-Object System.Windows.Forms.Label
$lblFinEmbedTotals.Text = "Masuk: Rp 0   |   Keluar: Rp 0   |   Netto: Rp 0"
$lblFinEmbedTotals.Font = New-Object System.Drawing.Font("Segoe UI", 11, [System.Drawing.FontStyle]::Bold)
$lblFinEmbedTotals.Dock = [System.Windows.Forms.DockStyle]::Top
$lblFinEmbedTotals.Height = 30
$lblFinEmbedTotals.AutoSize = $false
$lblFinEmbedTotals.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft

$lvFinSummary = New-Object System.Windows.Forms.ListView
$lvFinSummary.View = [System.Windows.Forms.View]::Details
$lvFinSummary.FullRowSelect = $true
$lvFinSummary.GridLines = $true
$lvFinSummary.Dock = [System.Windows.Forms.DockStyle]::Fill
[void]$lvFinSummary.Columns.Add("No", 50)
[void]$lvFinSummary.Columns.Add("Kategori", 200)
[void]$lvFinSummary.Columns.Add("Arah", 90)
[void]$lvFinSummary.Columns.Add("Jumlah Transaksi", 150)
[void]$lvFinSummary.Columns.Add("Total (Rp)", 190)
$tabFinEmbedNeraca.Controls.Add($lvFinSummary)
$tabFinEmbedNeraca.Controls.Add($lblFinEmbedTotals)

# --- Sub-tab BUKU BESAR (transaksi terbaru) ---
$tabFinEmbedLedger = New-Object System.Windows.Forms.TabPage
$tabFinEmbedLedger.Text = "  Buku Besar  "
$tabFinEmbedLedger.BackColor = $ColorPanel
$tabFinEmbedLedger.Padding = New-Object System.Windows.Forms.Padding -ArgumentList 12
$tabsFinEmbed.TabPages.Add($tabFinEmbedLedger)

$finEmbedStrip = New-Object System.Windows.Forms.Panel
$finEmbedStrip.Dock = [System.Windows.Forms.DockStyle]::Top
$finEmbedStrip.Height = 36
$finEmbedStrip.BackColor = $ColorBg
# Add($finEmbedStrip) dipindah ke setelah Add($lvFinLedger) (docking kanonik).

$lblFinEmbedDir = New-Object System.Windows.Forms.Label
$lblFinEmbedDir.Text = "Arah:"
$lblFinEmbedDir.Location = New-Object System.Drawing.Point(10, 9)
$lblFinEmbedDir.AutoSize = $true
$finEmbedStrip.Controls.Add($lblFinEmbedDir)

$cboFinDirection = New-Object System.Windows.Forms.ComboBox
$cboFinDirection.DropDownStyle = [System.Windows.Forms.ComboBoxStyle]::DropDownList
[void]$cboFinDirection.Items.Add("Semua")
[void]$cboFinDirection.Items.Add("MASUK")
[void]$cboFinDirection.Items.Add("KELUAR")
$cboFinDirection.SelectedIndex = 0
$cboFinDirection.Location = New-Object System.Drawing.Point(54, 6)
$cboFinDirection.Size = New-Object System.Drawing.Size(100, 24)
$finEmbedStrip.Controls.Add($cboFinDirection)

$lblFinEmbedLimit = New-Object System.Windows.Forms.Label
$lblFinEmbedLimit.Text = "Jumlah:"
$lblFinEmbedLimit.Location = New-Object System.Drawing.Point(170, 9)
$lblFinEmbedLimit.AutoSize = $true
$finEmbedStrip.Controls.Add($lblFinEmbedLimit)

$cboFinLimit = New-Object System.Windows.Forms.ComboBox
$cboFinLimit.DropDownStyle = [System.Windows.Forms.ComboBoxStyle]::DropDownList
[void]$cboFinLimit.Items.Add("20")
$cboFinLimit.SelectedIndex = 0
$cboFinLimit.Location = New-Object System.Drawing.Point(226, 6)
$cboFinLimit.Size = New-Object System.Drawing.Size(90, 24)
$finEmbedStrip.Controls.Add($cboFinLimit)

$lblFinEmbedStamp = New-Object System.Windows.Forms.Label
$lblFinEmbedStamp.Text = ""
$lblFinEmbedStamp.ForeColor = [System.Drawing.Color]::Gray
$lblFinEmbedStamp.Location = New-Object System.Drawing.Point(340, 9)
$lblFinEmbedStamp.AutoSize = $true
$finEmbedStrip.Controls.Add($lblFinEmbedStamp)

$lvFinLedger = New-Object System.Windows.Forms.ListView
$lvFinLedger.View = [System.Windows.Forms.View]::Details
$lvFinLedger.FullRowSelect = $true
$lvFinLedger.GridLines = $true
$lvFinLedger.Dock = [System.Windows.Forms.DockStyle]::Fill
[void]$lvFinLedger.Columns.Add("No", 55)
[void]$lvFinLedger.Columns.Add("Waktu", 150)
[void]$lvFinLedger.Columns.Add("Kategori", 170)
[void]$lvFinLedger.Columns.Add("Arah", 80)
[void]$lvFinLedger.Columns.Add("Jumlah (Rp)", 140)
[void]$lvFinLedger.Columns.Add("Detail", 300)
$tabFinEmbedLedger.Controls.Add($lvFinLedger)
# Urutan Add kanonik: ListView (Fill) lebih dulu, strip filter (Top) menyusul,
# label peringatan (Bottom) paling akhir - margin mengikuti Padding tab page.
$tabFinEmbedLedger.Controls.Add($finEmbedStrip)

$lblFinEmbedWarn = New-Object System.Windows.Forms.Label
$lblFinEmbedWarn.Text = ""
$lblFinEmbedWarn.ForeColor = [System.Drawing.Color]::Orange
$lblFinEmbedWarn.Dock = [System.Windows.Forms.DockStyle]::Bottom
$lblFinEmbedWarn.Height = 24
$lblFinEmbedWarn.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
$tabFinEmbedLedger.Controls.Add($lblFinEmbedWarn)

# --- Sub-tab grup SAHAM / NONSAHAM (ledger difilter per grup) ---
# Masing-masing berisi: totals (Masuk/Keluar/Netto grup), ringkasan per kategori
# (seperti Neraca) dan transaksi terbaru (seperti Buku Besar) khusus grup tsb.
function New-FinGroupTab([string]$Title, [string]$Group) {
    $tp = New-Object System.Windows.Forms.TabPage
    $tp.Text = "  $Title  "
    $tp.BackColor = $ColorPanel
    # Margin tabel dari tepi sub tab/window via Padding + docking kanonik:
    # recent (Fill) ditambah lebih dulu, summary (Top) menyusul, totals (Top) terakhir.
    $tp.Padding = New-Object System.Windows.Forms.Padding -ArgumentList 12
    $totals = New-Object System.Windows.Forms.Label
    $totals.Dock = [System.Windows.Forms.DockStyle]::Top
    $totals.Height = 30
    $totals.AutoSize = $false
    $totals.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
    $totals.Font = New-Object System.Drawing.Font("Segoe UI", 11, [System.Drawing.FontStyle]::Bold)
    $lvSum = New-Object System.Windows.Forms.ListView
    $lvSum.View = [System.Windows.Forms.View]::Details
    $lvSum.FullRowSelect = $true
    $lvSum.GridLines = $true
    $lvSum.Dock = [System.Windows.Forms.DockStyle]::Top
    $lvSum.Height = 170
    [void]$lvSum.Columns.Add("No", 50)
    [void]$lvSum.Columns.Add("Kategori", 200)
    [void]$lvSum.Columns.Add("Arah", 90)
    [void]$lvSum.Columns.Add("Jumlah Transaksi", 150)
    [void]$lvSum.Columns.Add("Total (Rp)", 190)
    $lvRecent = New-Object System.Windows.Forms.ListView
    $lvRecent.View = [System.Windows.Forms.View]::Details
    $lvRecent.FullRowSelect = $true
    $lvRecent.GridLines = $true
    $lvRecent.Dock = [System.Windows.Forms.DockStyle]::Fill
    [void]$lvRecent.Columns.Add("No", 55)
    [void]$lvRecent.Columns.Add("Waktu", 150)
    [void]$lvRecent.Columns.Add("Kategori", 170)
    [void]$lvRecent.Columns.Add("Arah", 80)
    [void]$lvRecent.Columns.Add("Jumlah (Rp)", 140)
    [void]$lvRecent.Columns.Add("Detail", 300)
    $tp.Controls.Add($lvRecent)
    $tp.Controls.Add($lvSum)
    $tp.Controls.Add($totals)
    $tabsFinEmbed.TabPages.Add($tp)
    return @{ Tab = $tp; Totals = $totals; Summary = $lvSum; Recent = $lvRecent; Group = $Group }
}

function Fill-FinSummaryList($lv, $sumRows) {
    $lv.BeginUpdate()
    $lv.Items.Clear()
    $rowNo = 0
    foreach ($s2 in $sumRows) {
        $rowNo++
        $item = New-Object System.Windows.Forms.ListViewItem([string]$rowNo)
        [void]$item.SubItems.Add([string]$s2.Category)
        [void]$item.SubItems.Add([string]$s2.Direction)
        [void]$item.SubItems.Add([string][int]$s2.Jumlah)
        [void]$item.SubItems.Add((Format-Rupiah ([double]$s2.Total)))
        if ([string]$s2.Direction -eq "MASUK") { $item.ForeColor = $ColorSuccess }
        else { $item.ForeColor = [System.Drawing.Color]::FromArgb(255, 120, 120) }
        [void]$lv.Items.Add($item)
    }
    $lv.EndUpdate()
}

function Fill-FinRecentList($lv, $rows) {
    $lv.BeginUpdate()
    $lv.Items.Clear()
    $no = 0
    foreach ($r in $rows) {
        $no++
        $item = New-Object System.Windows.Forms.ListViewItem([string]$no)
        [void]$item.SubItems.Add((ConvertTo-FinLocalTime ([string]$r.TimeIso)))
        [void]$item.SubItems.Add([string]$r.Category)
        [void]$item.SubItems.Add([string]$r.Direction)
        $amt = [double]$r.Amount
        $sign = ""
        if ([string]$r.Direction -eq "KELUAR") { $sign = "-" }
        [void]$item.SubItems.Add(($sign + (Format-Rupiah $amt)))
        $detProp = $r.PSObject.Properties['Detail']
        $det = ""
        if ($null -ne $detProp) { $det = [string]$detProp.Value }
        [void]$item.SubItems.Add($det)
        if ([string]$r.Direction -eq "MASUK") { $item.ForeColor = $ColorSuccess }
        else { $item.ForeColor = [System.Drawing.Color]::FromArgb(255, 120, 120) }
        [void]$lv.Items.Add($item)
    }
    $lv.EndUpdate()
}

# Kategori yang dihitung sebagai SAHAM; semua kategori lain masuk NONSAHAM
# (kategori baru otomatis masuk NONSAHAM tanpa perlu mengubah kode).
$script:FinSahamCategories = @('BeliSaham', 'JualSaham', 'Dividen', 'Delisting', 'SmartTrading', 'PremStopLoss', 'PremWaitProfit')
$script:FinGroups = @{}
$script:FinGroups['SAHAM'] = New-FinGroupTab 'SAHAM' 'SAHAM'
$script:FinGroups['NONSAHAM'] = New-FinGroupTab 'NONSAHAM' 'NONSAHAM'

function ConvertTo-FinLocalTime([string]$iso) {
    try {
        $dto = [DateTimeOffset]::Parse($iso, [System.Globalization.CultureInfo]::InvariantCulture)
        return $dto.LocalDateTime.ToString("dd/MM/yyyy HH:mm:ss")
    } catch { return $iso }
}

# Muat data ledger on-demand (sumber sama dengan FinancialGUI: Get-LedgerRecent/Get-LedgerSummary).
function Update-FinEmbedData {
    try { Flush-LedgerBuffers } catch { }
    $dirSel = ""
    if ($cboFinDirection.SelectedIndex -ge 1) { $dirSel = [string]$cboFinDirection.SelectedItem }
    $limitSel = 20
    try { $limitSel = [int]([string]$cboFinLimit.SelectedItem) } catch { $limitSel = 20 }
    $rows = @(Get-LedgerRecent -Limit $limitSel -Direction $dirSel -Profile $Global:ActiveProfileName)
    $sum = @(Get-LedgerSummary -Profile $Global:ActiveProfileName)
    $totIn = 0.0; $totOut = 0.0
    foreach ($s2 in $sum) {
        if ([string]$s2.Direction -eq "MASUK") { $totIn += [double]$s2.Total }
        else { $totOut += [double]$s2.Total }
    }
    $lblFinEmbedTotals.Text = ("Masuk: {0}   |   Keluar: {1}   |   Netto: {2}" -f (Format-Rupiah $totIn), (Format-Rupiah $totOut), (Format-Rupiah ($totIn - $totOut)))
    if (($totIn - $totOut) -ge 0) { $lblFinEmbedTotals.ForeColor = $ColorSuccess }
    else { $lblFinEmbedTotals.ForeColor = [System.Drawing.Color]::FromArgb(255, 90, 90) }
    if ($rows.Count -eq 0 -and $sum.Count -eq 0) {
        $lblFinEmbedWarn.Text = "Tidak ada data ledger / DB tidak dapat dibuka. Jalankan game dulu (hook ledger menulis saat ada arus uang)."
    } else {
        $lblFinEmbedWarn.Text = ""
    }
    # Neraca
    $lvFinSummary.BeginUpdate()
    $lvFinSummary.Items.Clear()
    $rowNo = 0
    foreach ($s2 in $sum) {
        $rowNo++
        $item = New-Object System.Windows.Forms.ListViewItem([string]$rowNo)
        [void]$item.SubItems.Add([string]$s2.Category)
        [void]$item.SubItems.Add([string]$s2.Direction)
        [void]$item.SubItems.Add([string][int]$s2.Jumlah)
        [void]$item.SubItems.Add((Format-Rupiah ([double]$s2.Total)))
        if ([string]$s2.Direction -eq "MASUK") { $item.ForeColor = $ColorSuccess }
        else { $item.ForeColor = [System.Drawing.Color]::FromArgb(255, 120, 120) }
        [void]$lvFinSummary.Items.Add($item)
    }
    $lvFinSummary.EndUpdate()
    # Buku besar
    $lvFinLedger.BeginUpdate()
    $lvFinLedger.Items.Clear()
    $no = 0
    foreach ($r in $rows) {
        $no++
        $item = New-Object System.Windows.Forms.ListViewItem([string]$no)
        [void]$item.SubItems.Add((ConvertTo-FinLocalTime ([string]$r.TimeIso)))
        [void]$item.SubItems.Add([string]$r.Category)
        [void]$item.SubItems.Add([string]$r.Direction)
        $amt = [double]$r.Amount
        $sign = ""
        if ([string]$r.Direction -eq "KELUAR") { $sign = "-" }
        [void]$item.SubItems.Add(($sign + (Format-Rupiah $amt)))
        $detProp = $r.PSObject.Properties['Detail']
        $det = ""
        if ($null -ne $detProp) { $det = [string]$detProp.Value }
        [void]$item.SubItems.Add($det)
        if ([string]$r.Direction -eq "MASUK") { $item.ForeColor = $ColorSuccess }
        else { $item.ForeColor = [System.Drawing.Color]::FromArgb(255, 120, 120) }
        [void]$lvFinLedger.Items.Add($item)
    }
    $lvFinLedger.EndUpdate()
    # Grup SAHAM / NONSAHAM: summary difilter per grup; transaksi terbaru diambil
    # lebih banyak lalu difilter di PowerShell (Get-LedgerRecent tak punya filter grup).
    if ($null -ne $script:FinGroups) {
        $recentBig = @(Get-LedgerRecent -Limit ([Math]::Max(100, $limitSel * 5)) -Direction $dirSel -Profile $Global:ActiveProfileName)
        foreach ($gName in @('SAHAM', 'NONSAHAM')) {
            $gInfo = $script:FinGroups[$gName]
            $isSaham = ($gName -eq 'SAHAM')
            # Batas maksimal 10 baris per tabel di sub tab grup (ringkasan & transaksi).
            $gSum = @($sum | Where-Object { $isSaham -eq ($script:FinSahamCategories -contains [string]$_.Category) } | Select-Object -First 10)
            $gIn = 0.0; $gOut = 0.0
            foreach ($s2 in $gSum) {
                if ([string]$s2.Direction -eq "MASUK") { $gIn += [double]$s2.Total }
                else { $gOut += [double]$s2.Total }
            }
            $gInfo.Totals.Text = ("Masuk: {0}   |   Keluar: {1}   |   Netto: {2}" -f (Format-Rupiah $gIn), (Format-Rupiah $gOut), (Format-Rupiah ($gIn - $gOut)))
            if (($gIn - $gOut) -ge 0) { $gInfo.Totals.ForeColor = $ColorSuccess }
            else { $gInfo.Totals.ForeColor = [System.Drawing.Color]::FromArgb(255, 90, 90) }
            Fill-FinSummaryList $gInfo.Summary $gSum
            $gRows = @($recentBig | Where-Object { $isSaham -eq ($script:FinSahamCategories -contains [string]$_.Category) } | Select-Object -First ([Math]::Min(10, $limitSel)))
            Fill-FinRecentList $gInfo.Recent $gRows
        }
    }
    $lblFinEmbedStamp.Text = ("Diperbarui " + [DateTime]::Now.ToString("HH:mm:ss") + " (on-demand)")
}

function Show-FinEmbedLauncher($show) {
    $lblFinTitle.Visible = $show
    $rbFinSwitch.Visible = $show
    $rbFinBg.Visible = $show
    $btnFinOpen.Visible = $show
    $lblFinInfo.Visible = $show
    $lblFinInfo2.Visible = $show
    $btnFinEmbed.Visible = $show
    $lblFinEmbedNote.Visible = $show
}

$btnFinEmbed.Add_Click({
    Show-FinEmbedLauncher $false
    $panelFinEmbed.Visible = $true
    Update-FinEmbedData
})
$btnFinEmbedRefresh.Add_Click({ Update-FinEmbedData })
$btnFinEmbedClose.Add_Click({
    $panelFinEmbed.Visible = $false
    Show-FinEmbedLauncher $true
})
$cboFinDirection.Add_SelectedIndexChanged({ Update-FinEmbedData })
$cboFinLimit.Add_SelectedIndexChanged({ Update-FinEmbedData })
# Buka tab Finansial -> isi FinancialGUI langsung tampil + dimuat otomatis (on-demand tiap masuk tab)
$tabFin.Add_Enter({
    Show-FinEmbedLauncher $false
    $panelFinEmbed.Visible = $true
    try { Update-FinEmbedData } catch { }
})

$splitWork = New-Object System.Windows.Forms.SplitContainer
$splitWork.Dock = [System.Windows.Forms.DockStyle]::Fill
$splitWork.Orientation = [System.Windows.Forms.Orientation]::Vertical
$splitWork.Width = 1180
$splitWork.Height = 600
$splitWork.SplitterDistance = 200
$splitWork.IsSplitterFixed = $true
$splitWork.FixedPanel = [System.Windows.Forms.FixedPanel]::Panel1
$splitWork.Panel1MinSize = 200
$splitWork.Panel2MinSize = 500
$tabWork.Controls.Add($splitWork)

# ===== TAB PASAR BARANG & JASA: pasar rumah + developer bangunan pindah ke sini =====
$tabGoods = New-Object System.Windows.Forms.TabPage
$tabGoods.Text = "  Pasar Barang & Jasa  "
$tabGoods.BackColor = $ColorPanel
$tabControl.TabPages.Add($tabGoods)

$splitGoods = New-Object System.Windows.Forms.SplitContainer
$splitGoods.Dock = [System.Windows.Forms.DockStyle]::Fill
$splitGoods.Height = 600
# PENTING: JANGAN set SplitterDistance saat konstruksi - lebar kontrol masih default
# (150px) sehingga nilai di-clamp WinForms jadi salah (bahkan negatif). Nilai 260
# diterapkan lewat hook Resize di bawah, saat kontainer sudah punya lebar nyata.
$splitGoods.Panel1MinSize = 240
$splitGoods.Panel2MinSize = 500
$splitGoods.IsSplitterFixed = $true
$splitGoods.FixedPanel = [System.Windows.Forms.FixedPanel]::Panel1
$tabGoods.Controls.Add($splitGoods)
$script:GoodsSplitApplied = $false
$splitGoods.Add_Resize({
    # Terapkan lebar kolom menu 260px sekali, saat SplitContainer sudah berukuran nyata
    if (-not $script:GoodsSplitApplied -and $splitGoods.Width -ge 800) {
        try { $splitGoods.SplitterDistance = 260; $script:GoodsSplitApplied = $true } catch { }
    }
})

# --- PANEL KIRI: MENU BARANG & JASA ---
$panelGoodsMenu = New-Object System.Windows.Forms.Panel
$panelGoodsMenu.Dock = [System.Windows.Forms.DockStyle]::Fill
$panelGoodsMenu.BackColor = $ColorBg
$splitGoods.Panel1.Controls.Add($panelGoodsMenu)

$btnGoodsMarket = Create-ActionButton "1. Pasar Rumah" 10 10 240 50 $ColorSuccess
$btnGoodsBuild = Create-ActionButton "2. Developer Bangunan" 10 70 240 50 $ColorAccent
$btnGoodsToko = Create-ActionButton "3. Toko Bangunan" 10 130 240 50 $ColorAccent
$btnGoodsPabrik = Create-ActionButton "4. Pabrik" 10 190 240 50 $ColorAccent
$btnGoodsTambang = Create-ActionButton "5. Tambang" 10 250 240 50 $ColorAccent
$btnGoodsWorker = Create-ActionButton "6. Pekerja" 10 310 240 50 $ColorAccent
$lblGoodsSoon = New-Object System.Windows.Forms.Label
$lblGoodsSoon.Text = "Buka usaha: pilih produk/paket. Tambang memiliki produksi dan otomatisasi; harga dapat diatur di AdminGUI."
$lblGoodsSoon.Font = New-Object System.Drawing.Font("Segoe UI", 8)
$lblGoodsSoon.ForeColor = [System.Drawing.Color]::Gray
$lblGoodsSoon.Location = New-Object System.Drawing.Point(10, 375)
$lblGoodsSoon.AutoSize = $false
$lblGoodsSoon.Size = New-Object System.Drawing.Size(240, 110)
$panelGoodsMenu.Controls.Add($lblGoodsSoon)
$panelGoodsMenu.Controls.Add($btnGoodsMarket)
$panelGoodsMenu.Controls.Add($btnGoodsBuild)
$panelGoodsMenu.Controls.Add($btnGoodsToko)
$panelGoodsMenu.Controls.Add($btnGoodsPabrik)
$panelGoodsMenu.Controls.Add($btnGoodsTambang)
$panelGoodsMenu.Controls.Add($btnGoodsWorker)
# Teks menu tampil utuh: font otomatis menyesuaikan lebar tombol
foreach ($b in @($btnGoodsMarket, $btnGoodsBuild, $btnGoodsToko, $btnGoodsPabrik, $btnGoodsTambang, $btnGoodsWorker)) { Set-MenuButtonFont $b }

# --- PANEL KANAN: KONTEN BARANG & JASA ---
$panelGoodsContent = New-Object System.Windows.Forms.Panel
$panelGoodsContent.Dock = [System.Windows.Forms.DockStyle]::Fill
$panelGoodsContent.BackColor = $ColorPanel
$splitGoods.Panel2.Controls.Add($panelGoodsContent)

# Panel BUKA USAHA (urutan 2): toko bangunan / pabrik / tambang milik profil
$panelGoodsOpen = New-Object System.Windows.Forms.Panel
$panelGoodsOpen.Dock = [System.Windows.Forms.DockStyle]::Fill
$panelGoodsOpen.Visible = $false
$panelGoodsContent.Controls.Add($panelGoodsOpen)

$lblGoodsOpenTitle = New-Object System.Windows.Forms.Label
$lblGoodsOpenTitle.Text = "Buka Usaha"
$lblGoodsOpenTitle.Font = New-Object System.Drawing.Font("Segoe UI", 16, [System.Drawing.FontStyle]::Bold)
$lblGoodsOpenTitle.ForeColor = $ColorSuccess
$lblGoodsOpenTitle.Location = New-Object System.Drawing.Point(20, 20)
$lblGoodsOpenTitle.AutoSize = $true
$panelGoodsOpen.Controls.Add($lblGoodsOpenTitle)

$lblGoodsOpenDate = New-Object System.Windows.Forms.Label
$lblGoodsOpenDate.Text = "Tanggal buka: -"
$lblGoodsOpenDate.Font = New-Object System.Drawing.Font("Segoe UI", 10)
$lblGoodsOpenDate.ForeColor = $ColorText
$lblGoodsOpenDate.Location = New-Object System.Drawing.Point(20, 58)
$lblGoodsOpenDate.AutoSize = $true
$panelGoodsOpen.Controls.Add($lblGoodsOpenDate)

$lblGoodsOpenCode = New-Object System.Windows.Forms.Label
$lblGoodsOpenCode.Text = "Kode badan usaha: -"
$lblGoodsOpenCode.Font = New-Object System.Drawing.Font("Segoe UI", 10)
$lblGoodsOpenCode.ForeColor = $ColorText
$lblGoodsOpenCode.Location = New-Object System.Drawing.Point(20, 82)
$lblGoodsOpenCode.AutoSize = $true
$panelGoodsOpen.Controls.Add($lblGoodsOpenCode)

$lblGoodsOpenInfo = New-Object System.Windows.Forms.Label
$lblGoodsOpenInfo.Text = ""
$lblGoodsOpenInfo.Font = New-Object System.Drawing.Font("Segoe UI", 10)
$lblGoodsOpenInfo.Location = New-Object System.Drawing.Point(20, 110)
$lblGoodsOpenInfo.AutoSize = $false
$lblGoodsOpenInfo.Size = New-Object System.Drawing.Size(600, 60)
$panelGoodsOpen.Controls.Add($lblGoodsOpenInfo)

$lblGoodsProduct = New-Object System.Windows.Forms.Label
$lblGoodsProduct.Text = "Pilih produk:"
$lblGoodsProduct.Font = New-Object System.Drawing.Font("Segoe UI", 10)
$lblGoodsProduct.ForeColor = $ColorText
$lblGoodsProduct.Location = New-Object System.Drawing.Point(20, 180)
$lblGoodsProduct.AutoSize = $true
$panelGoodsOpen.Controls.Add($lblGoodsProduct)

$cboGoodsProduct = New-Object System.Windows.Forms.ComboBox
$cboGoodsProduct.DropDownStyle = [System.Windows.Forms.ComboBoxStyle]::DropDownList
$cboGoodsProduct.Location = New-Object System.Drawing.Point(100, 176)
$cboGoodsProduct.Size = New-Object System.Drawing.Size(500, 24)
$panelGoodsOpen.Controls.Add($cboGoodsProduct)

$lblGoodsChain = New-Object System.Windows.Forms.Label
$lblGoodsChain.Text = "Rantai pasok: -"
$lblGoodsChain.Font = New-Object System.Drawing.Font("Segoe UI", 9)
$lblGoodsChain.ForeColor = $ColorAccent
$lblGoodsChain.Location = New-Object System.Drawing.Point(20, 215)
$lblGoodsChain.AutoSize = $false
$lblGoodsChain.Size = New-Object System.Drawing.Size(600, 55)
$panelGoodsOpen.Controls.Add($lblGoodsChain)

$lblGoodsOpenOwned = New-Object System.Windows.Forms.Label
$lblGoodsOpenOwned.Text = ""
$lblGoodsOpenOwned.Font = New-Object System.Drawing.Font("Segoe UI", 10)
$lblGoodsOpenOwned.ForeColor = [System.Drawing.Color]::Gray
$lblGoodsOpenOwned.Location = New-Object System.Drawing.Point(20, 285)
$lblGoodsOpenOwned.AutoSize = $false
$lblGoodsOpenOwned.Size = New-Object System.Drawing.Size(600, 60)
$panelGoodsOpen.Controls.Add($lblGoodsOpenOwned)

$btnGoodsOpen = Create-ActionButton "Buka Usaha" 20 370 180 40 $ColorSuccess
$panelGoodsOpen.Controls.Add($btnGoodsOpen)

$panelGoodsMine = New-Object System.Windows.Forms.Panel
$panelGoodsMine.Dock = [System.Windows.Forms.DockStyle]::Fill
$panelGoodsMine.Visible = $false
$panelGoodsContent.Controls.Add($panelGoodsMine)

$lblMineTitle = New-Object System.Windows.Forms.Label
$lblMineTitle.Text = "TAMBANG"
$lblMineTitle.Font = New-Object System.Drawing.Font("Segoe UI", 16, [System.Drawing.FontStyle]::Bold)
$lblMineTitle.ForeColor = $ColorSuccess
$lblMineTitle.Location = New-Object System.Drawing.Point(20, 20)
$lblMineTitle.AutoSize = $true
$panelGoodsMine.Controls.Add($lblMineTitle)

$lblMineStatus = New-Object System.Windows.Forms.Label
$lblMineStatus.Text = "Saldo: - | Gudang: -"
$lblMineStatus.Font = New-Object System.Drawing.Font("Segoe UI", 11, [System.Drawing.FontStyle]::Bold)
$lblMineStatus.ForeColor = $ColorText
$lblMineStatus.Location = New-Object System.Drawing.Point(20, 60)
$lblMineStatus.AutoSize = $true
$panelGoodsMine.Controls.Add($lblMineStatus)

$lblMineMeta = New-Object System.Windows.Forms.Label
$lblMineMeta.Text = "Memuat data tambang..."
$lblMineMeta.Font = New-Object System.Drawing.Font("Segoe UI", 9)
$lblMineMeta.ForeColor = [System.Drawing.Color]::Gray
$lblMineMeta.Location = New-Object System.Drawing.Point(20, 90)
$lblMineMeta.AutoSize = $true
$panelGoodsMine.Controls.Add($lblMineMeta)

$lblMineChain = New-Object System.Windows.Forms.Label
$lblMineChain.Text = "Memuat rantai pasok..."
$lblMineChain.Font = New-Object System.Drawing.Font("Segoe UI", 9)
$lblMineChain.ForeColor = $ColorAccent
$lblMineChain.Location = New-Object System.Drawing.Point(20, 120)
$lblMineChain.AutoSize = $false
$lblMineChain.Size = New-Object System.Drawing.Size(600, 40)
$panelGoodsMine.Controls.Add($lblMineChain)

$Global:MiningStageLabels = @()
$Global:MiningProduceButtons = @()
$Global:MiningUpgradeButtons = @()
for ($i = 0; $i -lt 3; $i++) {
    $y = 170 + ($i * 90)
    $stageLabel = New-Object System.Windows.Forms.Label
    $stageLabel.Text = ("Stage {0}" -f ($i + 1))
    $stageLabel.Font = New-Object System.Drawing.Font("Segoe UI", 10)
    $stageLabel.ForeColor = $ColorText
    $stageLabel.Location = New-Object System.Drawing.Point(20, $y)
    $stageLabel.AutoSize = $false
    $stageLabel.Size = New-Object System.Drawing.Size(400, 50)
    $panelGoodsMine.Controls.Add($stageLabel)
    $Global:MiningStageLabels += $stageLabel

    $produceButton = Create-ActionButton "PRODUKSI" 430 $y 130 32 $ColorAccent
    $produceButton.Tag = $i
    $produceButton.Add_Click({ Invoke-MiningProduction $Global:MiningCurrentKey ([int]$this.Tag) })
    $panelGoodsMine.Controls.Add($produceButton)
    $Global:MiningProduceButtons += $produceButton

    $upgradeButton = Create-ActionButton "UPGRADE" 430 ($y + 36) 130 32 $ColorSuccess
    $upgradeButton.Tag = $i
    $upgradeButton.Add_Click({ Invoke-MiningUpgrade $Global:MiningCurrentKey ([int]$this.Tag) })
    $panelGoodsMine.Controls.Add($upgradeButton)
    $Global:MiningUpgradeButtons += $upgradeButton
}

$btnMineAutomation = Create-ActionButton "BUKA OTOMATISASI" 20 450 320 40 $ColorWarn
$btnMineAutomation.Add_Click({ Invoke-MiningAutomation $Global:MiningCurrentKey })
$panelGoodsMine.Controls.Add($btnMineAutomation)

$btnMineSell = Create-ActionButton "JUAL HASIL" 360 450 180 40 $ColorSuccess
$btnMineSell.Add_Click({ Invoke-MiningSell $Global:MiningCurrentKey })
$panelGoodsMine.Controls.Add($btnMineSell)

$lblMineAutomation = New-Object System.Windows.Forms.Label
$lblMineAutomation.Font = New-Object System.Drawing.Font("Segoe UI", 9)
$lblMineAutomation.ForeColor = [System.Drawing.Color]::Gray
$lblMineAutomation.Location = New-Object System.Drawing.Point(20, 505)
$lblMineAutomation.AutoSize = $false
$lblMineAutomation.Size = New-Object System.Drawing.Size(600, 40)
$panelGoodsMine.Controls.Add($lblMineAutomation)

$Global:MiningControls = @{
    Title = $lblMineTitle
    Status = $lblMineStatus
    Meta = $lblMineMeta
    Chain = $lblMineChain
    AutomationButton = $btnMineAutomation
    AutomationLabel = $lblMineAutomation
    SellButton = $btnMineSell
}

$panelGoodsFactory = New-Object System.Windows.Forms.Panel
$panelGoodsFactory.Dock = [System.Windows.Forms.DockStyle]::Fill
$panelGoodsFactory.Visible = $false
$panelGoodsContent.Controls.Add($panelGoodsFactory)

$lblFactoryTitle = New-Object System.Windows.Forms.Label
$lblFactoryTitle.Text = "PABRIK HEBEL"
$lblFactoryTitle.Font = New-Object System.Drawing.Font("Segoe UI", 16, [System.Drawing.FontStyle]::Bold)
$lblFactoryTitle.ForeColor = $ColorSuccess
$lblFactoryTitle.Location = New-Object System.Drawing.Point(20, 20)
$lblFactoryTitle.AutoSize = $true
$panelGoodsFactory.Controls.Add($lblFactoryTitle)

$lblFactoryStatus = New-Object System.Windows.Forms.Label
$lblFactoryStatus.Text = "Saldo: - | Gudang pabrik: -"
$lblFactoryStatus.Font = New-Object System.Drawing.Font("Segoe UI", 11, [System.Drawing.FontStyle]::Bold)
$lblFactoryStatus.ForeColor = $ColorText
$lblFactoryStatus.Location = New-Object System.Drawing.Point(20, 60)
$lblFactoryStatus.AutoSize = $true
$panelGoodsFactory.Controls.Add($lblFactoryStatus)

$lblFactoryMeta = New-Object System.Windows.Forms.Label
$lblFactoryMeta.Text = "Memuat data pabrik..."
$lblFactoryMeta.Font = New-Object System.Drawing.Font("Segoe UI", 9)
$lblFactoryMeta.ForeColor = [System.Drawing.Color]::Gray
$lblFactoryMeta.Location = New-Object System.Drawing.Point(20, 90)
$lblFactoryMeta.AutoSize = $true
$panelGoodsFactory.Controls.Add($lblFactoryMeta)

$lblFactoryChain = New-Object System.Windows.Forms.Label
$lblFactoryChain.Text = "Memuat rantai pasok..."
$lblFactoryChain.Font = New-Object System.Drawing.Font("Segoe UI", 9)
$lblFactoryChain.ForeColor = $ColorAccent
$lblFactoryChain.Location = New-Object System.Drawing.Point(20, 120)
$lblFactoryChain.AutoSize = $false
$lblFactoryChain.Size = New-Object System.Drawing.Size(600, 40)
$panelGoodsFactory.Controls.Add($lblFactoryChain)

$Global:FactoryCurrentKey = ""
$Global:FactoryStageLabels = @()
$Global:FactoryProduceButtons = @()
$Global:FactoryUpgradeButtons = @()
for ($i = 0; $i -lt 2; $i++) {
    $stageIndex = $i + 1
    $y = 170 + ($i * 90)
    $stageLabel = New-Object System.Windows.Forms.Label
    $stageLabel.Text = ("Stage {0}" -f $stageIndex)
    $stageLabel.Font = New-Object System.Drawing.Font("Segoe UI", 10)
    $stageLabel.ForeColor = $ColorText
    $stageLabel.Location = New-Object System.Drawing.Point(20, $y)
    $stageLabel.AutoSize = $false
    $stageLabel.Size = New-Object System.Drawing.Size(400, 50)
    $panelGoodsFactory.Controls.Add($stageLabel)
    $Global:FactoryStageLabels += $stageLabel

    $produceButton = Create-ActionButton "PRODUKSI" 430 $y 130 32 $ColorAccent
    $produceButton.Tag = $stageIndex
    $produceButton.Add_Click({ Invoke-MiningProduction $Global:FactoryCurrentKey ([int]$this.Tag) })
    $panelGoodsFactory.Controls.Add($produceButton)
    $Global:FactoryProduceButtons += $produceButton

    $upgradeButton = Create-ActionButton "UPGRADE" 430 ($y + 36) 130 32 $ColorSuccess
    $upgradeButton.Tag = $stageIndex
    $upgradeButton.Add_Click({ Invoke-MiningUpgrade $Global:FactoryCurrentKey ([int]$this.Tag) })
    $panelGoodsFactory.Controls.Add($upgradeButton)
    $Global:FactoryUpgradeButtons += $upgradeButton
}

$Global:FactoryControls = @{
    Title = $lblFactoryTitle
    Status = $lblFactoryStatus
    Meta = $lblFactoryMeta
    Chain = $lblFactoryChain
}

$Global:GoodsOpenJenis = ""
function Show-GoodsPanel($panel) {
    $panelBuild.Visible = $false
    $panelMarket.Visible = $false
    $panelGoodsOpen.Visible = $false
    $panelGoodsMine.Visible = $false
    $panelGoodsFactory.Visible = $false
    $panelWorker.Visible = $false
    $panel.Visible = $true
    $Global:GoodsPanelLast = $panel
}

function New-BuildContentDialog($Title, $Width, $Height, $Content) {
    $dlg = New-Object System.Windows.Forms.Form
    $dlg.Text = $Title
    $dlg.ClientSize = New-Object System.Drawing.Size($Width, $Height)
    $dlg.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $dlg.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $dlg.MaximizeBox = $false
    $dlg.MinimizeBox = $false
    $dlg.ShowInTaskbar = $false
    $dlg.BackColor = $ColorPanel
    $dlg.ForeColor = $ColorText
    $Content.Dock = [System.Windows.Forms.DockStyle]::Fill
    $Content.BackColor = $ColorPanel
    $dlg.Controls.Add($Content)
    return $dlg
}

function Show-BuildDialog {
    if ($null -eq $Global:GameState) { return }
    Update-BuildUI
    $dlg = New-BuildContentDialog "Membangun Rumah" 680 200 $panelBuildControls
    $previousDialogOpen = [bool]$Global:UIDialogOpen
    $Global:UIDialogOpen = $true
    try { [void]$dlg.ShowDialog($form) }
    finally {
        $Global:UIDialogOpen = $previousDialogOpen
        try { $dlg.Controls.Remove($panelBuildControls) } catch { }
        try { $dlg.Dispose() } catch { }
        try { Update-BuildUI } catch { }
    }
}

function Show-MaterialDialog {
    if ($null -eq $Global:GameState) { return }
    Update-BuildUI
    $dlg = New-BuildContentDialog "Bahan Bangunan" 720 190 $panelMaterialControls
    $previousDialogOpen = [bool]$Global:UIDialogOpen
    $Global:UIDialogOpen = $true
    try { [void]$dlg.ShowDialog($form) }
    finally {
        $Global:UIDialogOpen = $previousDialogOpen
        try { $dlg.Controls.Remove($panelMaterialControls) } catch { }
        try { $dlg.Dispose() } catch { }
        try { Update-BuildUI } catch { }
    }
}

# --- Data usaha per-profil: disimpan di GameState.Meta (ikut save profil + cermin SQLite) ---
function Get-GoodsBusinesses {
    $raw = Get-MetaValue "GoodsBusinesses"
    if ($null -eq $raw) { return @() }
    if ($raw -isnot [string]) { return @($raw) }
    if ([string]::IsNullOrWhiteSpace($raw)) { return @() }
    try {
        $parsed = ConvertFrom-Json -InputObject $raw
        if ($null -eq $parsed) { return @() }
        return @($parsed)
    } catch { return @() }
}

function Set-GoodsBusinesses($list) {
    try {
        if ($null -ne $Global:GameState) { $null = Ensure-GameStateShape $Global:GameState }
        $json = ConvertTo-Json -InputObject @($list) -Depth 20 -Compress
        Set-MetaValue "GoodsBusinesses" $json
    } catch { }
}

function Get-GoodsJenisLabel([string]$jenis) {
    if ($jenis -eq "TOKO") { return "Toko Bangunan" }
    if ($jenis -eq "PABRIK") { return "Pabrik" }
    if ($jenis -eq "TAMBANG") { return "Tambang" }
    return $jenis
}

function Get-GoodsBiayaBuka([string]$jenis,[string]$produk = '') {
    if ($jenis -eq 'TAMBANG' -and $produk -ne '') {
        $package = Get-MiningPackageByProduct $produk
        if ($null -ne $package) { return [double](Get-Cfg $package.CostKey 8000000.0) }
    }
    return (Get-Cfg ("Goods_" + $jenis + "BiayaBuka") 1000000.0)
}

function Get-GoodsProductOptions([string]$jenis) {
    if ($jenis -eq 'TAMBANG') {
        $names = @()
        foreach ($p in @(Get-MiningPackages)) { $names += $p.Name }
        return $names
    }
    if ($jenis -eq 'PABRIK') { return @('Hebel', 'Semen', 'Rangka Baja') }
    if ($jenis -eq 'TOKO') { return @('Hebel', 'Semen', 'Besi Diameter 8 mm', 'Besi Diameter 10 mm', 'Besi Diameter 12 mm', 'Pasir', 'Rangka Baja') }
    return @()
}

function Get-GoodsProductSource([string]$produk) {
    if ([string]::IsNullOrWhiteSpace($produk)) { return 'PABRIK' }
    if ($produk -eq 'Pasir') { return 'TAMBANG' }
    if ($produk.StartsWith('Besi Diameter')) { return 'TAMBANG' }
    return 'PABRIK'
}

function Get-GoodsSupplyChain([string]$jenis,[string]$produk) {
    if ([string]::IsNullOrWhiteSpace($produk)) { return '' }
    if ($jenis -eq 'TAMBANG') {
        $package = Get-MiningPackageByProduct $produk
        if ($null -ne $package) { return $package.Chain }
    }
    $source = $jenis
    if ($jenis -eq 'TOKO') { $source = Get-GoodsProductSource $produk }
    $sourceLabel = 'Pabrik'
    if ($source -eq 'TAMBANG') { $sourceLabel = 'Tambang' }
    return ($sourceLabel + ' ' + $produk + ' -> Toko Bangunan -> Developer Bangunan')
}

function Get-GoodsBusinessCode([string]$jenis,[string]$profile,[int]$sequence,[DateTime]$openedAt) {
    $safeProfile = $profile -replace '[^A-Za-z0-9]', ''
    $safeProfile = $safeProfile.ToUpper()
    if ($safeProfile -eq '') { $safeProfile = 'PROFIL' }
    $stamp = $openedAt.ToString('yyyyMMddHHmmss')
    return ('BU-{0}-{1}-{2}-{3}' -f $jenis, $stamp, $safeProfile, $sequence)
}

function Get-GoodsBusinessDateText($entry) {
    $opened = [string](Get-EntryField $entry 'OpenedAt')
    if ([string]::IsNullOrWhiteSpace($opened)) { return '-' }
    try {
        $dt = [DateTime]::Parse($opened, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
        return $dt.ToLocalTime().ToString('dd/MM/yyyy HH:mm')
    } catch { return $opened }
}

function Set-GoodsProductOptions([string]$jenis,[string]$selectedProduct = '') {
    $cboGoodsProduct.Items.Clear()
    foreach ($p in @(Get-GoodsProductOptions $jenis)) { [void]$cboGoodsProduct.Items.Add($p) }
    $cboGoodsProduct.SelectedIndex = -1
    try { if ($selectedProduct -ne '') { $cboGoodsProduct.SelectedItem = $selectedProduct } } catch { }
}

function Update-GoodsOpenButton {
    $jenis = [string]$Global:GoodsOpenJenis
    $owned = @(Get-GoodsBusinesses | Where-Object { [string](Get-EntryField $_ 'Jenis') -eq $jenis })
    $cash = 0.0
    try { $cash = [double]$Global:GameState.Player.Money } catch { }
    $produk = [string]$cboGoodsProduct.SelectedItem
    $biaya = Get-GoodsBiayaBuka $jenis $produk
    $btnGoodsOpen.Enabled = ($owned.Count -eq 0 -and $cash -ge $biaya -and $cboGoodsProduct.SelectedIndex -ge 0)
}

function Update-GoodsChainUi {
    $produk = [string]$cboGoodsProduct.SelectedItem
    if ([string]::IsNullOrWhiteSpace($produk)) { $lblGoodsChain.Text = 'Rantai pasok: pilih produk' }
    else { $lblGoodsChain.Text = 'Rantai pasok: ' + (Get-GoodsSupplyChain $Global:GoodsOpenJenis $produk) }
    if ($Global:GoodsOpenJenis -eq 'TAMBANG') {
        $cash = 0.0
        try { $cash = [double]$Global:GameState.Player.Money } catch { }
        if ([string]::IsNullOrWhiteSpace($produk)) {
            $lblGoodsOpenInfo.Text = "Pilih paket tambang. Harga buka mengikuti paket yang dipilih."
        } else {
            $biaya = Get-GoodsBiayaBuka $Global:GoodsOpenJenis $produk
            $lblGoodsOpenInfo.Text = ("Paket: {0}`nHarga buka: Rp {1:N0}`nCash Anda: Rp {2:N0}" -f $produk, $biaya, $cash)
        }
    }
    Update-GoodsOpenButton
}

function Get-GoodsLastStageText($entry) {
    $current = [string](Get-EntryField $entry 'CurrentStage')
    if ([string]::IsNullOrWhiteSpace($current)) { $current = [string](Get-EntryField $entry 'LastStage') }
    if (-not [string]::IsNullOrWhiteSpace($current)) { return $current }
    $stored = Get-EntryField $entry 'Stages'
    if ($null -ne $stored) {
        $stages = @($stored)
        if ($stages.Count -gt 0) {
            $last = $stages[$stages.Count - 1]
            $name = [string](Get-EntryField $last 'Name')
            if (-not [string]::IsNullOrWhiteSpace($name)) {
                $level = [int](Get-EntryField $last 'Level')
                if ($level -gt 0) { return ($name + ' (Lv.' + $level + ')') }
                return $name
            }
        }
    }
    return 'Usaha aktif'
}

function Show-GoodsActiveUi($entry) {
    $jenis = [string](Get-EntryField $entry 'Jenis')
    if ([string]::IsNullOrWhiteSpace($jenis)) { $jenis = [string]$Global:GoodsOpenJenis }
    $lbl = Get-GoodsJenisLabel $jenis
    $product = [string](Get-EntryField $entry 'Produk')
    if ([string]::IsNullOrWhiteSpace($product)) { $product = '-' }
    $chain = [string](Get-EntryField $entry 'RantaiPasok')
    if ([string]::IsNullOrWhiteSpace($chain) -and $product -ne '-') { $chain = Get-GoodsSupplyChain $jenis $product }
    if ([string]::IsNullOrWhiteSpace($chain)) { $chain = '-' }
    $code = [string](Get-EntryField $entry 'KodeBadanUsaha')
    if ([string]::IsNullOrWhiteSpace($code)) { $code = '-' }
    $Global:GoodsOpenJenis = $jenis
    $lblGoodsOpenTitle.Text = ($lbl + ' (AKTIF)')
    $lblGoodsOpenDate.Text = 'Tanggal buka: ' + (Get-GoodsBusinessDateText $entry)
    $lblGoodsOpenCode.Text = 'Kode badan usaha: ' + $code
    $lblGoodsOpenInfo.Text = ("Produk: {0}`nTahap terakhir: {1}" -f $product, (Get-GoodsLastStageText $entry))
    $lblGoodsChain.Text = 'Rantai pasok: ' + $chain
    $lblGoodsProduct.Visible = $false
    $cboGoodsProduct.Visible = $false
    $lblGoodsOpenOwned.Visible = $false
    $btnGoodsOpen.Visible = $false
    $btnGoodsOpen.Enabled = $false
}

function Show-HebelFactoryBusiness($entry) {
    if ($null -eq $entry) { return }
    $package = Get-HebelFactoryPackage $entry
    if ($null -eq $package) {
        Show-GoodsPanel $panelGoodsOpen
        Show-GoodsActiveUi $entry
        return
    }
    $changed = Initialize-HebelFactoryBusiness $entry
    if ($changed) { Save-MiningBusiness $entry }
    Show-GoodsPanel $panelGoodsFactory
    Update-HebelFactoryUi $entry
}

function Set-GoodsOpenUi([string]$jenis) {
    $Global:GoodsOpenJenis = $jenis
    $owned = @(Get-GoodsBusinesses | Where-Object { [string](Get-EntryField $_ 'Jenis') -eq $jenis })
    if ($owned.Count -gt 0) {
        if ($jenis -eq 'PABRIK') {
            $factoryPackage = Get-HebelFactoryPackage $owned[0]
            if ($null -ne $factoryPackage) {
                Show-HebelFactoryBusiness $owned[0]
                return
            }
        }
        if ($jenis -eq 'TAMBANG') {
            Show-GoodsPanel $panelGoodsMine
            Update-MiningUi $owned[0]
        } else {
            Show-GoodsPanel $panelGoodsOpen
            Show-GoodsActiveUi $owned[0]
        }
        return
    }
    $lbl = Get-GoodsJenisLabel $jenis
    $biaya = Get-GoodsBiayaBuka $jenis
    $cash = 0.0
    try { $cash = [double]$Global:GameState.Player.Money } catch { }
    $lblGoodsOpenTitle.Text = ("Buka Usaha - " + $lbl)
    $lblGoodsOpenInfo.Text = ("Biaya buka : Rp {0:N0}`nCash Anda : Rp {1:N0}`nMaksimal 1 usaha per jenis per profil. Biaya diatur di konfigurasi (Goods_{2}BiayaBuka)." -f $biaya, $cash, $jenis)
    $lblGoodsOpenDate.Text = 'Tanggal buka: belum dibuka'
    $lblGoodsOpenCode.Text = 'Kode badan usaha: dibuat otomatis saat buka'
    $lblGoodsOpenOwned.Text = ("Usaha Anda (" + $lbl + "): belum ada")
    $lblGoodsProduct.Visible = $true
    $cboGoodsProduct.Visible = $true
    $lblGoodsOpenOwned.Visible = $true
    $btnGoodsOpen.Visible = $true
    Set-GoodsProductOptions $jenis
    $cboGoodsProduct.Enabled = $true
    Update-GoodsChainUi
}

# Buka usaha baru: bayar biaya cash (config), simpan ke profil, umumkan
function Open-GoodsBusiness {
    $jenis = [string]$Global:GoodsOpenJenis
    if ([string]::IsNullOrWhiteSpace($jenis)) { return }
    if (-not ($jenis -eq "TOKO" -or $jenis -eq "PABRIK" -or $jenis -eq "TAMBANG")) { return }
    $lbl = Get-GoodsJenisLabel $jenis
    $owned = @(Get-GoodsBusinesses | Where-Object { [string](Get-EntryField $_ 'Jenis') -eq $jenis })
    if ($owned.Count -gt 0) {
        Set-GoodsOpenUi $jenis
        return
    }
    $produk = [string]$cboGoodsProduct.SelectedItem
    if ([string]::IsNullOrWhiteSpace($produk)) {
        [System.Windows.Forms.MessageBox]::Show("Pilih produk dahulu sebelum membuka usaha.") | Out-Null
        return
    }
    $validProduct = $false
    foreach ($p in @(Get-GoodsProductOptions $jenis)) { if ($p -eq $produk) { $validProduct = $true; break } }
    if (-not $validProduct) {
        [System.Windows.Forms.MessageBox]::Show(("Produk tidak valid untuk " + $lbl + ".")) | Out-Null
        return
    }
    $biaya = Get-GoodsBiayaBuka $jenis $produk
    $cash = 0.0
    try { $cash = [double]$Global:GameState.Player.Money } catch { }
    if ($cash -lt $biaya) {
        [System.Windows.Forms.MessageBox]::Show(("Cash kurang. Butuh Rp {0:N0}, cash Anda Rp {1:N0}." -f $biaya, $cash)) | Out-Null
        return
    }
    $chain = Get-GoodsSupplyChain $jenis $produk
    $confirmText = ("Buka " + $lbl + " untuk " + $produk + " dengan biaya Rp {0:N0}?" -f $biaya) + "`n" + $chain
    $conf = [System.Windows.Forms.MessageBox]::Show($confirmText, "Konfirmasi Buka Usaha", [System.Windows.Forms.MessageBoxButtons]::YesNo)
    if ($conf -ne [System.Windows.Forms.DialogResult]::Yes) { return }
    $list = @(Get-GoodsBusinesses)
    $no = $list.Count + 1
    $nama = ("{0} {1} #{2}" -f $lbl, $Global:ActiveProfileName, $no)
    $openedAt = [DateTime]::UtcNow
    $code = Get-GoodsBusinessCode $jenis $Global:ActiveProfileName $no $openedAt
    $entry = [pscustomobject]@{
        Jenis = $jenis
        Nama = $nama
        KodeBadanUsaha = $code
        OpenedAt = $openedAt.ToString("o")
        Produk = $produk
        RantaiPasok = $chain
    }
    if ($jenis -eq 'TAMBANG') {
        $package = Get-MiningPackageByProduct $produk
        if ($null -ne $package) {
            Set-MiningEntryField $entry 'Paket' $package.Id
            Set-MiningEntryField $entry 'Warehouse' 0.0
            Set-MiningEntryField $entry 'Capacity' ([double](Get-Cfg 'Mining_WarehouseCapacity' 500.0))
            $mineStages = @(New-MiningStages $package)
            Set-MiningEntryField $entry 'Stages' $mineStages
            Set-MiningEntryField $entry 'AutoEnabled' $false
        }
    }
    $factoryPackage = $null
    if ($jenis -eq 'PABRIK') {
        $factoryPackage = Get-HebelFactoryPackage $entry
        if ($null -ne $factoryPackage) { $null = Initialize-HebelFactoryBusiness $entry }
    }
    $newList = @()
    foreach ($b in $list) { $newList += $b }
    $newList += $entry
    Set-GoodsBusinesses $newList
    Add-PlayerMoney (-$biaya) "BukaUsaha" ("buka " + $jenis + " - " + $nama + " | kode " + $code + " | produk " + $produk)
    Save-GameData
    try { Add-SeAnnouncement ("Profil {0} membuka usaha {1} ({2}) - biaya Rp {3:N0}" -f $Global:ActiveProfileName, $lbl, $nama, $biaya) } catch { }
    if ($jenis -eq 'TAMBANG') {
        Show-GoodsPanel $panelGoodsMine
        Update-MiningUi $entry
    } elseif ($null -ne $factoryPackage) {
        Show-HebelFactoryBusiness $entry
    } else {
        Show-GoodsPanel $panelGoodsOpen
        Show-GoodsActiveUi $entry
    }
    try { Update-WorkStatsUI } catch { }
}

# --- PANEL KIRI: MENU ---
$panelMenu = New-Object System.Windows.Forms.Panel
$panelMenu.Dock = [System.Windows.Forms.DockStyle]::Fill
$panelMenu.BackColor = $ColorBg
$splitWork.Panel1.Controls.Add($panelMenu)

$btnMenuStat = Create-ActionButton "0. Statistik Kerja" 10 10 180 50 $ColorSuccess
$btnMenuMath = Create-ActionButton "1. Matematika" 10 70 180 50 $ColorAccent
$btnMenuType = Create-ActionButton "2. Ketik Ulang" 10 130 180 50 $ColorAccent
$btnMenuContract = Create-ActionButton "3. Kontrak Harian" 10 190 180 50 $ColorAccent
$lblMenuCash = New-Object System.Windows.Forms.Label
$lblMenuCash.Text = "Cash: Rp 0"
$lblMenuCash.Font = New-Object System.Drawing.Font("Segoe UI", 10, [System.Drawing.FontStyle]::Bold)
$lblMenuCash.ForeColor = $ColorSuccess
$lblMenuCash.Location = New-Object System.Drawing.Point(10, 250)
$lblMenuCash.AutoSize = $true
$panelMenu.Controls.Add($lblMenuCash)
$panelMenu.Controls.Add($btnMenuStat)
$panelMenu.Controls.Add($btnMenuMath)
$panelMenu.Controls.Add($btnMenuType)
$panelMenu.Controls.Add($btnMenuContract)
foreach ($b in @($btnMenuStat, $btnMenuMath, $btnMenuType, $btnMenuContract)) { Set-MenuButtonFont $b }

# --- PANEL KANAN: KONTEN ---
$panelContent = New-Object System.Windows.Forms.Panel
$panelContent.Dock = [System.Windows.Forms.DockStyle]::Fill
$panelContent.BackColor = $ColorPanel
$splitWork.Panel2.Controls.Add($panelContent)

# --- SUB-PANEL STATISTIK KERJA ---
$panelStat = New-Object System.Windows.Forms.Panel
$panelStat.Dock = [System.Windows.Forms.DockStyle]::Fill
$panelStat.Visible = $false
$panelContent.Controls.Add($panelStat)

$lblStatTitle = New-Object System.Windows.Forms.Label
$lblStatTitle.Text = "Statistik Kerja"
$lblStatTitle.Font = New-Object System.Drawing.Font("Segoe UI", 16, [System.Drawing.FontStyle]::Bold)
$lblStatTitle.ForeColor = $ColorSuccess
$lblStatTitle.Location = New-Object System.Drawing.Point(20, 30)
$lblStatTitle.AutoSize = $true
$panelStat.Controls.Add($lblStatTitle)

$lblStatMath = New-Object System.Windows.Forms.Label
$lblStatMath.Text = "Matematika: -"
$lblStatMath.Font = New-Object System.Drawing.Font("Segoe UI", 12)
$lblStatMath.Location = New-Object System.Drawing.Point(20, 100)
$lblStatMath.AutoSize = $true
$panelStat.Controls.Add($lblStatMath)

$lblStatType = New-Object System.Windows.Forms.Label
$lblStatType.Text = "Ketik Ulang: -"
$lblStatType.Font = New-Object System.Drawing.Font("Segoe UI", 12)
$lblStatType.Location = New-Object System.Drawing.Point(20, 135)
$lblStatType.AutoSize = $true
$panelStat.Controls.Add($lblStatType)

$lblStatBuild = New-Object System.Windows.Forms.Label
$lblStatBuild.Text = "Bangunan: -"
$lblStatBuild.Font = New-Object System.Drawing.Font("Segoe UI", 12)
$lblStatBuild.Location = New-Object System.Drawing.Point(20, 170)
$lblStatBuild.AutoSize = $true
$panelStat.Controls.Add($lblStatBuild)

$lblStatTotal = New-Object System.Windows.Forms.Label
$lblStatTotal.Text = "Total penghasilan kerja: Rp 0"
$lblStatTotal.Font = New-Object System.Drawing.Font("Segoe UI", 14, [System.Drawing.FontStyle]::Bold)
$lblStatTotal.ForeColor = [System.Drawing.Color]::Orange
$lblStatTotal.Location = New-Object System.Drawing.Point(20, 220)
$lblStatTotal.AutoSize = $true
$panelStat.Controls.Add($lblStatTotal)

# --- SUB-PANEL KONTRAK HARIAN ---
$panelContract = New-Object System.Windows.Forms.Panel
$panelContract.Dock = [System.Windows.Forms.DockStyle]::Fill
$panelContract.Visible = $false
$panelContent.Controls.Add($panelContract)

$lblContractTitle = New-Object System.Windows.Forms.Label
$lblContractTitle.Text = "Kontrak Harian"
$lblContractTitle.Font = New-Object System.Drawing.Font("Segoe UI", 16, [System.Drawing.FontStyle]::Bold)
$lblContractTitle.ForeColor = $ColorSuccess
$lblContractTitle.Location = New-Object System.Drawing.Point(20, 30)
$lblContractTitle.AutoSize = $true
$panelContract.Controls.Add($lblContractTitle)

$lblContract1 = New-Object System.Windows.Forms.Label
$lblContract1.Text = "-"
$lblContract1.Font = New-Object System.Drawing.Font("Segoe UI", 12)
$lblContract1.Location = New-Object System.Drawing.Point(20, 100)
$lblContract1.AutoSize = $true
$panelContract.Controls.Add($lblContract1)

$btnClaim1 = Create-ActionButton "Klaim" 560 96 150 35 $ColorSuccess
$panelContract.Controls.Add($btnClaim1)

$lblContract2 = New-Object System.Windows.Forms.Label
$lblContract2.Text = "-"
$lblContract2.Font = New-Object System.Drawing.Font("Segoe UI", 12)
$lblContract2.Location = New-Object System.Drawing.Point(20, 140)
$lblContract2.AutoSize = $true
$panelContract.Controls.Add($lblContract2)

$btnClaim2 = Create-ActionButton "Klaim" 560 136 150 35 $ColorSuccess
$panelContract.Controls.Add($btnClaim2)

$lblContract3 = New-Object System.Windows.Forms.Label
$lblContract3.Text = "-"
$lblContract3.Font = New-Object System.Drawing.Font("Segoe UI", 12)
$lblContract3.Location = New-Object System.Drawing.Point(20, 180)
$lblContract3.AutoSize = $true
$panelContract.Controls.Add($lblContract3)

$btnClaim3 = Create-ActionButton "Klaim" 560 176 150 35 $ColorSuccess
$panelContract.Controls.Add($btnClaim3)

$lblContractWib = New-Object System.Windows.Forms.Label
$lblContractWib.Text = "Sekarang (WIB): --:--:--"
$lblContractWib.Font = New-Object System.Drawing.Font("Consolas", 11, [System.Drawing.FontStyle]::Bold)
$lblContractWib.ForeColor = $ColorAccent
$lblContractWib.Location = New-Object System.Drawing.Point(20, 60)
$lblContractWib.AutoSize = $true
$panelContract.Controls.Add($lblContractWib)

$lblContractNote = New-Object System.Windows.Forms.Label
$lblContractNote.Text = "Kontrak baru tiap hari (pukul 00:00 UTC = 07:00 WIB). Bonus selesai cepat jika semua kontrak diklaim sebelum pukul 09.00 WIB (lihat AdminGUI)."
$lblContractNote.ForeColor = [System.Drawing.Color]::Gray
$lblContractNote.Location = New-Object System.Drawing.Point(20, 230)
$lblContractNote.AutoSize = $true
$panelContract.Controls.Add($lblContractNote)

# --- SUB-PANEL PEKERJA ---
$panelWorker = New-Object System.Windows.Forms.Panel
$panelWorker.Dock = [System.Windows.Forms.DockStyle]::Fill
$panelWorker.Visible = $false
$panelContent.Controls.Add($panelWorker)

$lblWorkerTitle = New-Object System.Windows.Forms.Label
$lblWorkerTitle.Text = "Pekerja"
$lblWorkerTitle.Font = New-Object System.Drawing.Font("Segoe UI", 16, [System.Drawing.FontStyle]::Bold)
$lblWorkerTitle.ForeColor = $ColorSuccess
$lblWorkerTitle.Location = New-Object System.Drawing.Point(20, 30)
$lblWorkerTitle.AutoSize = $true
$panelWorker.Controls.Add($lblWorkerTitle)

$lblWorkerInfo = New-Object System.Windows.Forms.Label
$lblWorkerInfo.Text = "Pekerja: 0"
$lblWorkerInfo.Font = New-Object System.Drawing.Font("Segoe UI", 12)
$lblWorkerInfo.Location = New-Object System.Drawing.Point(20, 100)
$lblWorkerInfo.AutoSize = $true
$panelWorker.Controls.Add($lblWorkerInfo)

$btnWorkerHire = Create-ActionButton "Rekrut Pekerja" 20 140 260 45 $ColorAccent
$panelWorker.Controls.Add($btnWorkerHire)

$lblWorkerNote = New-Object System.Windows.Forms.Label
$lblWorkerNote.Text = "Pekerja dibayar saat direkrut (upah tenaganya). Tugaskan lewat tab 'Pasar Barang & Jasa' -> '2. Developer Bangunan': pekerja siap membangun rumah; tiap level +kecepatan bangun."
$lblWorkerNote.ForeColor = [System.Drawing.Color]::Gray
$lblWorkerNote.Location = New-Object System.Drawing.Point(20, 200)
$lblWorkerNote.AutoSize = $true
$panelWorker.Controls.Add($lblWorkerNote)

$lvWorkers = New-Object System.Windows.Forms.ListView
$lvWorkers.View = [System.Windows.Forms.View]::Details
$lvWorkers.FullRowSelect = $true
$lvWorkers.GridLines = $true
$lvWorkers.Location = New-Object System.Drawing.Point(20, 235)
# Tinggi dibatasi ±20 baris; pekerja lebih banyak -> scroll di dalam tabel (anchor bawah dilepas
# agar tabel tidak ikut memanjang saat jendela di-maximize dan menampilkan semua baris).
# Lebar juga tetap (seperlunya, pas dgn jumlah kolom; anchor kanan dilepas) supaya scrollbar
# vertikal menempel di samping kolom terakhir - tidak terdorong jauh ke kanan oleh area kosong.
$lvWorkers.Size = New-Object System.Drawing.Size(745, 390)
$lvWorkers.Anchor = ([System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Left)
[void]$lvWorkers.Columns.Add("No", 40)
[void]$lvWorkers.Columns.Add("ID", 70)
[void]$lvWorkers.Columns.Add("Nama", 140)
[void]$lvWorkers.Columns.Add("Level", 55)
[void]$lvWorkers.Columns.Add("Total Jam Kerja", 95)
[void]$lvWorkers.Columns.Add("Total Item Dibangun", 115)
[void]$lvWorkers.Columns.Add("Status", 215)
$panelWorker.Controls.Add($lvWorkers)

$btnWorkersRefresh = Create-ActionButton "Refresh" 20 640 110 34 $ColorSuccess
$panelWorker.Controls.Add($btnWorkersRefresh)
$lblWorkersRefresh = New-Object System.Windows.Forms.Label
$lblWorkersRefresh.Text = "Diperbarui 0 detik lalu"
$lblWorkersRefresh.ForeColor = [System.Drawing.Color]::Gray
$lblWorkersRefresh.Location = New-Object System.Drawing.Point(140, 647)
$lblWorkersRefresh.AutoSize = $true
$panelWorker.Controls.Add($lblWorkersRefresh)

# Pindahan dari tab Kerja: panel Pekerja kini bagian konten Pasar Barang & Jasa
# (menu "6. Pekerja"). Tampilan/behavior tidak berubah; timer tick tetap meng-update
# saat panel terlihat (cek $panelWorker.Visible tidak tergantung tab).
$panelGoodsContent.Controls.Add($panelWorker)

# Status reload tabel pekerja: manual + pewaktu (lihat Update-WorkerUI)
$script:WorkersTableDirty = $true
$script:WorkersRosterCount = -1
$script:WorkersRefreshTime = [DateTime]::Now
$script:WorkersBusySig = ""

# --- SUB-PANEL MATEMATIKA ---
$panelMath = New-Object System.Windows.Forms.Panel
$panelMath.Dock = [System.Windows.Forms.DockStyle]::Fill
$panelMath.Visible = $false
$panelContent.Controls.Add($panelMath)

$lblMathSoal = New-Object System.Windows.Forms.Label
$lblMathSoal.Text = "Soal: ?"
$lblMathSoal.Font = New-Object System.Drawing.Font("Segoe UI", 24, [System.Drawing.FontStyle]::Bold)
$lblMathSoal.Location = New-Object System.Drawing.Point(20, 30)
$lblMathSoal.AutoSize = $true
$panelMath.Controls.Add($lblMathSoal)

# Pilihan ganda: 6 tombol jawaban (A-F), dijawab via klik atau tombol keyboard A-F
$Global:MathOptButtons = @()
foreach ($oi in 0..5) {
    $col = $oi % 3
    $row = [Math]::Floor($oi / 3)
    $ob = Create-ActionButton ("{0}. ?" -f ([char](65 + $oi))) (20 + $col * 145) (90 + $row * 50) 135 40 $ColorAccent
    $ob.Font = New-Object System.Drawing.Font("Segoe UI", 11, [System.Drawing.FontStyle]::Bold)
    $ob.Tag = $oi
    $panelMath.Controls.Add($ob)
    $Global:MathOptButtons += $ob
}

$btnMathSkip = Create-ActionButton "Skip" 460 105 100 40 ([System.Drawing.Color]::DarkOrange)
$panelMath.Controls.Add($btnMathSkip)

$lblMathTimer = New-Object System.Windows.Forms.Label
$lblMathTimer.Text = "Waktu: 00:00"
$lblMathTimer.Font = New-Object System.Drawing.Font("Consolas", 14, [System.Drawing.FontStyle]::Bold)
$lblMathTimer.ForeColor = $ColorAccent
$lblMathTimer.Location = New-Object System.Drawing.Point(460, 30)
$lblMathTimer.AutoSize = $true
$panelMath.Controls.Add($lblMathTimer)

$lblMathBonus = New-Object System.Windows.Forms.Label
$lblMathBonus.Text = "Bonus: 0/10 (benar tanpa skip)"
$lblMathBonus.Font = New-Object System.Drawing.Font("Segoe UI", 10)
$lblMathBonus.ForeColor = [System.Drawing.Color]::Orange
$lblMathBonus.Location = New-Object System.Drawing.Point(460, 70)
$lblMathBonus.AutoSize = $true
$panelMath.Controls.Add($lblMathBonus)

$txtMathLog = New-Object System.Windows.Forms.RichTextBox
$txtMathLog.Location = New-Object System.Drawing.Point(20, 190)
$txtMathLog.Size = New-Object System.Drawing.Size(660, 170)
$txtMathLog.ReadOnly = $true
$txtMathLog.BackColor = [System.Drawing.Color]::Black
$txtMathLog.ForeColor = [System.Drawing.Color]::LimeGreen
$txtMathLog.Font = New-Object System.Drawing.Font("Consolas", 8)
$panelMath.Controls.Add($txtMathLog)

# --- SUB-PANEL KETIK ULANG ---
$panelType = New-Object System.Windows.Forms.Panel
$panelType.Dock = [System.Windows.Forms.DockStyle]::Fill
$panelType.Visible = $false
$panelContent.Controls.Add($panelType)

$lblTypeText = New-Object System.Windows.Forms.Label
$lblTypeText.Text = "Ketik ulang teks ini."
$lblTypeText.Font = New-Object System.Drawing.Font("Segoe UI", 14)
$lblTypeText.Location = New-Object System.Drawing.Point(20, 30)
$lblTypeText.AutoSize = $true
$panelType.Controls.Add($lblTypeText)

$txtTypeInput = New-Object System.Windows.Forms.TextBox
$txtTypeInput.Location = New-Object System.Drawing.Point(20, 80)
$txtTypeInput.Size = New-Object System.Drawing.Size(400, 30)
$txtTypeInput.Font = New-Object System.Drawing.Font("Segoe UI", 14)
$panelType.Controls.Add($txtTypeInput)

$btnTypeSubmit = Create-ActionButton "Enter" 20 130 100 40 $ColorSuccess
$panelType.Controls.Add($btnTypeSubmit)

$lblTypeTimer = New-Object System.Windows.Forms.Label
$lblTypeTimer.Text = "Waktu: 00:00"
$lblTypeTimer.Font = New-Object System.Drawing.Font("Consolas", 14, [System.Drawing.FontStyle]::Bold)
$lblTypeTimer.ForeColor = $ColorAccent
$lblTypeTimer.Location = New-Object System.Drawing.Point(450, 80)
$lblTypeTimer.AutoSize = $true
$panelType.Controls.Add($lblTypeTimer)

$lblTypeBonus = New-Object System.Windows.Forms.Label
$lblTypeBonus.Text = "Bonus: 0/10 task benar"
$lblTypeBonus.Font = New-Object System.Drawing.Font("Segoe UI", 10)
$lblTypeBonus.ForeColor = [System.Drawing.Color]::Orange
$lblTypeBonus.Location = New-Object System.Drawing.Point(450, 120)
$lblTypeBonus.AutoSize = $true
$panelType.Controls.Add($lblTypeBonus)

$txtTypeLog = New-Object System.Windows.Forms.RichTextBox
$txtTypeLog.Location = New-Object System.Drawing.Point(20, 180)
$txtTypeLog.Size = New-Object System.Drawing.Size(660, 180)
$txtTypeLog.ReadOnly = $true
$txtTypeLog.BackColor = [System.Drawing.Color]::Black
$txtTypeLog.ForeColor = [System.Drawing.Color]::LimeGreen
$txtTypeLog.Font = New-Object System.Drawing.Font("Consolas", 8)
$panelType.Controls.Add($txtTypeLog)

# --- SUB-PANEL BANGUNAN ---
$panelBuild = New-Object System.Windows.Forms.Panel
$panelBuild.Dock = [System.Windows.Forms.DockStyle]::Fill
$panelBuild.Visible = $false
# Fase barang & jasa: panel pindah ke tab Pasar Barang & Jasa
$panelGoodsContent.Controls.Add($panelBuild)

$panelBuildControls = New-Object System.Windows.Forms.Panel
$panelBuildControls.Size = New-Object System.Drawing.Size(680, 200)
$panelMaterialControls = New-Object System.Windows.Forms.Panel
$panelMaterialControls.Size = New-Object System.Drawing.Size(720, 190)

$lblBuildInfo = New-Object System.Windows.Forms.Label
$lblBuildInfo.Text = ("Harga jual: T21 Rp {0:N0} | T45 Rp {1:N0} | T90 Rp {2:N0} | T120 Rp {3:N0} | Markup +{4:N0}% | Pajak jual {5:N0}%`n" +
    "T21 : {6} hebel, {7} semen, {8} pasir, {9} jam kerja, min {10} pekerja`n" +
    "T45 : {11} hebel, {12} semen, {13} pasir, {14} jam kerja, min {15} pekerja`n" +
    "T90 : {16} hebel, {17} semen, {18} pasir, {19} jam kerja, min {20} pekerja`n" +
    "T120: {21} hebel, {22} semen, {23} pasir, {24} jam kerja, min {25} pekerja") -f `
    (Get-Cfg 'HouseType21_Cost' 500000.0), (Get-Cfg 'HouseType45_Cost' 1000000.0), (Get-Cfg 'HouseType90_Cost' 2500000.0), (Get-Cfg 'HouseType120_Cost' 5000000.0), `
    (Get-Cfg 'BuildSellMarkupPct' 50.0), (Get-Cfg 'SellTaxPct' 10.0), `
    (Get-Cfg 'HouseType21_Hebel' 790), (Get-Cfg 'HouseType21_Semen' 55), (Get-Cfg 'HouseType21_Pasir' 10), (Get-Cfg 'HouseType21_WorkHours' 90.0), (Get-Cfg 'HouseType21_MinWorkers' 3), `
    (Get-Cfg 'HouseType45_Hebel' 1580), (Get-Cfg 'HouseType45_Semen' 110), (Get-Cfg 'HouseType45_Pasir' 20), (Get-Cfg 'HouseType45_WorkHours' 180.0), (Get-Cfg 'HouseType45_MinWorkers' 5), `
    (Get-Cfg 'HouseType90_Hebel' 3950), (Get-Cfg 'HouseType90_Semen' 275), (Get-Cfg 'HouseType90_Pasir' 50), (Get-Cfg 'HouseType90_WorkHours' 270.0), (Get-Cfg 'HouseType90_MinWorkers' 8), `
    (Get-Cfg 'HouseType120_Hebel' 7900), (Get-Cfg 'HouseType120_Semen' 550), (Get-Cfg 'HouseType120_Pasir' 100), (Get-Cfg 'HouseType120_WorkHours' 360.0), (Get-Cfg 'HouseType120_MinWorkers' 10)
$lblBuildInfo.Font = New-Object System.Drawing.Font("Segoe UI", 9)
$lblBuildInfo.Location = New-Object System.Drawing.Point(20, 28)
$lblBuildInfo.AutoSize = $true
$panelBuild.Controls.Add($lblBuildInfo)

$btnOpenBuildDialog = Create-ActionButton "Buka Dialog Membangun" 20 112 240 36 $ColorAccent
$btnOpenMaterialDialog = Create-ActionButton "Buka Dialog Bahan Bangunan" 280 112 260 36 $ColorSuccess
$btnOpenBuildDialog.Add_Click({ Show-BuildDialog })
$btnOpenMaterialDialog.Add_Click({ Show-MaterialDialog })
$panelBuild.Controls.Add($btnOpenBuildDialog)
$panelBuild.Controls.Add($btnOpenMaterialDialog)

$lblBuildDialogTitle = New-Object System.Windows.Forms.Label
$lblBuildDialogTitle.Text = "Membangun Rumah"
$lblBuildDialogTitle.Font = New-Object System.Drawing.Font("Segoe UI", 12, [System.Drawing.FontStyle]::Bold)
$lblBuildDialogTitle.ForeColor = $ColorText
$lblBuildDialogTitle.Location = New-Object System.Drawing.Point(20, 10)
$lblBuildDialogTitle.AutoSize = $true
$panelBuildControls.Controls.Add($lblBuildDialogTitle)

$btnBuildT21 = Create-ActionButton "Bangun Type 21" 20 45 150 36 $ColorAccent
$btnBuildT45 = Create-ActionButton "Bangun Type 45" 175 45 150 36 $ColorAccent
$btnBuildT90 = Create-ActionButton "Bangun Type 90" 330 45 150 36 $ColorAccent
$btnBuildT120 = Create-ActionButton "Bangun Type 120" 485 45 150 36 $ColorAccent
$btnBuildT21.Font = New-Object System.Drawing.Font("Segoe UI", 9, [System.Drawing.FontStyle]::Bold)
$btnBuildT45.Font = New-Object System.Drawing.Font("Segoe UI", 9, [System.Drawing.FontStyle]::Bold)
$btnBuildT90.Font = New-Object System.Drawing.Font("Segoe UI", 9, [System.Drawing.FontStyle]::Bold)
$btnBuildT120.Font = New-Object System.Drawing.Font("Segoe UI", 9, [System.Drawing.FontStyle]::Bold)
$panelBuildControls.Controls.Add($btnBuildT21)
$panelBuildControls.Controls.Add($btnBuildT45)
$panelBuildControls.Controls.Add($btnBuildT90)
$panelBuildControls.Controls.Add($btnBuildT120)

$lblBuildStatus = New-Object System.Windows.Forms.Label
$lblBuildStatus.Text = "Status: Belum ada bangunan."
$lblBuildStatus.Font = New-Object System.Drawing.Font("Segoe UI", 9)
$lblBuildStatus.ForeColor = $ColorText
$lblBuildStatus.Location = New-Object System.Drawing.Point(20, 95)
$lblBuildStatus.AutoSize = $true
$panelBuildControls.Controls.Add($lblBuildStatus)

$lblWorkersInfo = New-Object System.Windows.Forms.Label
$lblWorkersInfo.Text = "Pekerja: siap 0 | bekerja 0"
$lblWorkersInfo.Font = New-Object System.Drawing.Font("Segoe UI", 9, [System.Drawing.FontStyle]::Bold)
$lblWorkersInfo.ForeColor = $ColorSuccess
$lblWorkersInfo.Location = New-Object System.Drawing.Point(20, 120)
$lblWorkersInfo.AutoSize = $true
$panelBuildControls.Controls.Add($lblWorkersInfo)

$btnBuildHire = Create-ActionButton "Rekrut Pekerja" 20 145 190 32 $ColorAccent
$btnBuildHire.Font = New-Object System.Drawing.Font("Segoe UI", 9, [System.Drawing.FontStyle]::Bold)
$panelBuildControls.Controls.Add($btnBuildHire)

$btnBuildAddWorker = Create-ActionButton "Pekerja -> Rumah" 220 145 190 32 $ColorSuccess
$btnBuildAddWorker.Font = New-Object System.Drawing.Font("Segoe UI", 9, [System.Drawing.FontStyle]::Bold)
$btnBuildAddWorker.Enabled = $false
$panelBuildControls.Controls.Add($btnBuildAddWorker)

$lblMatDialogTitle = New-Object System.Windows.Forms.Label
$lblMatDialogTitle.Text = "Bahan Bangunan"
$lblMatDialogTitle.Font = New-Object System.Drawing.Font("Segoe UI", 12, [System.Drawing.FontStyle]::Bold)
$lblMatDialogTitle.ForeColor = $ColorText
$lblMatDialogTitle.Location = New-Object System.Drawing.Point(20, 10)
$lblMatDialogTitle.AutoSize = $true
$panelMaterialControls.Controls.Add($lblMatDialogTitle)

$lblMatTitle = New-Object System.Windows.Forms.Label
$lblMatTitle.Text = "Bahan (jumlah beli):"
$lblMatTitle.Font = New-Object System.Drawing.Font("Segoe UI", 9, [System.Drawing.FontStyle]::Bold)
$lblMatTitle.ForeColor = $ColorText
$lblMatTitle.Location = New-Object System.Drawing.Point(20, 45)
$lblMatTitle.AutoSize = $true
$panelMaterialControls.Controls.Add($lblMatTitle)

$rbQty100 = New-Object System.Windows.Forms.RadioButton
$rbQty100.Text = "100"
$rbQty100.Checked = $true
$rbQty100.Font = New-Object System.Drawing.Font("Segoe UI", 9)
$rbQty100.ForeColor = $ColorText
$rbQty100.Location = New-Object System.Drawing.Point(300, 42)
$rbQty100.AutoSize = $true
$panelMaterialControls.Controls.Add($rbQty100)

$rbQty500 = New-Object System.Windows.Forms.RadioButton
$rbQty500.Text = "500"
$rbQty500.Font = New-Object System.Drawing.Font("Segoe UI", 9)
$rbQty500.ForeColor = $ColorText
$rbQty500.Location = New-Object System.Drawing.Point(370, 42)
$rbQty500.AutoSize = $true
$panelMaterialControls.Controls.Add($rbQty500)

$rbQty1000 = New-Object System.Windows.Forms.RadioButton
$rbQty1000.Text = "1000"
$rbQty1000.Font = New-Object System.Drawing.Font("Segoe UI", 9)
$rbQty1000.ForeColor = $ColorText
$rbQty1000.Location = New-Object System.Drawing.Point(445, 42)
$rbQty1000.AutoSize = $true
$panelMaterialControls.Controls.Add($rbQty1000)

$lblMatHebel = New-Object System.Windows.Forms.Label
$lblMatHebel.Text = "Hebel"
$lblMatHebel.Font = New-Object System.Drawing.Font("Segoe UI", 9)
$lblMatHebel.ForeColor = $ColorText
$lblMatHebel.Location = New-Object System.Drawing.Point(20, 80)
$lblMatHebel.AutoSize = $true
$panelMaterialControls.Controls.Add($lblMatHebel)
$btnBuyHebel = Create-ActionButton "Beli" 410 78 260 28 $ColorAccent
$btnBuyHebel.Font = New-Object System.Drawing.Font("Segoe UI", 9, [System.Drawing.FontStyle]::Bold)
$panelMaterialControls.Controls.Add($btnBuyHebel)

$lblMatSemen = New-Object System.Windows.Forms.Label
$lblMatSemen.Text = "Semen"
$lblMatSemen.Font = New-Object System.Drawing.Font("Segoe UI", 9)
$lblMatSemen.ForeColor = $ColorText
$lblMatSemen.Location = New-Object System.Drawing.Point(20, 110)
$lblMatSemen.AutoSize = $true
$panelMaterialControls.Controls.Add($lblMatSemen)
$btnBuySemen = Create-ActionButton "Beli" 410 108 260 28 $ColorAccent
$btnBuySemen.Font = New-Object System.Drawing.Font("Segoe UI", 9, [System.Drawing.FontStyle]::Bold)
$panelMaterialControls.Controls.Add($btnBuySemen)

$lblMatPasir = New-Object System.Windows.Forms.Label
$lblMatPasir.Text = "Pasir"
$lblMatPasir.Font = New-Object System.Drawing.Font("Segoe UI", 9)
$lblMatPasir.ForeColor = $ColorText
$lblMatPasir.Location = New-Object System.Drawing.Point(20, 140)
$lblMatPasir.AutoSize = $true
$panelMaterialControls.Controls.Add($lblMatPasir)
$btnBuyPasir = Create-ActionButton "Beli" 410 138 260 28 $ColorAccent
$btnBuyPasir.Font = New-Object System.Drawing.Font("Segoe UI", 9, [System.Drawing.FontStyle]::Bold)
$panelMaterialControls.Controls.Add($btnBuyPasir)

$lvBuilds = New-Object System.Windows.Forms.ListView
$lvBuilds.View = [System.Windows.Forms.View]::Details
$lvBuilds.FullRowSelect = $true
$lvBuilds.GridLines = $true
$lblBuildPros = New-Object System.Windows.Forms.Label
$lblBuildPros.Text = "Bangunan Proses (Membangun):"
$lblBuildPros.Font = New-Object System.Drawing.Font("Segoe UI", 9, [System.Drawing.FontStyle]::Bold)
$lblBuildPros.ForeColor = [System.Drawing.Color]::Gray
$lblBuildPros.Location = New-Object System.Drawing.Point(20, 165)
$lblBuildPros.AutoSize = $true
$panelBuild.Controls.Add($lblBuildPros)

# Tabel dipisah: proses (diperbarui tiap detik utk hitung mundur) vs selesai (hanya rebuild saat berubah)
$lvBuilds.Location = New-Object System.Drawing.Point(20, 187)
# Lebar tetap pas jumlah kolom (anchor kanan dilepas) supaya scrollbar vertikal selalu terlihat di kanan tabel
$lvBuilds.Size = New-Object System.Drawing.Size(765, 130)
$lvBuilds.Anchor = ([System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Left)
[void]$lvBuilds.Columns.Add("No", 40)
[void]$lvBuilds.Columns.Add("Tipe", 80)
[void]$lvBuilds.Columns.Add("ID", 70)
[void]$lvBuilds.Columns.Add("Status", 85)
[void]$lvBuilds.Columns.Add("Pekerja", 60)
[void]$lvBuilds.Columns.Add("Sisa Waktu", 95)
[void]$lvBuilds.Columns.Add("Biaya", 100)
[void]$lvBuilds.Columns.Add("Keuntungan", 110)
[void]$lvBuilds.Columns.Add("Harga Jual", 120)
$panelBuild.Controls.Add($lvBuilds)

$lblBuildDone = New-Object System.Windows.Forms.Label
$lblBuildDone.Text = "Bangunan Selesai:"
$lblBuildDone.Font = New-Object System.Drawing.Font("Segoe UI", 9, [System.Drawing.FontStyle]::Bold)
$lblBuildDone.ForeColor = [System.Drawing.Color]::Gray
$lblBuildDone.Location = New-Object System.Drawing.Point(20, 327)
$lblBuildDone.AutoSize = $true
$panelBuild.Controls.Add($lblBuildDone)

$lvBuildsDone = New-Object System.Windows.Forms.ListView
$lvBuildsDone.View = [System.Windows.Forms.View]::Details
$lvBuildsDone.FullRowSelect = $true
$lvBuildsDone.GridLines = $true
$lvBuildsDone.Location = New-Object System.Drawing.Point(20, 349)
$lvBuildsDone.Size = New-Object System.Drawing.Size(765, 130)
$lvBuildsDone.Anchor = ([System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Left)
[void]$lvBuildsDone.Columns.Add("No", 40)
[void]$lvBuildsDone.Columns.Add("Tipe", 80)
[void]$lvBuildsDone.Columns.Add("ID", 70)
[void]$lvBuildsDone.Columns.Add("Status", 85)
[void]$lvBuildsDone.Columns.Add("Pekerja", 60)
[void]$lvBuildsDone.Columns.Add("Sisa Waktu", 95)
[void]$lvBuildsDone.Columns.Add("Biaya", 100)
[void]$lvBuildsDone.Columns.Add("Keuntungan", 110)
[void]$lvBuildsDone.Columns.Add("Harga Jual", 120)
$panelBuild.Controls.Add($lvBuildsDone)

# Signature isi tabel (in-place update: tidak Clear() tiap detik -> fokus & scroll aman)
$script:BuildProsSig = ""
$script:BuildDoneSig = ""
$script:LastBuildSelTable = "proses"

$btnBuildSell = Create-ActionButton "Jual Terpilih" 20 495 200 40 $ColorSuccess
$btnBuildSell.Enabled = $false
$panelBuild.Controls.Add($btnBuildSell)

$btnBuildAuction = Create-ActionButton "Lelang Terpilih" 240 495 200 40 $ColorAccent
$btnBuildAuction.Enabled = $false
$panelBuild.Controls.Add($btnBuildAuction)

$btnBuildSewa = Create-ActionButton "Sewakan" 460 495 200 40 $ColorAccent
$btnBuildSewa.Enabled = $false
$panelBuild.Controls.Add($btnBuildSewa)

$lblAuction = New-Object System.Windows.Forms.Label
$lblAuction.Text = "Lelang: tidak aktif"
$lblAuction.Font = New-Object System.Drawing.Font("Segoe UI", 11, [System.Drawing.FontStyle]::Bold)
$lblAuction.ForeColor = [System.Drawing.Color]::Gray
$lblAuction.Location = New-Object System.Drawing.Point(460, 505)
$lblAuction.AutoSize = $true
$panelBuild.Controls.Add($lblAuction)

$panelMarket = New-Object System.Windows.Forms.Panel
$panelMarket.Dock = [System.Windows.Forms.DockStyle]::Fill
$panelMarket.Visible = $false
# Fase barang & jasa: panel pindah ke tab Pasar Barang & Jasa
$panelGoodsContent.Controls.Add($panelMarket)

$lblMarketTitle = New-Object System.Windows.Forms.Label
$lblMarketTitle.Text = "Pasar Rumah"
$lblMarketTitle.Font = New-Object System.Drawing.Font("Segoe UI", 14, [System.Drawing.FontStyle]::Bold)
$lblMarketTitle.ForeColor = $ColorText
$lblMarketTitle.Location = New-Object System.Drawing.Point(20, 10)
$lblMarketTitle.AutoSize = $true
$panelMarket.Controls.Add($lblMarketTitle)

# Signature isi tabel pasar/sewa (in-place update -> tidak Clear() tiap detik)
$script:MarketSig = ""
$script:RentSig = ""

$lblMarketNote = New-Object System.Windows.Forms.Label
$lblMarketNote.Text = "Rumah yang dijual/lelang masuk ke sini - bisa dilihat & dibeli semua profil."
$lblMarketNote.Font = New-Object System.Drawing.Font("Segoe UI", 9)
$lblMarketNote.ForeColor = [System.Drawing.Color]::Gray
$lblMarketNote.Location = New-Object System.Drawing.Point(20, 42)
$lblMarketNote.AutoSize = $true
$panelMarket.Controls.Add($lblMarketNote)

$lvMarketList = New-Object System.Windows.Forms.ListView
$lvMarketList.View = [System.Windows.Forms.View]::Details
$lvMarketList.FullRowSelect = $true
$lvMarketList.GridLines = $true
$lvMarketList.Location = New-Object System.Drawing.Point(20, 68)
# Lebar tetap pas jumlah kolom (anchor kanan dilepas) supaya scrollbar vertikal selalu terlihat di kanan tabel
$lvMarketList.Size = New-Object System.Drawing.Size(710, 150)
$lvMarketList.Anchor = ([System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Left)
[void]$lvMarketList.Columns.Add("No", 40)
[void]$lvMarketList.Columns.Add("Tipe", 90)
[void]$lvMarketList.Columns.Add("ID", 70)
[void]$lvMarketList.Columns.Add("Harga", 95)
[void]$lvMarketList.Columns.Add("Fasilitas", 115)
[void]$lvMarketList.Columns.Add("Dari Profil", 105)
[void]$lvMarketList.Columns.Add("Pembeli", 105)
[void]$lvMarketList.Columns.Add("Status", 85)
$panelMarket.Controls.Add($lvMarketList)

$btnMarketBuy = Create-ActionButton "Beli Rumah" 20 228 160 40 $ColorSuccess
$btnMarketBuy.Enabled = $false
$panelMarket.Controls.Add($btnMarketBuy)

$btnMarketWithdraw = Create-ActionButton "Tarik Iklan" 190 228 160 40 $ColorDanger
$btnMarketWithdraw.Enabled = $false
$panelMarket.Controls.Add($btnMarketWithdraw)

$lblRentTitle = New-Object System.Windows.Forms.Label
$lblRentTitle.Text = "Rumah Milik (Sewa)"
$lblRentTitle.Font = New-Object System.Drawing.Font("Segoe UI", 12, [System.Drawing.FontStyle]::Bold)
$lblRentTitle.ForeColor = $ColorText
$lblRentTitle.Location = New-Object System.Drawing.Point(20, 280)
$lblRentTitle.AutoSize = $true
$panelMarket.Controls.Add($lblRentTitle)

$lvRentals = New-Object System.Windows.Forms.ListView
$lvRentals.View = [System.Windows.Forms.View]::Details
$lvRentals.FullRowSelect = $true
$lvRentals.GridLines = $true
$lvRentals.Location = New-Object System.Drawing.Point(20, 310)
# Lebar tetap pas jumlah kolom (anchor kanan dilepas) supaya scrollbar vertikal selalu terlihat di kanan tabel
$lvRentals.Size = New-Object System.Drawing.Size(770, 145)
$lvRentals.Anchor = ([System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Left)
[void]$lvRentals.Columns.Add("No", 40)
[void]$lvRentals.Columns.Add("Tipe", 90)
[void]$lvRentals.Columns.Add("ID", 70)
[void]$lvRentals.Columns.Add("Fasilitas", 150)
[void]$lvRentals.Columns.Add("Sewa/Jam", 100)
[void]$lvRentals.Columns.Add("Status", 80)
[void]$lvRentals.Columns.Add("Nilai", 120)
[void]$lvRentals.Columns.Add("Total Sewa", 110)
$panelMarket.Controls.Add($lvRentals)

$btnRentToggle = Create-ActionButton "Mulai/Berhenti Sewa" 20 465 190 40 $ColorAccent
$btnRentToggle.Enabled = $false
$panelMarket.Controls.Add($btnRentToggle)

$cmbFacility = New-Object System.Windows.Forms.ComboBox
$cmbFacility.Location = New-Object System.Drawing.Point(225, 470)
$cmbFacility.Size = New-Object System.Drawing.Size(145, 30)
$cmbFacility.DropDownStyle = [System.Windows.Forms.ComboBoxStyle]::DropDownList
$panelMarket.Controls.Add($cmbFacility)

$btnFacilityAdd = Create-ActionButton "Tambah Fasilitas" 385 465 175 40 $ColorSuccess
$btnFacilityAdd.Enabled = $false
$panelMarket.Controls.Add($btnFacilityAdd)

$lblRentInfo = New-Object System.Windows.Forms.Label
$lblRentInfo.Text = "Sewa masuk: Rp 0/jam"
$lblRentInfo.Font = New-Object System.Drawing.Font("Segoe UI", 10, [System.Drawing.FontStyle]::Bold)
$lblRentInfo.ForeColor = $ColorSuccess
$lblRentInfo.Location = New-Object System.Drawing.Point(20, 515)
$lblRentInfo.AutoSize = $true
$panelMarket.Controls.Add($lblRentInfo)

# --- LOGIKA TAB KERJA ---
$Global:MathCurrentAnswer = 0
$Global:MathStartTime = $null
$Global:BuildEndTime = $null
$Global:MathSession = @{ StartUtc = $null; Streak = 0 }
$Global:TypeSession = @{ StartUtc = $null; Correct = 0; Active = $false }

function Add-WorkLog($box, [string]$msg) {
    if ($null -eq $box) { return }
    try {
        $line = "[{0}] {1}" -f (Get-WibNow).ToString("HH:mm:ss"), $msg
        $box.AppendText($line + [Environment]::NewLine)
        $box.SelectionStart = $box.TextLength
        $box.ScrollToCaret()
    } catch {}
}

function Format-WorkElapsed([double]$sec) {
    if ($sec -lt 0) { $sec = 0.0 }
    $ts = [TimeSpan]::FromSeconds([int]$sec)
    if ($ts.TotalHours -ge 1.0) { return ("{0}:{1:00}:{2:00}" -f [int]$ts.TotalHours, $ts.Minutes, $ts.Seconds) }
    return ("{0:00}:{1:00}" -f $ts.Minutes, $ts.Seconds)
}

function Update-MathBonusUI {
    if ($null -eq $Global:GameState) { return }
    $lblMathBonus.Text = "Bonus: {0}/{1} (benar tanpa skip)" -f $Global:MathSession.Streak, (Get-Cfg 'MathWorkStreakTarget' 10.0)
}

function Update-TypeBonusUI {
    if ($null -eq $Global:GameState) { return }
    $lblTypeBonus.Text = "Bonus: {0}/{1} task benar" -f $Global:TypeSession.Correct, (Get-Cfg 'TypeWorkBonusTarget' 10.0)
}

function Start-MathSession {
    $Global:MathSession.StartUtc = [DateTime]::UtcNow
    $Global:MathSession.Streak = 0
    Update-MathBonusUI
    Add-WorkLog $txtMathLog ("=== Sesi matematika dimulai (bonus Rp {0:N0} x{1} jika {2} benar tanpa skip dalam {3} dtk) ===" -f (Get-Cfg 'MathWorkStreakBonus' 100000.0), (Get-Cfg 'MathWorkStreakFastMult' 2.0), (Get-Cfg 'MathWorkStreakTarget' 10.0), (Get-Cfg 'MathWorkStreakFastSec' 30.0))
}

function Start-TypeSession {
    $Global:TypeSession.StartUtc = $null
    $Global:TypeSession.Correct = 0
    $Global:TypeSession.Active = $false
    Update-TypeBonusUI
    Add-WorkLog $txtTypeLog ("=== Sesi ketik ulang dimulai (bonus Rp {0:N0} x{1} jika {2} task benar dalam {3} dtk sejak mulai mengetik) ===" -f (Get-Cfg 'TypeWorkBonusCash' 200000.0), (Get-Cfg 'TypeWorkBonusFastMult' 2.0), (Get-Cfg 'TypeWorkBonusTarget' 10.0), (Get-Cfg 'TypeWorkBonusFastSec' 30.0))
}

# Pewaktu naik sesi (matematika & ketik ulang): 00:00 -> berjalan tiap setengah detik.
$script:WorkSessionTimer = New-Object System.Windows.Forms.Timer
$script:WorkSessionTimer.Interval = 500
$script:WorkSessionTimer.Add_Tick({
    try {
        if ($panelMath.Visible -and $null -ne $Global:MathSession.StartUtc) {
            $el = ([DateTime]::UtcNow - $Global:MathSession.StartUtc).TotalSeconds
            $lblMathTimer.Text = "Waktu: " + (Format-WorkElapsed $el)
        }
        # Autoskip: soal matematika tidak dijawab 5 detik -> skip otomatis (configurable MathAutoSkipSec)
        if ($panelMath.Visible -and $null -ne $Global:MathStartTime) {
            $qel = ([DateTime]::UtcNow - $Global:MathStartTime).TotalSeconds
            if ($qel -ge (Get-Cfg 'MathAutoSkipSec' 5.0)) {
                $Global:MathStartTime = $null
                Skip-MathQuestion ("SKIP OTOMATIS ({0} dtk)" -f (Get-Cfg 'MathAutoSkipSec' 5.0))
            }
        }
        if ($panelType.Visible -and $null -ne $Global:TypeSession.StartUtc) {
            $el2 = ([DateTime]::UtcNow - $Global:TypeSession.StartUtc).TotalSeconds
            $lblTypeTimer.Text = "Waktu: " + (Format-WorkElapsed $el2)
        }
    } catch {}
})
$script:WorkSessionTimer.Start()

# Jawab matematika via keyboard A-F saat panel matematika aktif
$form.KeyPreview = $true
$form.Add_KeyDown({
    param($sender, $e)
    try {
        if (-not $panelMath.Visible) { return }
        $k = [string]$e.KeyCode
        if ($k.Length -eq 1 -and $k -match "[A-Fa-f]") {
            $idx = [int][char]::ToUpper([char]$k[0]) - 65
            if ($idx -ge 0 -and $idx -le 5 -and $Global:MathOptButtons.Count -eq 6) {
                Submit-MathAnswer ([int]$Global:MathOptButtons[$idx].Tag)
            }
        }
    } catch {}
})

function Show-WorkPanel($panel) {
    $panelStat.Visible = $false
    $panelMath.Visible = $false
    $panelType.Visible = $false
    $panelBuild.Visible = $false
    $panelContract.Visible = $false
    $panelMarket.Visible = $false
    $panel.Visible = $true
}

function Get-WorkStat([string]$key) {
    $ws = $Global:GameState.PSObject.Properties['WorkStats']
    if ($null -eq $ws) { return 0.0 }
    $v = $ws.Value.PSObject.Properties[$key]
    if ($null -eq $v) { return 0.0 }
    try { return [double]$v.Value } catch { return 0.0 }
}

function Add-WorkStat([string]$key, [double]$delta) {
    if ($null -eq $Global:GameState.PSObject.Properties['WorkStats']) {
        $Global:GameState | Add-Member -MemberType NoteProperty -Name "WorkStats" -Value (New-Object PSObject) -Force
    }
    $ws = $Global:GameState.PSObject.Properties['WorkStats'].Value
    $cur = 0.0
    $v = $ws.PSObject.Properties[$key]
    if ($null -ne $v) { try { $cur = [double]$v.Value } catch { $cur = 0.0 } }
    $ws | Add-Member -MemberType NoteProperty -Name $key -Value ($cur + $delta) -Force
    if ($key -eq 'MathCorrect' -or $key -eq 'TypeDone' -or $key -eq 'HouseBuilt') {
        Add-ContractProgress $key $delta
        if ($key -eq 'HouseBuilt') { Add-WorkerXp (2.0 * $delta) } else { Add-WorkerXp $delta }
    }
}

function Get-UtcDateStr { return [DateTime]::UtcNow.ToString("yyyy-MM-dd") }

function Get-Contracts {
    if ($null -eq $Global:GameState.PSObject.Properties['Contracts'] -or $null -eq $Global:GameState.Contracts) {
        $Global:GameState | Add-Member -MemberType NoteProperty -Name "Contracts" -Value ([PSCustomObject]@{ Date = ""; M1 = $null; M2 = $null; M3 = $null }) -Force
    }
    return $Global:GameState.Contracts
}

function New-Contract([string]$type, [int]$target, [double]$rewardMult) {
    return [PSCustomObject]@{ Type = $type; Target = $target; Progress = 0; Claimed = $false; RewardMult = $rewardMult }
}

function Ensure-Contracts {
    $c = Get-Contracts
    $today = Get-UtcDateStr
    if ([string]$c.Date -eq $today) { return }
    $pool = @(
        @('MathCorrect', 10, 1.0), @('MathCorrect', 15, 1.5),
        @('TypeDone', 3, 1.5), @('TypeDone', 5, 2.0),
        @('HouseBuilt', 2, 2.0), @('HouseBuilt', 3, 2.5)
    )
    $seed = ([DateTime]::UtcNow.Date - [DateTime]"2026-01-01").Days
    $c | Add-Member -MemberType NoteProperty -Name Date -Value $today -Force
    for ($i = 1; $i -le 3; $i++) {
        $def = $pool[($seed + ($i - 1) * 2) % $pool.Count]
        $c.PSObject.Properties[("M" + $i)].Value = (New-Contract $def[0] $def[1] $def[2])
    }
}

function Add-ContractProgress([string]$key, [double]$delta) {
    Ensure-Contracts
    $c = Get-Contracts
    for ($i = 1; $i -le 3; $i++) {
        $m = $c.PSObject.Properties[("M" + $i)].Value
        if ($null -eq $m -or $m.Claimed) { continue }
        if ([string]$m.Type -eq $key) {
            $m | Add-Member -MemberType NoteProperty -Name Progress -Value (([double]$m.Progress) + $delta) -Force
        }
    }
}

function Get-ContractReward($m) {
    # Nilai klaim per jenis kontrak (dari konfigurasi) x pengali kesulitan kontrak.
    # Fallback ke ContractRewardBase (lama) jika nilai per jenis tidak tersedia/0.
    $base = switch ([string]$m.Type) {
        'MathCorrect' { Get-Cfg 'ContractRewardMath' 0.0 }
        'TypeDone'    { Get-Cfg 'ContractRewardType' 0.0 }
        default       { Get-Cfg 'ContractRewardHouse' 0.0 }
    }
    if ($base -le 0) { $base = Get-Cfg 'ContractRewardBase' 5000.0 }
    return $base * [double]$m.RewardMult
}

function Claim-Contract([int]$idx) {
    $c = Get-Contracts
    $m = $c.PSObject.Properties[("M" + $idx)].Value
    if ($null -eq $m -or $m.Claimed -or $m.Progress -lt $m.Target) { return }
    $reward = Get-ContractReward $m
    Add-PlayerMoney $reward "Kontrak" "klaim kontrak harian"
    $m | Add-Member -MemberType NoteProperty -Name Claimed -Value $true -Force
    Add-WorkStat 'ContractReward' $reward

    # Bonus selesai cepat: semua kontrak diklaim sebelum jam batas (WIB, default 09.00)
    $bonusMsgC = ""
    $allDone = $true
    for ($i = 1; $i -le 3; $i++) {
        $mi = $c.PSObject.Properties[("M" + $i)].Value
        if ($null -eq $mi -or -not $mi.Claimed) { $allDone = $false; break }
    }
    if ($allDone) {
        $wib = Get-WibNow
        $today = $wib.ToString("yyyy-MM-dd")
        $givenProp = $c.PSObject.Properties['EarlyBonusDate']
        $given = ($null -ne $givenProp -and [string]$givenProp.Value -eq $today)
        $limitHour = (Get-Cfg 'ContractEarlyFinishHour' 9.0)
        if (-not $given -and ($wib.TimeOfDay.TotalHours -lt $limitHour)) {
            $eb = (Get-Cfg 'ContractEarlyFinishBonus' 1000000.0)
            Add-PlayerMoney $eb "BonusKontrakCepat" "semua kontrak selesai sebelum batas WIB"
            Add-WorkStat 'ContractReward' $eb
            $c | Add-Member -MemberType NoteProperty -Name EarlyBonusDate -Value $today -Force
            $limitTxt = "pukul {0:00}:{1:00} WIB" -f [int][Math]::Floor($limitHour), [int]([Math]::Round(($limitHour % 1) * 60))
            $bonusMsgC = ("BONUS SELESAI CEPAT! Semua kontrak harian diklaim sebelum {0} => +Rp {1:N0}" -f $limitTxt, $eb)
        }
    }

    Update-ContractsUI
    Update-WorkStatsUI
    Update-AllUI
    if ($bonusMsgC -ne "") { [System.Windows.Forms.MessageBox]::Show($bonusMsgC) }
}

function Update-ContractsUI {
    if ($null -eq $Global:GameState) { return }
    Ensure-Contracts
    $c = Get-Contracts
    try { $lblContractWib.Text = "Sekarang (WIB): " + (Get-WibNow).ToString("HH:mm:ss") } catch {}
    for ($i = 1; $i -le 3; $i++) {
        $m = $c.PSObject.Properties[("M" + $i)].Value
        $lbl = Get-Variable -Name ("lblContract" + $i) -ValueOnly
        $btn = Get-Variable -Name ("btnClaim" + $i) -ValueOnly
        $desc = switch ([string]$m.Type) {
            'MathCorrect' { "Jawab soal matematika" }
            'TypeDone' { "Selesaikan Ketik Ulang" }
            default { "Bangun rumah" }
        }
        $lbl.Text = "{0}: {1}/{2}" -f $desc, [int]$m.Progress, $m.Target
        $reward = Get-ContractReward $m
        if ($m.Claimed) {
            $lbl.ForeColor = [System.Drawing.Color]::Gray
            $btn.Text = "Selesai"
            $btn.Enabled = $false
        } elseif ($m.Progress -ge $m.Target) {
            $lbl.ForeColor = $ColorSuccess
            $btn.Text = "Klaim Rp {0:N0}" -f $reward
            $btn.Enabled = $true
        } else {
            $lbl.ForeColor = $ColorText
            $btn.Text = "Klaim Rp {0:N0}" -f $reward
            $btn.Enabled = $false
        }
    }
}

function Get-Workers {
    if ($null -eq $Global:GameState.PSObject.Properties['Workers'] -or $null -eq $Global:GameState.Workers) {
        $Global:GameState | Add-Member -MemberType NoteProperty -Name "Workers" -Value ([PSCustomObject]@{ Count = 0; Xp = 0.0 }) -Force
    }
    return $Global:GameState.Workers
}

function Add-WorkerXp([double]$amount) {
    $w = Get-Workers
    $w | Add-Member -MemberType NoteProperty -Name Xp -Value (([double]$w.Xp) + $amount) -Force
}

function Get-WorkerLevel {
    $w = Get-Workers
    $xpPer = (Get-Cfg 'WorkerXpPerLevel' 10.0)
    if ($xpPer -le 0) { $xpPer = 10.0 }
    return ([int][Math]::Floor(([double]$w.Xp) / $xpPer) + 1)
}

function Get-WorkerHireCost {
    $w = Get-Workers
    return (Get-Cfg 'WorkerBaseCost' 25000.0) * [Math]::Pow((Get-Cfg 'WorkerCostGrowth' 1.35), [int]$w.Count)
}

# Nama manusia 2~3 kata (depan [tengah] belakang)
$script:WorkerFirstNames = @("Andi","Budi","Citra","Dewi","Eko","Fitri","Gilang","Hana","Irfan","Joko","Kartika","Lutfi","Maya","Nanda","Oscar","Putri","Rizky","Sari","Tono","Umar","Vina","Wahyu","Yanti","Zaki","Bagus","Cindy","Dedi","Endah","Fajar","Gita","Hendra","Indah")
$script:WorkerMidNames = @("Putra","Putri","Pratama","Wibowo","")
$script:WorkerLastNames = @("Santoso","Wijaya","Saputra","Hidayat","Nugroho","Maulana","Firmansyah","Kusuma","Halim","Setiawan","Ramadhan","Tanjung","Simanjuntak","Wibowo","Siregar")

function Get-RandomWorkerName {
    $n = $script:WorkerFirstNames[(Get-Random -Minimum 0 -Maximum $script:WorkerFirstNames.Count)]
    $m = $script:WorkerMidNames[(Get-Random -Minimum 0 -Maximum $script:WorkerMidNames.Count)]
    if ($m -ne "") { $n = "$n $m" }
    $l = $script:WorkerLastNames[(Get-Random -Minimum 0 -Maximum $script:WorkerLastNames.Count)]
    return "$n $l"
}

# Buat 1 entri pekerja. veteran=$true utk migrasi save lama (statistik acak agar berbeda tiap nama)
function New-WorkerEntry([bool]$veteran) {
    if ($veteran) {
        $lvl = Get-Random -Minimum 1 -Maximum 4
        $hours = [Math]::Round((Get-Random -Minimum 20 -Maximum 400) * ($lvl / 2.0), 1)
        $built = Get-Random -Minimum 0 -Maximum ($lvl * 3 + 1)
    } else {
        $lvl = 1; $hours = 0.0; $built = 0
    }
    # Id 8 karakter hex acak (GUID) - tabrakan antar pekerja bisa diabaikan
    $wid = [Guid]::NewGuid().ToString("N").Substring(0, 8)
    return [PSCustomObject]@{ Id = $wid; Name = (Get-RandomWorkerName); Level = $lvl; Hours = $hours; Built = $built }
}

# Sinkron roster dgn Count: kekurangan diisi pekerja veteran acak (migrasi save lama)
function Get-WorkerRoster {
    $w = Get-Workers
    $rp = $w.PSObject.Properties['Roster']
    $roster = @()
    if ($null -ne $rp -and $null -ne $rp.Value) { $roster = @($rp.Value) }
    $changed = $false
    while ($roster.Count -lt ([int]$w.Count)) { $roster = @($roster) + (New-WorkerEntry $true); $changed = $true }
    if ($roster.Count -gt ([int]$w.Count)) { $roster = @($roster | Select-Object -First ([int]$w.Count)); $changed = $true }
    if ($null -eq $rp -or $changed) { $w | Add-Member -MemberType NoteProperty -Name Roster -Value $roster -Force }
    return $roster
}

function Get-HouseWorkerIds($h) {
    $p = $h.PSObject.Properties['WorkerIds']
    if ($null -eq $p -or $null -eq $p.Value) { return @() }
    return @($p.Value)
}

# Map id pekerja -> ID pendek rumah yang sedang dikerjakannya (hanya rumah yang belum selesai)
function Get-BusyWorkerMap {
    $map = @{}
    foreach ($h in @(Get-Houses)) {
        if (Test-HouseDone $h) { continue }
        $hid = Get-ShortId $h
        foreach ($wid in (Get-HouseWorkerIds $h)) { $map[[string]$wid] = $hid }
    }
    return $map
}

# Id pekerja yang sedang ditugaskan di rumah yang belum selesai
function Get-BusyWorkerIds {
    $busy = @{}
    foreach ($k in @((Get-BusyWorkerMap).Keys)) { $busy[[string]$k] = $true }
    return $busy
}

function Update-WorkerUI {
    if ($null -eq $Global:GameState) { return }
    $w = Get-Workers
    $lvl = Get-WorkerLevel
    $xpPer = (Get-Cfg 'WorkerXpPerLevel' 10.0)
    if ($xpPer -le 0) { $xpPer = 10.0 }
    $xpInLvl = ([double]$w.Xp) - (($lvl - 1) * $xpPer)
    $lblWorkerInfo.Text = "Pekerja: {0} total | siap {1} | bekerja {2} | Level {3} | XP {4:N0}/{5:N0} | kecepatan +{6:N0}%" -f `
        [int]$w.Count, (Get-FreeWorkers), (Get-BusyWorkers), $lvl, $xpInLvl, $xpPer, (((Get-WorkerSpeedFactor) - 1.0) * 100)
    $cost = Get-WorkerHireCost
    $btnWorkerHire.Text = "Rekrut Pekerja (Rp {0:N0})" -f $cost
    $btnWorkerHire.Enabled = ([double]$Global:GameState.Player.Money -ge $cost)
    # Tabel pekerja di-reload MANUAL (membangun ulang ListView tiap detik terasa berat).
    # Rebuild hanya saat: pertama kali, tombol Refresh, atau jumlah pekerja berubah (rekrut).
    # Sisanya hanya label pewaktu yang diperbarui (murah): "Diperbarui N detik lalu".
    $roster = @(Get-WorkerRoster)
    $busyMap = Get-BusyWorkerMap
    $busySig = @($busyMap.Keys | Sort-Object) -join ","
    $elapsed = [int]([DateTime]::Now - $script:WorkersRefreshTime).TotalSeconds
    if ($elapsed -lt 0) { $elapsed = 0 }
    $lblWorkersRefresh.Text = "Diperbarui {0} detik lalu" -f $elapsed
    # Rebuild juga bila himpunan pekerja yang sibuk berubah (kolom Status tetap segar).
    # Ini event-driven (hanya saat pekerja mulai/selesai menugaskan), bukan reload tiap detik,
    # jadi tabel tetap ringan sesuai desain reload manual.
    if ((-not $script:WorkersTableDirty) -and $roster.Count -eq $script:WorkersRosterCount -and $busySig -eq $script:WorkersBusySig) { return }
    $script:WorkersTableDirty = $false
    $script:WorkersRosterCount = $roster.Count
    $script:WorkersBusySig = $busySig
    $script:WorkersRefreshTime = [DateTime]::Now
    $lblWorkersRefresh.Text = "Diperbarui 0 detik lalu"
    $lvWorkers.BeginUpdate()
    $lvWorkers.Items.Clear()
    $wno = 0
    foreach ($wk in $roster) {
        $wno++
        $item = New-Object System.Windows.Forms.ListViewItem([string]$wno)
        [void]$item.SubItems.Add([string]$wk.Id)
        [void]$item.SubItems.Add([string]$wk.Name)
        [void]$item.SubItems.Add([string][int]$wk.Level)
        [void]$item.SubItems.Add(("{0:N1} jam" -f [double]$wk.Hours))
        [void]$item.SubItems.Add([string][int]$wk.Built)
        if ($busyMap.ContainsKey([string]$wk.Id)) {
            [void]$item.SubItems.Add(("Sedang mengerjakan rumah ID={0}" -f $busyMap[[string]$wk.Id]))
            $item.ForeColor = [System.Drawing.Color]::Gray
        } else {
            [void]$item.SubItems.Add("Bebas")
        }
        [void]$lvWorkers.Items.Add($item)
    }
    $lvWorkers.EndUpdate()
}

function Hire-Worker {
    $cost = Get-WorkerHireCost
    if ([double]$Global:GameState.Player.Money -lt $cost) {
        [System.Windows.Forms.MessageBox]::Show(("Uang tidak cukup! Butuh Rp {0:N0}" -f $cost))
        return
    }
    Add-PlayerMoney (-$cost) "RekrutPekerja" "pekerja baru"
    $w = Get-Workers
    $roster = @(Get-WorkerRoster)
    $w | Add-Member -MemberType NoteProperty -Name Count -Value (([int]$w.Count) + 1) -Force
    $roster = @($roster) + (New-WorkerEntry $false)   # pekerja baru: nama acak, level/jam/built mulai nol
    $w | Add-Member -MemberType NoteProperty -Name Roster -Value $roster -Force
    Update-WorkerUI
    Update-BuildUI
    Update-AllUI
}

$btnWorkerHire.Add_Click({ Hire-Worker })
$btnWorkersRefresh.Add_Click({ $script:WorkersTableDirty = $true; Update-WorkerUI })

$btnClaim1.Add_Click({ Claim-Contract 1 })
$btnClaim2.Add_Click({ Claim-Contract 2 })
$btnClaim3.Add_Click({ Claim-Contract 3 })

function Update-WorkStatsUI {
    if ($null -eq $Global:GameState) { return }
    $lblStatMath.Text = ("Matematika: {0} benar, {1} salah, {2} skip | Reward Rp {3:N0}" -f (Get-WorkStat 'MathCorrect'), (Get-WorkStat 'MathWrong'), (Get-WorkStat 'MathSkip'), (Get-WorkStat 'MathReward'))
    $done = Get-WorkStat 'TypeDone'
    $avgSim = 0.0
    if ($done -gt 0) { $avgSim = (Get-WorkStat 'TypeSimilaritySum') / $done * 100 }
    $lblStatType.Text = ("Ketik Ulang: {0} selesai | Kemiripan rata-rata {1:N0}% | Cash Rp {2:N0}" -f $done, $avgSim, (Get-WorkStat 'TypeCash'))
    $lblStatBuild.Text = ("Bangunan: {0} dibangun, {1} terjual | Belanja Rp {2:N0} | Pendapatan jual Rp {3:N0}" -f (Get-WorkStat 'HouseBuilt'), (Get-WorkStat 'HouseSold'), (Get-WorkStat 'HouseSpend'), (Get-WorkStat 'HouseIncome'))
    $total = (Get-WorkStat 'MathReward') + (Get-WorkStat 'TypeCash') + (Get-WorkStat 'HouseIncome') + (Get-WorkStat 'ContractReward')
    $lblStatTotal.Text = "Total penghasilan kerja: Rp {0:N0}" -f $total
}

$btnMenuStat.Add_Click({ Show-WorkPanel $panelStat; Update-WorkStatsUI })
$btnMenuMath.Add_Click({ Show-WorkPanel $panelMath; Start-MathSession; Generate-MathQuestion })
$btnMenuType.Add_Click({ Show-WorkPanel $panelType; Start-TypeSession; Generate-TypeQuestion })
$btnMenuContract.Add_Click({ Show-WorkPanel $panelContract; Update-ContractsUI })
$btnGoodsMarket.Add_Click({ Show-GoodsPanel $panelMarket; Update-MarketUI })
$btnGoodsBuild.Add_Click({ Show-GoodsPanel $panelBuild; Update-BuildUI })
$btnGoodsWorker.Add_Click({ Show-GoodsPanel $panelWorker; Update-WorkerUI })
$btnGoodsToko.Add_Click({ Show-GoodsPanel $panelGoodsOpen; Set-GoodsOpenUi "TOKO" })
$btnGoodsPabrik.Add_Click({ Show-GoodsPanel $panelGoodsOpen; Set-GoodsOpenUi "PABRIK" })
$btnGoodsTambang.Add_Click({
    $mines = @(Get-GoodsBusinesses | Where-Object { [string](Get-EntryField $_ 'Jenis') -eq 'TAMBANG' })
    if ($mines.Count -gt 0) {
        Show-GoodsPanel $panelGoodsMine
        Update-MiningUi $mines[0]
    } else {
        Show-GoodsPanel $panelGoodsOpen
        Set-GoodsOpenUi "TAMBANG"
    }
})
$cboGoodsProduct.Add_SelectedIndexChanged({ Update-GoodsChainUi })
$btnGoodsOpen.Add_Click({ Open-GoodsBusiness })
# Buka tab Barang & Jasa -> tampilkan panel terakhir (default: Pasar Rumah)
$tabGoods.Add_Enter({
    # Re-assert lebar kolom menu (SplitterDistance bisa ter-clamp saat layout awal)
    try {
        if ($splitGoods.Width -ge 800 -and $splitGoods.SplitterDistance -ne 260) { $splitGoods.SplitterDistance = 260 }
    } catch { }
    if ($Global:GoodsPanelLast -eq $panelGoodsMine) {
        $mines = @(Get-GoodsBusinesses | Where-Object { [string](Get-EntryField $_ 'Jenis') -eq 'TAMBANG' })
        if ($mines.Count -gt 0) {
            Show-GoodsPanel $panelGoodsMine
            Update-MiningUi $mines[0]
        } else {
            Show-GoodsPanel $panelGoodsOpen
            Set-GoodsOpenUi "TAMBANG"
        }
    } elseif ($null -ne $Global:GoodsPanelLast) { Show-GoodsPanel $Global:GoodsPanelLast }
    else { Show-GoodsPanel $panelMarket }
})
$btnMarketBuy.Add_Click({ Buy-MarketHouse })
$btnMarketWithdraw.Add_Click({
    if ($lvMarketList.SelectedItems.Count -eq 0) { return }
    $id = $lvMarketList.SelectedItems[0].Tag
    if (Send-HouseRequest (@{ Action = "Tarik"; ListingId = [string]$id; Profile = $Global:ActiveProfileName })) {
        [System.Windows.Forms.MessageBox]::Show("Permintaan tarik iklan dikirim - rumah tetap milik Anda.")
    } else {
        [System.Windows.Forms.MessageBox]::Show("Gagal menulis antrian permintaan (house_requests.json). Coba lagi.")
    }
})
$btnRentToggle.Add_Click({ Toggle-Rent })
$btnFacilityAdd.Add_Click({ Add-FacilityToSelected })

function Generate-MathQuestion {
    $lim = [Math]::Min(4 + [int]$Global:GameState.Sectors.Clicker.Level, 12)
    $op = Get-Random -Minimum 0 -Maximum 4
    switch ($op) {
        0 {
            $a = Get-Random -Minimum 2 -Maximum ($lim + 1); $b = Get-Random -Minimum 2 -Maximum ($lim + 1)
            $ans = $a + $b; $sym = "+"
        }
        1 {
            $a = Get-Random -Minimum 2 -Maximum ($lim + 1); $b = Get-Random -Minimum 2 -Maximum ($lim + 1)
            if ($b -gt $a) { $t = $a; $a = $b; $b = $t }
            $ans = $a - $b; $sym = "-"
        }
        2 {
            $a = Get-Random -Minimum 2 -Maximum 10; $b = Get-Random -Minimum 2 -Maximum 10
            $ans = $a * $b; $sym = "x"
        }
        3 {
            $b = Get-Random -Minimum 2 -Maximum 10; $ans = Get-Random -Minimum 2 -Maximum 10
            $a = $b * $ans; $sym = ":"
        }
    }
    $Global:MathCurrentAnswer = $ans
    # Pilihan ganda: 6 opsi unik (1 benar + 5 pengecoh), diacak, dipetakan ke tombol A-F
    $opts = New-Object System.Collections.ArrayList
    [void]$opts.Add([int]$ans)
    $d = 1
    while ($opts.Count -lt 6) {
        foreach ($delta in @($d, -$d)) {
            $cand = [int]($ans + $delta)
            if ($cand -ge 0 -and -not $opts.Contains($cand)) { [void]$opts.Add($cand) }
            if ($opts.Count -ge 6) { break }
        }
        $d++
    }
    $arr = @($opts | Get-Random -Count 6)
    for ($oi = 0; $oi -lt 6; $oi++) {
        $obtn = $Global:MathOptButtons[$oi]
        $obtn.Text = ("{0}. {1}" -f ([char](65 + $oi)), $arr[$oi])
        $obtn.Tag = [int]$arr[$oi]
        $obtn.BackColor = $ColorAccent
    }
    $lblMathSoal.Text = "Soal: $a $sym $b = ?"
    $Global:MathStartTime = [DateTime]::UtcNow
}

function Skip-MathQuestion([string]$reason) {
    Add-WorkStat 'MathSkip' 1
    Add-WorkLog $txtMathLog ("{0} {1} (jawaban: {2}) - streak bonus direset" -f $reason, $lblMathSoal.Text, $Global:MathCurrentAnswer)
    $Global:MathSession.Streak = 0
    Update-MathBonusUI
    Generate-MathQuestion
}

$btnMathSkip.Add_Click({ Skip-MathQuestion "SKIP" })

function Submit-MathAnswer([int]$val) {
    try {
        if ($val -eq $Global:MathCurrentAnswer) {
            $elapsed = ([DateTime]::UtcNow - $Global:MathStartTime).TotalSeconds
            $lvl = [int]$Global:GameState.Sectors.Clicker.Level
            $reward = $Global:Config.MathWorkRewardBase * $lvl
            Add-PlayerMoney $reward "KerjaMatematika" $lblMathSoal.Text
            if (Get-Command Sync-ClickerTabIncome -ErrorAction SilentlyContinue) {
                Sync-ClickerTabIncome -NowUtc ([DateTime]::UtcNow) -IsMainTabSelected (Test-DashboardMainTabSelected)
            }
            $Global:GameState.Flags | Add-Member -MemberType NoteProperty -Name "StockBuffUntil" -Value ([DateTime]::UtcNow.AddSeconds($Global:Config.MathWorkAutoSec).ToString('o')) -Force
            $Global:GameState.Flags | Add-Member -MemberType NoteProperty -Name "StockBuffMult" -Value $Global:Config.MathWorkAutoMult -Force
            if (Get-Command Sync-ClickerTabIncome -ErrorAction SilentlyContinue) {
                Sync-ClickerTabIncome -NowUtc ([DateTime]::UtcNow) -IsMainTabSelected (Test-DashboardMainTabSelected)
            }
            Add-WorkStat 'MathCorrect' 1
            Add-WorkStat 'MathReward' $reward

            # Streak bonus: 10 benar tanpa skip => +Rp 100rb (x2 jika sesi < 30 dtk)
            $Global:MathSession.Streak++
            Update-MathBonusUI
            Add-WorkLog $txtMathLog ("BENAR {0} jawaban: {1} (+Rp {2:N0}) - streak {3}/{4}" -f $lblMathSoal.Text, $val, $reward, $Global:MathSession.Streak, (Get-Cfg 'MathWorkStreakTarget' 10.0))
            $bonusMsg = ""
            $mTarget = [int](Get-Cfg 'MathWorkStreakTarget' 10.0)
            if ($Global:MathSession.Streak -ge $mTarget) {
                $sesElapsed = 99999.0
                if ($null -ne $Global:MathSession.StartUtc) { $sesElapsed = ([DateTime]::UtcNow - $Global:MathSession.StartUtc).TotalSeconds }
                $bonus = (Get-Cfg 'MathWorkStreakBonus' 100000.0)
                $fast = ($sesElapsed -lt (Get-Cfg 'MathWorkStreakFastSec' 30.0))
                if ($fast) { $bonus = $bonus * (Get-Cfg 'MathWorkStreakFastMult' 2.0) }
                Add-PlayerMoney $bonus "BonusSesiMatematika" ("$mTarget benar tanpa skip")
                Add-WorkStat 'MathReward' $bonus
                $fastTxt = ""
                if ($fast) { $fastTxt = " (cepat x{0})" -f (Get-Cfg 'MathWorkStreakFastMult' 2.0) }
                Add-WorkLog $txtMathLog ("BONUS SESI! {0} benar tanpa skip dalam {1} (+Rp {2:N0}){3}" -f $mTarget, (Format-WorkElapsed $sesElapsed), $bonus, $fastTxt)
                $bonusMsg = "`nBONUS SESI! {0} benar tanpa skip dalam {1} => +Rp {2:N0}{3}" -f $mTarget, (Format-WorkElapsed $sesElapsed), $bonus, $fastTxt
                $Global:MathSession.Streak = 0
                Update-MathBonusUI
            }
            
            $msg = "BENAR! +Rp $reward, Auto x$($Global:Config.MathWorkAutoMult) selama $($Global:Config.MathWorkAutoSec)s."
            if ($elapsed -lt 5) {
                $Global:GameState.Flags | Add-Member -MemberType NoteProperty -Name "ClickBuffUntil" -Value ([DateTime]::UtcNow.AddSeconds($Global:Config.MathWorkFastBonusClickSec).ToString('o')) -Force
                $Global:GameState.Flags | Add-Member -MemberType NoteProperty -Name "ClickBuffMult" -Value $Global:Config.MathWorkFastBonusClickMult -Force
                $msg += " CEPAT! Click x$($Global:Config.MathWorkFastBonusClickMult) selama $($Global:Config.MathWorkFastBonusClickSec)s."
            }
            $msg += $bonusMsg
            Add-WorkLog $txtMathLog ($msg.Replace("`n", " "))
            Generate-MathQuestion
            Update-AllUI
        } else {
            Add-WorkStat 'MathWrong' 1
            Add-WorkLog $txtMathLog ("SALAH {0} jawabanmu: {1} (benar: {2})" -f $lblMathSoal.Text, $val, $Global:MathCurrentAnswer)
            Generate-MathQuestion
        }
    } catch {}
}

# Klik tombol pilihan A-F = menjawab
foreach ($ob in $Global:MathOptButtons) {
    $ob.Add_Click({ try { Submit-MathAnswer ([int]$this.Tag) } catch {} })
}

function New-PseudoWord {
    $cons = @('b','c','d','f','g','h','j','k','l','m','n','p','r','s','t','v','z')
    $vows = @('a','e','i','o','u')
    $w = ""
    $syl = Get-Random -Minimum 2 -Maximum 4
    for ($i = 0; $i -lt $syl; $i++) { $w += ($cons | Get-Random) + ($vows | Get-Random) }
    if ((Get-Random -Minimum 0 -Maximum 3) -eq 0) { $w += ($cons | Get-Random) }
    return $w
}

function Generate-TypeQuestion {
    $n = Get-Random -Minimum 5 -Maximum 11
    $words = @(1..$n | ForEach-Object { New-PseudoWord })
    $target = $words -join " "
    $lblTypeText.Text = "Ketik: $target"
    $Global:TypeTarget = $target
    $txtTypeInput.Text = ""
}

# Pewaktu ketik ulang mulai saat pengguna mulai mengetik (keystroke pertama).
$txtTypeInput.Add_TextChanged({
    try {
        if ($null -ne $Global:TypeSession -and -not $Global:TypeSession.Active -and $txtTypeInput.Text.Length -gt 0 -and $Global:TypeTarget) {
            $Global:TypeSession.Active = $true
            $Global:TypeSession.StartUtc = [DateTime]::UtcNow
            Add-WorkLog $txtTypeLog "Mulai mengetik - pewaktu berjalan."
        }
    } catch {}
})

$btnTypeSubmit.Add_Click({
    $inputText = $txtTypeInput.Text
    $target = $Global:TypeTarget
    $lvl = [int]$Global:GameState.Sectors.Clicker.Level
    
    $matches = 0
    $len = [Math]::Min($inputText.Length, $target.Length)
    for ($i = 0; $i -lt $len; $i++) { if ($inputText[$i] -eq $target[$i]) { $matches++ } }
    $similarity = if ($target.Length -gt 0) { $matches / $target.Length } else { 0 }
    
    $nilai = $similarity * 10 * $lvl
    $cash = $nilai + 1000
    Add-PlayerMoney $cash "KerjaKetikUlang" ("kemiripan {0:N0}%" -f ($similarity * 100))
    Add-WorkStat 'TypeDone' 1
    Add-WorkStat 'TypeSimilaritySum' $similarity
    Add-WorkStat 'TypeCash' $cash

    # Log + hitung bonus ketik ulang: 10 task benar => +Rp 200rb (x2 jika < 30 dtk sejak mulai mengetik)
    $simPct = $similarity * 100.0
    $benar = ($simPct -ge (Get-Cfg 'TypeWorkBonusMinSimPct' 100.0))
    $bonusMsgT = ""
    Add-WorkLog $txtTypeLog ("Task selesai: kemiripan {0:N0}% - cash Rp {1:N0}{2}" -f $simPct, $cash, $(if ($benar) { " [BENAR]" } else { " [SALAH]" }))
    if ($benar) {
        $Global:TypeSession.Correct++
        Update-TypeBonusUI
        $tTarget = [int](Get-Cfg 'TypeWorkBonusTarget' 10.0)
        if ($Global:TypeSession.Correct -ge $tTarget) {
            $tElapsed = 99999.0
            if ($null -ne $Global:TypeSession.StartUtc) { $tElapsed = ([DateTime]::UtcNow - $Global:TypeSession.StartUtc).TotalSeconds }
            $tBonus = (Get-Cfg 'TypeWorkBonusCash' 200000.0)
            $tFast = ($tElapsed -lt (Get-Cfg 'TypeWorkBonusFastSec' 30.0))
            if ($tFast) { $tBonus = $tBonus * (Get-Cfg 'TypeWorkBonusFastMult' 2.0) }
            Add-PlayerMoney $tBonus "BonusKetikUlang" ("$tTarget task benar")
            Add-WorkStat 'TypeCash' $tBonus
            $tFastTxt = ""
            if ($tFast) { $tFastTxt = " (cepat x{0})" -f (Get-Cfg 'TypeWorkBonusFastMult' 2.0) }
            Add-WorkLog $txtTypeLog ("BONUS KETIK ULANG! {0} task benar dalam {1} (+Rp {2:N0}){3}" -f $tTarget, (Format-WorkElapsed $tElapsed), $tBonus, $tFastTxt)
            $bonusMsgT = "`nBONUS! {0} task benar dalam {1} => +Rp {2:N0}{3}" -f $tTarget, (Format-WorkElapsed $tElapsed), $tBonus, $tFastTxt
            $Global:TypeSession.Correct = 0
            Update-TypeBonusUI
        }
    }
    Add-WorkLog $txtTypeLog (("Selesai! Kemiripan: {0}% - Cash didapat: Rp {1:N0}{2}" -f [Math]::Round($simPct), $cash, $bonusMsgT.Replace("`n", " ")))
    Generate-TypeQuestion
    Update-AllUI
})

function Parse-UtcSafe([string]$s) {
    return [DateTime]::Parse($s, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
}

function Get-Houses {
    if ($null -eq $Global:GameState.PSObject.Properties['Houses']) {
        $Global:GameState | Add-Member -MemberType NoteProperty -Name "Houses" -Value @() -Force
    }
    $list = @($Global:GameState.Houses)
    foreach ($h in $list) {
        if ($null -ne $h.PSObject.Properties['TotalWork']) { continue }
        $typeName = "Rumah"
        $tProp = $h.PSObject.Properties['Type']
        if ($null -ne $tProp) { $typeName = [string]$tProp.Value }
        $t = Get-TypeNeeds $typeName
        $remaining = 0.0
        if ($null -ne $h.PSObject.Properties['EndUtc']) {
            try { $remaining = ((Parse-UtcSafe $h.EndUtc) - [DateTime]::UtcNow).TotalHours } catch { $remaining = 0.0 }
            if ($remaining -lt 0) { $remaining = 0.0 }
        }
        $done0 = $t.Work - $remaining
        if ($done0 -lt 0) { $done0 = 0.0 }
        $h | Add-Member -MemberType NoteProperty -Name TotalWork -Value $t.Work -Force
        $h | Add-Member -MemberType NoteProperty -Name WorkDone -Value $done0 -Force
        $h | Add-Member -MemberType NoteProperty -Name Workers -Value 1 -Force
    }
    return $list
}

function Get-TypeNeeds([string]$typeName) {
    $n = 0
    if ($typeName -match '(\d+)') { $n = [int]$matches[1] }
    if ($n -gt 0 -and $Global:Config.ContainsKey(("HouseType{0}_Hebel" -f $n))) {
        return [PSCustomObject]@{
            Known = $true
            Hebel = (Get-Cfg ("HouseType{0}_Hebel" -f $n) 0.0)
            Semen = (Get-Cfg ("HouseType{0}_Semen" -f $n) 0.0)
            Pasir = (Get-Cfg ("HouseType{0}_Pasir" -f $n) 0.0)
            Work  = (Get-Cfg ("HouseType{0}_WorkHours" -f $n) 90.0)
            Min   = [int](Get-Cfg ("HouseType{0}_MinWorkers" -f $n) 1.0)
        }
    }
    return [PSCustomObject]@{ Known = $false; Hebel = 0.0; Semen = 0.0; Pasir = 0.0; Work = 90.0; Min = 1 }
}

function Get-HouseValue($h) {
    $typeName = "Rumah"
    $tProp = $h.PSObject.Properties['Type']
    if ($null -ne $tProp) { $typeName = [string]$tProp.Value }
    if ($typeName -match '(\d+)') {
        $v = Get-Cfg ("HouseType{0}_Cost" -f [int]$matches[1]) 0.0
        if ($v -gt 0) { return $v }
    }
    return [double]$h.Cost
}

function Get-HouseBaseValue($h) {
    $c = 0.0
    $cP = $h.PSObject.Properties['Cost']
    if ($null -ne $cP) { try { $c = [double]$cP.Value } catch { $c = 0.0 } }
    if ($c -gt 0) { return $c }
    return (Get-HouseValue $h)
}

function Get-Materials {
    if ($null -eq $Global:GameState.PSObject.Properties['Materials'] -or $null -eq $Global:GameState.Materials) {
        $Global:GameState | Add-Member -MemberType NoteProperty -Name "Materials" -Value ([PSCustomObject]@{ Hebel = 0.0; Semen = 0.0; Pasir = 0.0 }) -Force
    }
    return $Global:GameState.Materials
}

function Get-BusyWorkers {
    # Hitung pekerja sibuk dari ID UNIK (sumber sama dgn kolom Status tabel pekerja),
    # bukan dari jumlah slot rumah. Dulu menghitung Σ slot -> rumah legacy / double-booking
    # membuat label "siap 0" padahal tabel menampilkan baris "Bebas".
    return @((Get-BusyWorkerIds).Keys).Count
}

function Get-FreeWorkers {
    # Konsisten dgn tabel pekerja: bebas = total - ID sibuk unik (Get-BusyWorkerIds).
    # Dengan ini label "siap X" selalu sama dgn jumlah baris berstatus "Bebas".
    $w = Get-Workers
    $free = ([int]$w.Count) - (Get-BusyWorkers)
    if ($free -lt 0) { $free = 0 }
    return $free
}

function Get-WorkerSpeedFactor {
    return 1.0 + ((Get-WorkerLevel) - 1) * (Get-Cfg 'WorkerSpeedBonusPerLvl' 0.02)
}

function Get-HouseRemainingSec($h) {
    $rem = [double]$h.TotalWork - [double]$h.WorkDone
    if ($rem -le 0) { return 0.0 }
    $speed = ([int]$h.Workers) * (Get-WorkerSpeedFactor) / 3600.0
    if ($speed -le 0) { return -1.0 }
    return $rem / $speed
}

function Advance-Houses {
    $roster = @(Get-WorkerRoster)
    $speed = Get-WorkerSpeedFactor
    foreach ($h in @(Get-Houses)) {
        if (Test-HouseDone $h) { continue }
        # Isi slot pekerja rumah dgn pekerja acak yang bebas (kompat rumah lama & penambahan pekerja)
        $wids = @(Get-HouseWorkerIds $h)
        $busy = Get-BusyWorkerIds
        while ($wids.Count -lt ([int]$h.Workers) -and $roster.Count -gt 0) {
            $free = @($roster | Where-Object { -not $busy.ContainsKey([string]$_.Id) })
            if ($free.Count -gt 0) { $pick = $free[(Get-Random -Minimum 0 -Maximum $free.Count)] }
            else { break }   # tidak ada pekerja bebas: slot dibiarkan kosong (jangan double-booking lintas rumah)
            $wids = @($wids) + [string]$pick.Id
            $busy[[string]$pick.Id] = $true
        }
        if ($wids.Count -gt 0) { $h | Add-Member -MemberType NoteProperty -Name WorkerIds -Value $wids -Force }
        $prev = [double]$h.WorkDone
        $whPerSec = ([int]$h.Workers) * $speed / 3600.0
        $h | Add-Member -MemberType NoteProperty -Name WorkDone -Value ($prev + $whPerSec) -Force
        # Kredit jam kerja utk tiap pekerja yang ditugaskan; level naik tiap 120 jam kerja
        if ($wids.Count -gt 0) {
            $perWorker = $speed / 3600.0
            foreach ($wid in $wids) {
                $wk = $roster | Where-Object { $_.Id -eq $wid } | Select-Object -First 1
                if ($null -ne $wk) {
                    $nh = ([double]$wk.Hours) + $perWorker
                    $wk | Add-Member -MemberType NoteProperty -Name Hours -Value $nh -Force
                    $nl = 1 + [int][Math]::Floor($nh / 120.0)
                    if ($nl -gt ([int]$wk.Level)) { $wk | Add-Member -MemberType NoteProperty -Name Level -Value $nl -Force }
                }
            }
        }
        # Rumah selesai tepat tick ini -> +1 item dibangun utk tiap pekerja penugasannya
        if ($prev -lt [double]$h.TotalWork -and ([double]$h.WorkDone) -ge [double]$h.TotalWork) {
            foreach ($wid in $wids) {
                $wk = $roster | Where-Object { $_.Id -eq $wid } | Select-Object -First 1
                if ($null -ne $wk) { $wk | Add-Member -MemberType NoteProperty -Name Built -Value (([int]$wk.Built) + 1) -Force }
            }
        }
    }
}

function Test-HouseDone($h) {
    $wd = $h.PSObject.Properties['WorkDone']
    $tw = $h.PSObject.Properties['TotalWork']
    if ($null -eq $wd -or $null -eq $tw) { return $false }
    return ([double]$wd.Value -ge [double]$tw.Value)
}

function Get-HouseById($id) {
    foreach ($h in @(Get-Houses)) { if ($h.Id -eq $id) { return $h } }
    return $null
}

# ID pendek 6 karakter (dari Id GUID) untuk identifikasi visual di tabel
function Get-ShortId($o) {
    $p = $o.PSObject.Properties['Id']
    if ($null -eq $p -or $null -eq $p.Value) { return "-" }
    $s = [string]$p.Value
    if ($s.Length -gt 6) { $s = $s.Substring(0, 6) }
    return $s.ToUpper()
}

function Get-HouseSellPrice($h) {
    return (Get-HouseBaseValue $h) * (1 + ((Get-Cfg 'BuildSellMarkupPct' 50.0) / 100))
}

function Get-HouseNet($price) {
    return $price * (1 - ((Get-Cfg 'SellTaxPct' 10.0) / 100))
}

function Get-Auction {
    if ($null -eq $Global:GameState.PSObject.Properties['Auction']) { return $null }
    return $Global:GameState.Auction
}

function Test-AuctionAlive($a) {
    if ($null -eq $a) { return $false }
    try { return ((Parse-UtcSafe $a.EndUtc) -gt [DateTime]::UtcNow) } catch { return $false }
}

function Get-AuctionPct($a) {
    $dur = (Get-Cfg 'AuctionDurationSec' 30.0)
    if ($dur -le 0) { $dur = 30.0 }
    $end = Parse-UtcSafe $a.EndUtc
    $prog = 1.0 - (($end - [DateTime]::UtcNow).TotalSeconds / $dur)
    if ($prog -lt 0) { $prog = 0.0 }
    if ($prog -gt 1) { $prog = 1.0 }
    return ([double]$a.StartPct + (([double]$a.EndPct) - ([double]$a.StartPct)) * $prog)
}

function Get-AuctionSellPrice($a, $h) {
    return (Get-HouseBaseValue $h) * (1 + (Get-AuctionPct $a) / 100)
}

function Get-BuildPurchasePlan {
    param($Needs, $Materials, [int]$FreeWorkers, [int]$WorkerCount, [double]$HebelPrice, [double]$SemenPrice, [double]$PasirPrice, [double]$WorkerBaseCost, [double]$WorkerCostGrowth, [int]$BusyWorkers = -1)

    if ($BusyWorkers -lt 0) { $BusyWorkers = [Math]::Max(0, $WorkerCount - $FreeWorkers) }
    $hebelShortage = [Math]::Max(0.0, [double]$Needs.Hebel - [double]$Materials.Hebel)
    $semenShortage = [Math]::Max(0.0, [double]$Needs.Semen - [double]$Materials.Semen)
    $pasirShortage = [Math]::Max(0.0, [double]$Needs.Pasir - [double]$Materials.Pasir)
    $workerShortage = [Math]::Max(0, $BusyWorkers + [int]$Needs.Min - $WorkerCount)
    $materialCost = ($hebelShortage * $HebelPrice) + ($semenShortage * $SemenPrice) + ($pasirShortage * $PasirPrice)
    $workerCost = 0.0
    for ($i = 0; $i -lt $workerShortage; $i++) {
        $workerCost += $WorkerBaseCost * [Math]::Pow($WorkerCostGrowth, $WorkerCount + $i)
    }
    $hasShortage = ($hebelShortage -gt 0 -or $semenShortage -gt 0 -or $pasirShortage -gt 0 -or $workerShortage -gt 0)
    return [PSCustomObject]@{
        Hebel         = $hebelShortage
        Semen         = $semenShortage
        Pasir         = $pasirShortage
        Workers       = $workerShortage
        MaterialCost  = $materialCost
        WorkerCost    = $workerCost
        TotalCost     = $materialCost + $workerCost
        HasShortage   = $hasShortage
    }
}

function Format-BuildShortageMessage($Plan, [string]$TypeName, [double]$Money) {
    $lines = @("Kebutuhan auto-beli untuk ${TypeName}:", "")
    if ($Plan.Hebel -gt 0) { $lines += ("* Hebel kurang {0:0.####} pcs" -f $Plan.Hebel) }
    if ($Plan.Semen -gt 0) { $lines += ("* Semen kurang {0:0.####} sak" -f $Plan.Semen) }
    if ($Plan.Pasir -gt 0) { $lines += ("* Pasir kurang {0:0.####} meter kubik" -f $Plan.Pasir) }
    if ($Plan.Workers -gt 0) { $lines += ("* Pekerja kurang {0} orang" -f $Plan.Workers) }
    $lines += ""
    $lines += ("Total auto-beli (selisih): Rp {0:N2}" -f $Plan.TotalCost)
    $lines += ("Cash saat ini: Rp {0:N2}" -f $Money)
    return ($lines -join [Environment]::NewLine)
}

function Show-BuildNotice([string]$Message, [string]$Title) {
    [void][System.Windows.Forms.MessageBox]::Show($Message, $Title)
}

function Confirm-BuildAutoBuy([string]$Message) {
    $answer = [System.Windows.Forms.MessageBox]::Show($Message, "Konfirmasi Auto-Beli", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
    return ($answer -eq [System.Windows.Forms.DialogResult]::Yes)
}

function Invoke-BuildAutoPurchase($Plan) {
    $m = Get-Materials
    if ($Plan.Hebel -gt 0) { $m | Add-Member -MemberType NoteProperty -Name Hebel -Value (([double]$m.Hebel) + $Plan.Hebel) -Force }
    if ($Plan.Semen -gt 0) { $m | Add-Member -MemberType NoteProperty -Name Semen -Value (([double]$m.Semen) + $Plan.Semen) -Force }
    if ($Plan.Pasir -gt 0) { $m | Add-Member -MemberType NoteProperty -Name Pasir -Value (([double]$m.Pasir) + $Plan.Pasir) -Force }
    if ($Plan.Workers -gt 0) {
        $w = Get-Workers
        $roster = @(Get-WorkerRoster)
        for ($i = 0; $i -lt $Plan.Workers; $i++) { $roster = @($roster) + (New-WorkerEntry $false) }
        $w | Add-Member -MemberType NoteProperty -Name Count -Value (([int]$w.Count) + $Plan.Workers) -Force
        $w | Add-Member -MemberType NoteProperty -Name Roster -Value $roster -Force
        Add-WorkStat 'HouseSpend' $Plan.WorkerCost
    }
}

function Build-House([string]$typeName) {
    $t = Get-TypeNeeds $typeName
    if (-not $t.Known) {
        Show-BuildNotice "Tipe bangunan tidak dikenal." "Bangun Rumah"
        return
    }
    $m = Get-Materials
    $free = Get-FreeWorkers
    $busy = Get-BusyWorkers
    $w = Get-Workers
    $plan = Get-BuildPurchasePlan -Needs $t -Materials $m -FreeWorkers $free -WorkerCount ([int]$w.Count) -BusyWorkers $busy `
        -HebelPrice (Get-Cfg 'HebelPrice' 300.0) -SemenPrice (Get-Cfg 'SemenPrice' 2000.0) -PasirPrice (Get-Cfg 'PasirPrice' 15000.0) `
        -WorkerBaseCost (Get-Cfg 'WorkerBaseCost' 25000.0) -WorkerCostGrowth (Get-Cfg 'WorkerCostGrowth' 1.35)
    if ($plan.HasShortage) {
        $message = Format-BuildShortageMessage $plan $typeName ([double]$Global:GameState.Player.Money)
        if ($plan.TotalCost -gt [double]$Global:GameState.Player.Money) {
            $message += [Environment]::NewLine + "Uang tidak cukup untuk auto-beli. Tidak ada state yang diubah."
            Show-BuildNotice $message "Kebutuhan $typeName"
            return
        }
        $message += [Environment]::NewLine + ("Cash setelah pembelian: Rp {0:N2}" -f ([double]$Global:GameState.Player.Money - $plan.TotalCost))
        $message += [Environment]::NewLine + "Lanjutkan auto-beli dan pembangunan?"
        if (-not (Confirm-BuildAutoBuy $message)) { return }
        Add-PlayerMoney (-$plan.TotalCost) "BangunOtomatis" ("${typeName}: selisih bahan dan $($plan.Workers) pekerja")
        Invoke-BuildAutoPurchase $plan
        $m = Get-Materials
        $free = Get-FreeWorkers
    }
    if ($free -lt $t.Min) {
        Show-BuildNotice ("Pekerja masih kurang: butuh min {0}, siap {1}." -f $t.Min, $free) "Bangun Rumah"
        return
    }
    if (([double]$m.Hebel) -lt $t.Hebel -or ([double]$m.Semen) -lt $t.Semen -or ([double]$m.Pasir) -lt $t.Pasir) {
        Show-BuildNotice "Bahan masih kurang setelah auto-beli. Pembangunan dibatalkan." "Bangun Rumah"
        return
    }
    $m | Add-Member -MemberType NoteProperty -Name Hebel -Value (([double]$m.Hebel) - $t.Hebel) -Force
    $m | Add-Member -MemberType NoteProperty -Name Semen -Value (([double]$m.Semen) - $t.Semen) -Force
    $m | Add-Member -MemberType NoteProperty -Name Pasir -Value (([double]$m.Pasir) - $t.Pasir) -Force
    $matCost = ($t.Hebel * (Get-Cfg 'HebelPrice' 300.0)) + ($t.Semen * (Get-Cfg 'SemenPrice' 2000.0)) + ($t.Pasir * (Get-Cfg 'PasirPrice' 15000.0))
    $house = [PSCustomObject]@{
        Id        = [Guid]::NewGuid().ToString("N")
        Type      = $typeName
        TotalWork = $t.Work
        WorkDone  = 0.0
        Workers   = $free
        Cost      = $matCost
    }
    $Global:GameState.Houses = @(@(Get-Houses) + @($house))
    Add-WorkStat 'HouseBuilt' 1
    Add-WorkStat 'HouseSpend' $matCost
    Update-BuildUI
    Update-WorkStatsUI
    Update-AllUI
}

function Get-FacilityDefs {
    $list = @()
    foreach ($n in @('Carport','Taman','Kolam','Rooftop')) {
        $cost = Get-Cfg ("Facility_{0}_Cost" -f $n) 0.0
        if ($cost -gt 0) {
            $list += [PSCustomObject]@{ Name = $n; Cost = $cost; RentPct = (Get-Cfg ("Facility_{0}_RentPct" -f $n) 0.0) }
        }
    }
    return @($list)
}

$Global:HousePayoutAppliedIds = @()

function Process-HousePayout {
    param([switch]$SkipSchedule)

    if (-not $SkipSchedule -and (Get-Command Invoke-UiJsonOperation -ErrorAction SilentlyContinue)) {
        $scheduleResult = Invoke-UiJsonOperation -Key 'Dashboard-HousePayout' -LockPaths @("$Global:HouseMarketPath.lock") -Operation { Process-HousePayout -SkipSchedule }
        return $scheduleResult
    }
    if ($Global:ActiveProfileName -eq "" -or $null -eq $Global:GameState) { return }
    try {
        $list = @(Get-HouseMarketME)
        $changed = $false
        foreach ($e in $list) {
            $lbP = $e.PSObject.Properties['ListedBy']
            if ($null -eq $lbP -or [string]$lbP.Value -ine $Global:ActiveProfileName) { continue }
            $psP = $e.PSObject.Properties['PayoutStatus']
            if ($null -eq $psP -or [string]$psP.Value -ne "Menunggu") { continue }
            $iP = $e.PSObject.Properties['Id']
            $lid = ""
            if ($null -ne $iP) { $lid = [string]$iP.Value }
            if ($Global:HousePayoutAppliedIds -contains $lid) {
                $e | Add-Member -MemberType NoteProperty -Name PayoutStatus -Value "Lunas" -Force
                $changed = $true
                continue
            }
            $nom = 0.0
            $nP = $e.PSObject.Properties['PayoutNominal']
            if ($null -ne $nP) { try { $nom = [double]$nP.Value } catch { $nom = 0.0 } }
            Add-PlayerMoney $nom "PayoutJualRumah" "payout penjualan rumah"
            Add-WorkStat 'HouseSold' 1
            Add-WorkStat 'HouseIncome' $nom
            $bonusPct = (Get-Cfg 'SellMaterialBonusPct' 2.0) / 100.0
            $tB = Get-TypeNeeds ([string]$e.Type)
            if ($null -ne $tB) {
                $mB = Get-Materials
                $bHebel = $tB.Hebel * $bonusPct
                $bSemen = $tB.Semen * $bonusPct
                $bPasir = $tB.Pasir * $bonusPct
                $mB | Add-Member -MemberType NoteProperty -Name Hebel -Value (([double]$mB.Hebel) + $bHebel) -Force
                $mB | Add-Member -MemberType NoteProperty -Name Semen -Value (([double]$mB.Semen) + $bSemen) -Force
                $mB | Add-Member -MemberType NoteProperty -Name Pasir -Value (([double]$mB.Pasir) + $bPasir) -Force
            }
            $Global:GameState.Houses = @(@(Get-Houses) | Where-Object { $_.Id -ne $lid })
            $Global:HousePayoutAppliedIds += $lid
            $e | Add-Member -MemberType NoteProperty -Name PayoutStatus -Value "Lunas" -Force
            $changed = $true
            Write-Host ("[PASAR] Payout Rp {0:N0} masuk ke profil {1} - lunas" -f $nom, $Global:ActiveProfileName) -ForegroundColor Green
        }
        if ($changed) {
            Save-HouseMarketME $list | Out-Null
            Update-BuildUI
            Update-WorkStatsUI
            Update-AllUI
        }
    } catch {
        Write-Host ("[PASAR][ERROR] Proses payout: " + $_.Exception.Message) -ForegroundColor Red
    }
}

function Process-HouseBuyer {
    param([switch]$SkipSchedule)

    if (-not $SkipSchedule -and (Get-Command Invoke-UiJsonOperation -ErrorAction SilentlyContinue)) {
        $scheduleResult = Invoke-UiJsonOperation -Key 'Dashboard-HouseBuyer' -LockPaths @("$Global:HouseMarketPath.lock") -Operation { Process-HouseBuyer -SkipSchedule }
        return $scheduleResult
    }
    if ($Global:ActiveProfileName -eq "" -or $null -eq $Global:GameState) { return }
    try {
        foreach ($e in @(Get-HouseMarketME)) {
            $bP = $e.PSObject.Properties['Pembeli']
            if ($null -eq $bP -or $null -eq $bP.Value) { continue }
            $jP = $bP.Value.PSObject.Properties['Jenis']
            if ($null -eq $jP -or [string]$jP.Value -ne "profil") { continue }
            $nP = $bP.Value.PSObject.Properties['Nama']
            if ($null -eq $nP -or [string]$nP.Value -ine $Global:ActiveProfileName) { continue }
            $rid = ""
            $iP = $e.PSObject.Properties['Id']
            if ($null -ne $iP) { $rid = [string]$iP.Value }
            if ($rid -eq "") { continue }
            $already = $false
            foreach ($r in (Get-Rentals)) { if ([string]$r.Id -eq $rid) { $already = $true; break } }
            if ($already) { continue }
            $price = 0.0
            $hjP = $e.PSObject.Properties['HargaJual']
            if ($null -ne $hjP) { try { $price = [double]$hjP.Value } catch { $price = 0.0 } }
            if ($price -le 0) {
                $hsP = $e.PSObject.Properties['HargaSekarang']
                if ($null -ne $hsP) { try { $price = [double]$hsP.Value } catch { $price = 0.0 } }
            }
            if ($price -le 0) { continue }
            if ([double]$Global:GameState.Player.Money -lt $price) { continue }
            $ok = Invoke-WithFileLock -Path "$Global:HouseMarketPath.lock" -TimeoutMs 2000 -ScriptBlock {
                $fresh = @(Get-HouseMarketME)
                foreach ($x in $fresh) {
                    $xId = $x.PSObject.Properties['Id']
                    if ($null -eq $xId -or [string]$xId.Value -ne $rid) { continue }
                    $x | Add-Member -MemberType NoteProperty -Name Diambil -Value $true -Force
                }
                return (Save-HouseMarketME $fresh -LockHeld)
            }
            if (-not $ok) { continue }
            $type = "Rumah"
            $tP = $e.PSObject.Properties['Type']
            if ($null -ne $tP -and $tP.Value) { $type = [string]$tP.Value }
            $cost = 0.0
            $cP = $e.PSObject.Properties['Cost']
            if ($null -ne $cP) { try { $cost = [double]$cP.Value } catch { $cost = 0.0 } }
            $fac = @()
            $fP = $e.PSObject.Properties['Facilities']
            if ($null -ne $fP -and $null -ne $fP.Value) { $fac = @($fP.Value) }
            Add-PlayerMoney (-$price) "BeliRumah" $rid
            $rental = [PSCustomObject]@{ Id = $rid; Type = $type; Cost = $cost; Facilities = $fac; Renting = $true }
            $Global:GameState.Rentals = @(Get-Rentals) + @($rental)
            Add-WorkStat 'HouseBought' 1
            Update-MarketUI
            Update-AllUI
            Write-Host ("[PASAR] Rumah {0} resmi milik profil {1} (Rp {2:N0}) - masuk Rumah Milik (Sewa)" -f $rid.Substring(0, [Math]::Min(8, $rid.Length)), $Global:ActiveProfileName, $price) -ForegroundColor Green
        }
    } catch {
        Write-Host ("[PASAR][ERROR] Proses ambil rumah beli: " + $_.Exception.Message) -ForegroundColor Red
    }
}

function Get-Rentals {
    if ($null -eq $Global:GameState.PSObject.Properties['Rentals'] -or $null -eq $Global:GameState.Rentals) {
        $Global:GameState | Add-Member -MemberType NoteProperty -Name "Rentals" -Value @() -Force
    }
    return @($Global:GameState.Rentals)
}

function Get-RentPerHour($r) {
    $base = (Get-HouseBaseValue $r) * ((Get-Cfg 'RentYieldPctPerHour' 0.10) / 100.0)
    $mult = 1.0
    $fProp = $r.PSObject.Properties['Facilities']
    if ($null -ne $fProp -and $null -ne $fProp.Value) {
        foreach ($fn in @($fProp.Value)) {
            $mult += ((Get-Cfg ("Facility_{0}_RentPct" -f $fn) 0.0) / 100.0)
        }
    }
    return $base * $mult
}

function Advance-Rentals([double]$sec) {
    foreach ($r in (Get-Rentals)) {
        $on = $r.PSObject.Properties['Renting']
        if ($null -ne $on -and $on.Value) {
            $gain = (Get-RentPerHour $r) * $sec / 3600.0
            $Global:GameState.Player.Money += $gain
            Add-LedgerBuffered "SewaRumah" $gain "agregat per menit"
            $earned = 0.0
            $ep = $r.PSObject.Properties['Earned']
            if ($null -ne $ep) { try { $earned = [double]$ep.Value } catch { $earned = 0.0 } }
            $r | Add-Member -MemberType NoteProperty -Name Earned -Value ($earned + $gain) -Force
        }
    }
}

function Buy-MarketHouse {
    if ($lvMarketList.SelectedItems.Count -eq 0) { return }
    $id = $lvMarketList.SelectedItems[0].Tag
    $entry = $null
    foreach ($m in @(Get-HouseMarketME)) {
        $idP = $m.PSObject.Properties['Id']
        if ($null -ne $idP -and $idP.Value -eq $id) { $entry = $m; break }
    }
    if ($null -eq $entry) { return }
    $stP = $entry.PSObject.Properties['Status']
    $status = "DIJUAL"
    if ($null -ne $stP -and $stP.Value) { $status = [string]$stP.Value }
    if ($status -ne "DIJUAL") {
        [System.Windows.Forms.MessageBox]::Show("Rumah itu sudah tidak tersedia (status: " + $status + ").")
        return
    }
    $spP = $entry.PSObject.Properties['ListedBy']
    $seller = ""
    if ($null -ne $spP -and $null -ne $spP.Value) { $seller = [string]$spP.Value }
    if ($seller -eq "") {
        $spP2 = $entry.PSObject.Properties['Seller']
        if ($null -ne $spP2 -and $null -ne $spP2.Value) { $seller = [string]$spP2.Value }
    }
    if ($seller -ieq $Global:ActiveProfileName) {
        [System.Windows.Forms.MessageBox]::Show("Itu rumah Anda sendiri - gunakan tombol Tarik Iklan untuk menariknya dari pasar.")
        return
    }
    $price = 0.0
    $pp = $entry.PSObject.Properties['HargaSekarang']
    if ($null -ne $pp) { try { $price = [double]$pp.Value } catch { $price = 0.0 } }
    if ($price -le 0) {
        $pp2 = $entry.PSObject.Properties['Price']
        if ($null -ne $pp2) { try { $price = [double]$pp2.Value } catch { $price = 0.0 } }
    }
    if ($price -le 0) {
        [System.Windows.Forms.MessageBox]::Show("Harga rumah tidak valid.")
        return
    }
    if ([double]$Global:GameState.Player.Money -lt $price) {
        [System.Windows.Forms.MessageBox]::Show(("Cash kurang. Harga Rp {0:N0}, cash Rp {1:N0}." -f $price, [double]$Global:GameState.Player.Money))
        return
    }
    if (Send-HouseRequest (@{ Action = "Beli"; ListingId = [string]$id; Profile = $Global:ActiveProfileName; Harga = $price })) {
        [System.Windows.Forms.MessageBox]::Show(("Permintaan beli Rp {0:N0} dikirim - MarketEngine memprosesnya dalam beberapa detik; rumah masuk tab Sewa setelah itu." -f $price))
    } else {
        [System.Windows.Forms.MessageBox]::Show("Gagal menulis antrian permintaan (house_requests.json). Coba lagi.")
    }
}

function Toggle-Rent {
    if ($lvRentals.SelectedItems.Count -eq 0) { return }
    $rid = $lvRentals.SelectedItems[0].Tag
    foreach ($r in (Get-Rentals)) {
        if ($r.Id -ne $rid) { continue }
        $on = $false
        $op = $r.PSObject.Properties['Renting']
        if ($null -ne $op) { $on = [bool]$op.Value }
        $r | Add-Member -MemberType NoteProperty -Name Renting -Value (-not $on) -Force
        break
    }
    Update-MarketUI
}

function Add-FacilityToSelected {
    if ($lvRentals.SelectedItems.Count -eq 0) { return }
    $fname = ""
    if ($null -ne $cmbFacility.SelectedItem) { $fname = [string]$cmbFacility.SelectedItem }
    if ($fname -eq "") {
        [System.Windows.Forms.MessageBox]::Show("Pilih fasilitas dulu di daftar.")
        return
    }
    $rid = $lvRentals.SelectedItems[0].Tag
    foreach ($r in (Get-Rentals)) {
        if ($r.Id -ne $rid) { continue }
        $fac = @()
        $fp = $r.PSObject.Properties['Facilities']
        if ($null -ne $fp -and $null -ne $fp.Value) { $fac = @($fp.Value) }
        if ($fac -contains $fname) {
            [System.Windows.Forms.MessageBox]::Show(("Fasilitas {0} sudah terpasang di rumah ini." -f $fname))
            return
        }
        $cost = (Get-Cfg ("Facility_{0}_Cost" -f $fname) 0.0)
        if ([double]$Global:GameState.Player.Money -lt $cost) {
            [System.Windows.Forms.MessageBox]::Show(("Cash kurang. Butuh Rp {0:N0}, cash Rp {1:N0}." -f $cost, [double]$Global:GameState.Player.Money))
            return
        }
        Add-PlayerMoney (-$cost) "FasilitasRumah" $fname
        $fac += $fname
        $r | Add-Member -MemberType NoteProperty -Name Facilities -Value $fac -Force
        Add-WorkStat 'FacilitySpend' $cost
        Update-MarketUI
        Update-AllUI
        [System.Windows.Forms.MessageBox]::Show(("Fasilitas {0} terpasang (Rp {1:N0}). Sewa naik!" -f $fname, $cost))
        return
    }
}

function Update-MarketUI {
    if ($null -eq $Global:GameState) { return }
    $list = @(Get-HouseMarketME)
    $selId = $null
    if ($lvMarketList.SelectedItems.Count -gt 0) { $selId = $lvMarketList.SelectedItems[0].Tag }
    $selEntry = $null
    $mRows = @()
    $mno = 0
    foreach ($m in $list) {
        $mno++
        $mType = "Rumah"
        $p = $m.PSObject.Properties['Type']
        if ($null -ne $p -and $p.Value) { $mType = [string]$p.Value }
        $price = 0.0
        $p2 = $m.PSObject.Properties['HargaSekarang']
        if ($null -ne $p2) { try { $price = [double]$p2.Value } catch { $price = 0.0 } }
        if ($price -le 0) {
            $p2b = $m.PSObject.Properties['Price']
            if ($null -ne $p2b) { try { $price = [double]$p2b.Value } catch { $price = 0.0 } }
        }
        $seller = "-"
        $p3 = $m.PSObject.Properties['ListedBy']
        if ($null -ne $p3 -and $p3.Value) { $seller = [string]$p3.Value }
        else {
            $p3b = $m.PSObject.Properties['Seller']
            if ($null -ne $p3b -and $p3b.Value) { $seller = [string]$p3b.Value }
        }
        $pembeli = "-"
        $p5 = $m.PSObject.Properties['Pembeli']
        if ($null -ne $p5 -and $null -ne $p5.Value) {
            $p5n = $p5.Value.PSObject.Properties['Nama']
            if ($null -ne $p5n -and $p5n.Value) { $pembeli = [string]$p5n.Value }
        }
        $mStatus = "DIJUAL"
        $p6 = $m.PSObject.Properties['Status']
        if ($null -ne $p6 -and $p6.Value) { $mStatus = [string]$p6.Value }
        $fac = "-"
        $p4 = $m.PSObject.Properties['Facilities']
        if ($null -ne $p4 -and $null -ne $p4.Value -and @($p4.Value).Count -gt 0) { $fac = (@($p4.Value) -join ", ") }
        $idShort = Get-ShortId $m
        $mId = ""
        $idP = $m.PSObject.Properties['Id']
        if ($null -ne $idP) {
            $mId = [string]$idP.Value
            if ($selId -and $idP.Value -eq $selId) { $selEntry = $m }
        }
        $mRows = @($mRows) + @{ No = [string]$mno; Type = $mType; Id = $mId; IdShort = $idShort; Harga = ("Rp {0:N0}" -f $price); Fac = $fac; Seller = $seller; Pembeli = $pembeli; Status = $mStatus }
    }
    # In-place update: rebuild hanya bila himpunan listing berubah; tiap detik cukup update
    # Harga/Pembeli/Status di tempat -> fokus & scroll tidak terganggu
    $mSig = (@($mRows | ForEach-Object { [string]$_.Id }) -join ",")
    if ($mSig -eq $script:MarketSig) {
        foreach ($it in @($lvMarketList.Items)) {
            $row = $mRows | Where-Object { $_.Id -ne "" -and [string]$_.Id -eq [string]$it.Tag } | Select-Object -First 1
            if ($null -eq $row) { continue }
            $it.SubItems[3].Text = $row.Harga
            $it.SubItems[6].Text = $row.Pembeli
            $it.SubItems[7].Text = $row.Status
        }
    } else {
        $lvMarketList.BeginUpdate()
        $lvMarketList.Items.Clear()
        foreach ($row in $mRows) {
            $item = New-Object System.Windows.Forms.ListViewItem($row.No)
            [void]$item.SubItems.Add($row.Type)
            [void]$item.SubItems.Add($row.IdShort)
            [void]$item.SubItems.Add($row.Harga)
            [void]$item.SubItems.Add($row.Fac)
            [void]$item.SubItems.Add($row.Seller)
            [void]$item.SubItems.Add($row.Pembeli)
            [void]$item.SubItems.Add($row.Status)
            if ($row.Id -ne "") { $item.Tag = $row.Id }
            [void]$lvMarketList.Items.Add($item)
        }
        $lvMarketList.EndUpdate()
        $script:MarketSig = $mSig
        if ($selId) { foreach ($it in $lvMarketList.Items) { if ([string]$it.Tag -eq [string]$selId) { $it.Selected = $true; break } } }
    }
    $canBuy = $false
    $canTarik = $false
    if ($null -ne $selEntry) {
        $stP = $selEntry.PSObject.Properties['Status']
        $mStatus = "DIJUAL"
        if ($null -ne $stP -and $stP.Value) { $mStatus = [string]$stP.Value }
        $spP = $selEntry.PSObject.Properties['ListedBy']
        $mSeller = ""
        if ($null -ne $spP -and $null -ne $spP.Value) { $mSeller = [string]$spP.Value }
        if ($mSeller -eq "") {
            $spP2 = $selEntry.PSObject.Properties['Seller']
            if ($null -ne $spP2 -and $null -ne $spP2.Value) { $mSeller = [string]$spP2.Value }
        }
        if ($mStatus -eq "DIJUAL") {
            if ($mSeller -ieq $Global:ActiveProfileName) { $canTarik = $true }
            else { $canBuy = $true }
        }
    }
    $btnMarketBuy.Enabled = $canBuy
    $btnMarketWithdraw.Enabled = $canTarik

    $selRid = $null
    if ($lvRentals.SelectedItems.Count -gt 0) { $selRid = $lvRentals.SelectedItems[0].Tag }
    $totalRent = 0.0
    $totalEarned = 0.0
    $rRows = @()
    $rno = 0
    foreach ($r in (Get-Rentals)) {
        $rno++
        $rType = "Rumah"
        $rp = $r.PSObject.Properties['Type']
        if ($null -ne $rp) { $rType = [string]$rp.Value }
        $fac = "-"
        $fp = $r.PSObject.Properties['Facilities']
        if ($null -ne $fp -and $null -ne $fp.Value -and @($fp.Value).Count -gt 0) { $fac = (@($fp.Value) -join ", ") }
        $rent = Get-RentPerHour $r
        $on = $false
        $op = $r.PSObject.Properties['Renting']
        if ($null -ne $op) { $on = [bool]$op.Value }
        if ($on) { $totalRent += $rent }
        $earned = 0.0
        $ep = $r.PSObject.Properties['Earned']
        if ($null -ne $ep) { try { $earned = [double]$ep.Value } catch { $earned = 0.0 } }
        $totalEarned += $earned
        $rRows = @($rRows) + @{ Id = [string]$r.Id; Type = $rType; IdShort = (Get-ShortId $r); Fac = $fac; Rent = ("Rp {0:N0}" -f $rent); On = $on; Status = $(if ($on) { "Disewa" } else { "Kosong" }); Nilai = ("Rp {0:N0}" -f (Get-HouseBaseValue $r)); Total = ("Rp {0:N0}" -f $earned) }
    }
    # In-place update: rebuild hanya bila himpunan sewa berubah; tiap detik cukup update
    # Status/Total Sewa di tempat -> fokus & scroll tidak terganggu
    $rSig = (@($rRows | ForEach-Object { $_.Id }) -join ",")
    if ($rSig -eq $script:RentSig) {
        foreach ($it in @($lvRentals.Items)) {
            $row = $rRows | Where-Object { $_.Id -eq [string]$it.Tag } | Select-Object -First 1
            if ($null -eq $row) { continue }
            $it.SubItems[5].Text = $row.Status
            $it.SubItems[7].Text = $row.Total
            $it.ForeColor = $(if ($row.On) { [System.Drawing.Color]::Green } else { $lvRentals.ForeColor })
        }
    } else {
        $lvRentals.BeginUpdate()
        $lvRentals.Items.Clear()
        $rno = 1
        foreach ($row in $rRows) {
            $item = New-Object System.Windows.Forms.ListViewItem([string]$rno)
            [void]$item.SubItems.Add($row.Type)
            [void]$item.SubItems.Add($row.IdShort)
            [void]$item.SubItems.Add($row.Fac)
            [void]$item.SubItems.Add($row.Rent)
            [void]$item.SubItems.Add($row.Status)
            [void]$item.SubItems.Add($row.Nilai)
            [void]$item.SubItems.Add($row.Total)
            $item.Tag = $row.Id
            if ($row.On) { $item.ForeColor = [System.Drawing.Color]::Green }
            [void]$lvRentals.Items.Add($item)
            $rno++
        }
        $lvRentals.EndUpdate()
        $script:RentSig = $rSig
        if ($selRid) { foreach ($it in $lvRentals.Items) { if ([string]$it.Tag -eq [string]$selRid) { $it.Selected = $true; break } } }
    }
    $lblRentInfo.Text = "Sewa masuk: Rp {0:N0}/jam | Total sewa: Rp {1:N0}" -f $totalRent, $totalEarned
    $btnRentToggle.Enabled = ($lvRentals.SelectedItems.Count -gt 0)
    $btnFacilityAdd.Enabled = ($lvRentals.SelectedItems.Count -gt 0)
}

function Update-BuildUI {
    if ($null -ne $Global:BuildEndTime) {
        $old = [PSCustomObject]@{ Id = [Guid]::NewGuid().ToString("N"); EndUtc = $Global:BuildEndTime.ToString('o'); Cost = ($Global:Config.BuildMaterialCost + $Global:Config.BuildLaborCost) }
        $Global:GameState.Houses = @(@(Get-Houses) + @($old))
        $Global:BuildEndTime = $null
    }
    $houses = @(Get-Houses)
    $selId = $null
    if ($lvBuilds.SelectedItems.Count -gt 0) { $selId = $lvBuilds.SelectedItems[0].Tag }
    elseif ($lvBuildsDone.SelectedItems.Count -gt 0) { $selId = $lvBuildsDone.SelectedItems[0].Tag }
    $nBuilding = 0; $nDone = 0
    $usedIds = @{}
    $buildRows = @()
    $doneRows = @()
    foreach ($h in $houses) {
        $done = Test-HouseDone $h
        $hType = "Rumah"
        $tProp = $h.PSObject.Properties['Type']
        if ($null -ne $tProp) { $hType = [string]$tProp.Value }
        $price = Get-HouseSellPrice $h
        $net = Get-HouseNet $price
        $profit = $net - [double]$h.Cost
        # ID pendek unik utk identifikasi (rumah dgn tipe & harga sama); diperpanjang bila tabrakan
        $fullId = [string]$h.Id
        if ($fullId -eq "") { $fullId = [Guid]::NewGuid().ToString("N") }
        $idLen = 6
        $idShort = $fullId.Substring(0, $idLen).ToUpper()
        while ($usedIds.ContainsKey($idShort)) {
            $idLen++
            $idShort = $fullId.Substring(0, $idLen).ToUpper()
        }
        $usedIds[$idShort] = $true
        $sisa = "-"
        if (-not $done) {
            $nBuilding++
            $remSec = Get-HouseRemainingSec $h
            if ($remSec -lt 0) { $sisa = "-" }
            elseif ($remSec -lt 3600) { $sisa = "{0}m {1:00}s" -f [int]($remSec / 60), ([int]$remSec % 60) }
            else { $sisa = "{0}j {1:00}m" -f [int]($remSec / 3600), ([int]($remSec % 3600) / 60) }
        } else { $nDone++ }
        $row = @{ Id = $fullId; IdShort = $idShort; Type = $hType; Workers = [string][int]$h.Workers; Sisa = $sisa; Cost = ("Rp {0:N0}" -f $h.Cost); Profit = ("+Rp {0:N0}" -f $profit); Price = ("Rp {0:N0}" -f $price) }
        if ($done) { $doneRows = @($doneRows) + $row } else { $buildRows = @($buildRows) + $row }
    }

    $makeItem = {
        param($row, $no, $done)
        $item = New-Object System.Windows.Forms.ListViewItem([string]$no)
        [void]$item.SubItems.Add($row.Type)
        [void]$item.SubItems.Add($row.IdShort)
        [void]$item.SubItems.Add($(if ($done) { "Selesai" } else { "Membangun" }))
        [void]$item.SubItems.Add($row.Workers)
        [void]$item.SubItems.Add($row.Sisa)
        [void]$item.SubItems.Add($row.Cost)
        [void]$item.SubItems.Add($row.Profit)
        [void]$item.SubItems.Add($row.Price)
        $item.Tag = $row.Id
        if ($done) { $item.ForeColor = [System.Drawing.Color]::Green; $item.SubItems[7].ForeColor = [System.Drawing.Color]::Green }
        return $item
    }

    # Tabel PROSES: rebuild hanya bila himpunan rumah berubah (bangun baru/rumah selesai/load save);
    # tiap detik cukup update subitem Status/Pekerja/Sisa Waktu DI TEMPAT -> fokus & scroll tidak terganggu
    $prosSig = (@($buildRows | ForEach-Object { [string]$_.Id }) -join ",")
    if ($prosSig -eq $script:BuildProsSig) {
        foreach ($it in @($lvBuilds.Items)) {
            $row = $buildRows | Where-Object { [string]$_.Id -eq [string]$it.Tag } | Select-Object -First 1
            if ($null -eq $row) { continue }
            $it.SubItems[3].Text = "Membangun"
            $it.SubItems[4].Text = $row.Workers
            $it.SubItems[5].Text = $row.Sisa
        }
    } else {
        $lvBuilds.BeginUpdate()
        $lvBuilds.Items.Clear()
        $i = 1
        foreach ($row in $buildRows) { [void]$lvBuilds.Items.Add((& $makeItem $row $i $false)); $i++ }
        $lvBuilds.EndUpdate()
        $script:BuildProsSig = $prosSig
        if ($selId) { foreach ($it in $lvBuilds.Items) { if ([string]$it.Tag -eq [string]$selId) { $it.Selected = $true; break } } }
    }

    # Tabel SELESAI: rebuild hanya bila himpunan rumah selesai berubah (isi statis)
    $doneSig = (@($doneRows | ForEach-Object { [string]$_.Id }) -join ",")
    if ($doneSig -ne $script:BuildDoneSig) {
        $lvBuildsDone.BeginUpdate()
        $lvBuildsDone.Items.Clear()
        $i = 1
        foreach ($row in $doneRows) { [void]$lvBuildsDone.Items.Add((& $makeItem $row $i $true)); $i++ }
        $lvBuildsDone.EndUpdate()
        $script:BuildDoneSig = $doneSig
        if ($selId) { foreach ($it in $lvBuildsDone.Items) { if ([string]$it.Tag -eq [string]$selId) { $it.Selected = $true; break } } }
    }

    # Hanya satu tabel boleh punya seleksi aktif
    if ($lvBuilds.SelectedItems.Count -gt 0 -and $lvBuildsDone.SelectedItems.Count -gt 0) {
        if ($script:LastBuildSelTable -eq "done") { foreach ($it in @($lvBuilds.SelectedItems)) { $it.Selected = $false } }
        else { foreach ($it in @($lvBuildsDone.SelectedItems)) { $it.Selected = $false } }
    }
    $selDone = $false
    $selBuilding = $false
    if ($selId) {
        $h = Get-HouseById $selId
        if ($null -ne $h) {
            if (Test-HouseDone $h) { $selDone = $true } else { $selBuilding = $true }
        }
    }
    $btnBuildSell.Enabled = $selDone
    $btnBuildSewa.Enabled = $selDone

    $a = Get-Auction
    if (-not (Test-AuctionAlive $a)) {
        if ($null -ne $a) { $Global:GameState | Add-Member -MemberType NoteProperty -Name Auction -Value $null -Force }
        $a = $null
    }
    if ($null -ne $a) {
        $ah = Get-HouseById $a.HouseId
        $pct = Get-AuctionPct $a
        $aPrice = 0.0
        if ($null -ne $ah) { $aPrice = Get-AuctionSellPrice $a $ah }
        $left = [int]((Parse-UtcSafe $a.EndUtc) - [DateTime]::UtcNow).TotalSeconds
        if ($left -lt 0) { $left = 0 }
        $lblAuction.Text = "Lelang aktif: +{0:N1}% = Rp {1:N0} ({2} dtk)" -f $pct, $aPrice, $left
        $lblAuction.ForeColor = [System.Drawing.Color]::Orange
    } else {
        $lblAuction.Text = "Lelang: tidak aktif"
        $lblAuction.ForeColor = [System.Drawing.Color]::Gray
    }
    $btnBuildAuction.Enabled = ($null -eq $a) -and $selDone

    $free = Get-FreeWorkers
    $busy = Get-BusyWorkers
    $lvl = Get-WorkerLevel
    $lblWorkersInfo.Text = "Pekerja: siap {0} | bekerja {1} | lvl {2} (+{3:N0}%)" -f $free, $busy, $lvl, (((Get-WorkerSpeedFactor) - 1.0) * 100)
    $costHire = Get-WorkerHireCost
    $btnBuildHire.Text = "Rekrut (Rp {0:N0})" -f $costHire
    $btnBuildHire.Enabled = ([double]$Global:GameState.Player.Money -ge $costHire)
    if ($free -gt 0) { $btnBuildAddWorker.Text = "Pekerja -> Rumah (siap {0}, gratis)" -f $free }
    else { $btnBuildAddWorker.Text = "Pekerja -> Rumah (Rp {0:N0})" -f (Get-WorkerHireCost) }
    $btnBuildAddWorker.Enabled = $selBuilding -and (($free -gt 0) -or ([double]$Global:GameState.Player.Money -ge (Get-WorkerHireCost)))

    $m = Get-Materials
    $lblMatHebel.Text = "Hebel: stok {0:N0} (Rp {1:N0}/pcs)" -f ([double]$m.Hebel), (Get-Cfg 'HebelPrice' 300.0)
    $lblMatSemen.Text = "Semen: stok {0:N0} (Rp {1:N0}/sak)" -f ([double]$m.Semen), (Get-Cfg 'SemenPrice' 2000.0)
    $lblMatPasir.Text = "Pasir: stok {0:N0} m3 (Rp {1:N0}/m3)" -f ([double]$m.Pasir), (Get-Cfg 'PasirPrice' 15000.0)

    # Tombol beli bahan: [Beli {qty} = {harga}x{qty} = {total}] - hijau bila uang cukup, merah bila tidak
    $qtyBeli = 100
    if ($rbQty500.Checked) { $qtyBeli = 500 }
    elseif ($rbQty1000.Checked) { $qtyBeli = 1000 }
    $moneyNow = [double]$Global:GameState.Player.Money
    foreach ($matBtn in @(
            @($btnBuyHebel, (Get-Cfg 'HebelPrice' 300.0)),
            @($btnBuySemen, (Get-Cfg 'SemenPrice' 2000.0)),
            @($btnBuyPasir, (Get-Cfg 'PasirPrice' 15000.0)))) {
        $b = $matBtn[0]
        $p = [double]$matBtn[1]
        $total = $qtyBeli * $p
        $b.Text = ("Beli {0} = {1}x{0} = {2}" -f $qtyBeli, (Format-Rupiah $p $true), (Format-Rupiah $total))
        if ($moneyNow -ge $total) { $b.BackColor = $ColorSuccess }
        else { $b.BackColor = $ColorDanger }
    }

    foreach ($pair in @(@($btnBuildT21, 21), @($btnBuildT45, 45), @($btnBuildT90, 90), @($btnBuildT120, 120))) {
        $t = Get-TypeNeeds ("Type {0}" -f $pair[1])
        # Perkiraan jumlah yg bisa dibangun dari stok bahan, mis. "Bangun Type 21 = 2"
        $maxBuild = Get-MaxBuildable $t
        $pair[0].Text = ("Bangun Type {0} = {1}" -f $pair[1], $maxBuild)
        $pair[0].Enabled = $true
    }

    if ($houses.Count -eq 0) { $lblBuildStatus.Text = "Status: Belum ada bangunan." }
    else { $lblBuildStatus.Text = "Status: $nBuilding membangun, $nDone selesai" }
    if ($free -eq 0 -and $nBuilding -eq 0) { $lblBuildStatus.Text = $lblBuildStatus.Text + " | Rekrut pekerja dulu untuk bisa bangun." }
}

# Rumah yg dipilih di salah satu tabel bangunan (proses/selesai); utamakan tabel terakhir diklik
function Get-SelBuildHouse {
    $order = @($lvBuilds, $lvBuildsDone)
    if ($script:LastBuildSelTable -eq "done") { $order = @($lvBuildsDone, $lvBuilds) }
    foreach ($lv in $order) {
        if ($lv.SelectedItems.Count -gt 0) {
            $h = Get-HouseById $lv.SelectedItems[0].Tag
            if ($null -ne $h) { return $h }
        }
    }
    return $null
}

# Perkiraan jumlah rumah yg bisa dibangun dari stok bahan yg dimiliki (bahan pembatas yang menentukan)
function Get-MaxBuildable($t) {
    $m = Get-Materials
    $min = [int]::MaxValue
    if ($t.Hebel -gt 0) { $min = [Math]::Min($min, [int][Math]::Floor(([double]$m.Hebel) / [double]$t.Hebel)) }
    if ($t.Semen -gt 0) { $min = [Math]::Min($min, [int][Math]::Floor(([double]$m.Semen) / [double]$t.Semen)) }
    if ($t.Pasir -gt 0) { $min = [Math]::Min($min, [int][Math]::Floor(([double]$m.Pasir) / [double]$t.Pasir)) }
    if ($min -eq [int]::MaxValue) { return 0 }
    if ($min -lt 0) { return 0 }
    return $min
}

# Popup pilih pekerja utk rumah yg dipilih di tabel bangunan (tombol hijau "Pekerja -> Rumah")
function Show-WorkerPicker($h) {
    if ($null -eq $h) { return }
    $hid = Get-ShortId $h
    $typeName = "Rumah"
    $tProp = $h.PSObject.Properties['Type']
    if ($null -ne $tProp) { $typeName = [string]$tProp.Value }

    $form = New-Object System.Windows.Forms.Form
    $form.Text = ("Pilih Pekerja - Rumah {0} ({1})" -f $hid, $typeName)
    $form.Size = New-Object System.Drawing.Size(640, 440)
    $form.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $form.MaximizeBox = $false

    $lblHead = New-Object System.Windows.Forms.Label
    $lblHead.Location = New-Object System.Drawing.Point(15, 12)
    $lblHead.Size = New-Object System.Drawing.Size(555, 22)
    $form.Controls.Add($lblHead)

    $lv = New-Object System.Windows.Forms.ListView
    $lv.View = [System.Windows.Forms.View]::Details
    $lv.FullRowSelect = $true
    $lv.GridLines = $true
    $lv.MultiSelect = $false
    $lv.HideSelection = $false
    $lv.Location = New-Object System.Drawing.Point(15, 40)
    $lv.Size = New-Object System.Drawing.Size(595, 290)
    $lv.Anchor = ([System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Left -bor [System.Windows.Forms.AnchorStyles]::Right -bor [System.Windows.Forms.AnchorStyles]::Bottom)
    [void]$lv.Columns.Add("No", 40)
    [void]$lv.Columns.Add("ID", 70)
    [void]$lv.Columns.Add("Nama", 140)
    [void]$lv.Columns.Add("Level", 55)
    [void]$lv.Columns.Add("Total Jam Kerja", 100)
    [void]$lv.Columns.Add("Status", 175)
    $form.Controls.Add($lv)

    $btnAssign = Create-ActionButton "Tugaskan" 15 340 140 36 $ColorSuccess
    $form.Controls.Add($btnAssign)
    $btnPickHire = Create-ActionButton "Rekrut Pekerja" 165 340 170 36 $ColorAccent
    $form.Controls.Add($btnPickHire)
    $btnPickBatal = New-Object System.Windows.Forms.Button
    $btnPickBatal.Text = "Batal"
    $btnPickBatal.Size = New-Object System.Drawing.Size(90, 36)
    $btnPickBatal.Location = New-Object System.Drawing.Point(345, 340)
    $form.Controls.Add($btnPickBatal)

    $fillPicker = {
        $roster = @(Get-WorkerRoster)
        $busy = Get-BusyWorkerMap
        $free = @($roster | Where-Object { -not $busy.ContainsKey([string]$_.Id) }).Count
        $lblHead.Text = ("Rumah {0} ({1}) | slot pekerja: {2} | bebas: {3} - pilih pekerja berstatus Bebas" -f $hid, $typeName, [int]$h.Workers, $free)
        $lv.BeginUpdate()
        $lv.Items.Clear()
        $pno = 0
        foreach ($wk in $roster) {
            $pno++
            $item = New-Object System.Windows.Forms.ListViewItem([string]$pno)
            [void]$item.SubItems.Add([string]$wk.Id)
            [void]$item.SubItems.Add([string]$wk.Name)
            [void]$item.SubItems.Add([string][int]$wk.Level)
            [void]$item.SubItems.Add(("{0:N1} jam" -f [double]$wk.Hours))
            if ($busy.ContainsKey([string]$wk.Id)) {
                [void]$item.SubItems.Add(("Sedang mengerjakan rumah ID={0}" -f $busy[[string]$wk.Id]))
                $item.ForeColor = [System.Drawing.Color]::Gray
            } else {
                [void]$item.SubItems.Add("Bebas")
            }
            [void]$lv.Items.Add($item)
        }
        $lv.EndUpdate()
    }
    & $fillPicker

    $btnAssign.Add_Click({
        if ($lv.SelectedItems.Count -eq 0) {
            [System.Windows.Forms.MessageBox]::Show("Pilih dulu satu pekerja dari tabel.", "Pilih Pekerja")
            return
        }
        $wid = [string]$lv.SelectedItems[0].SubItems[1].Text   # kolom ID (indeks 0 = No)
        $busy = Get-BusyWorkerMap
        if ($busy.ContainsKey($wid)) {
            [System.Windows.Forms.MessageBox]::Show(("Pekerja itu sedang mengerjakan rumah ID={0}. Pilih pekerja berstatus Bebas." -f $busy[$wid]), "Pilih Pekerja")
            return
        }
        $h | Add-Member -MemberType NoteProperty -Name Workers -Value (([int]$h.Workers) + 1) -Force
        $wids = @(Get-HouseWorkerIds $h)
        $h | Add-Member -MemberType NoteProperty -Name WorkerIds -Value (@($wids) + $wid) -Force
        $script:WorkersTableDirty = $true
        Update-BuildUI
        Update-WorkStatsUI
        Update-AllUI
        $form.DialogResult = [System.Windows.Forms.DialogResult]::OK
        $form.Close()
    })

    $btnPickHire.Add_Click({
        $cost = Get-WorkerHireCost
        if ([double]$Global:GameState.Player.Money -lt $cost) {
            [System.Windows.Forms.MessageBox]::Show(("Uang tidak cukup! Pengadaan 1 pekerja butuh Rp {0:N0}" -f $cost), "Rekrut Pekerja")
            return
        }
        Add-PlayerMoney (-$cost) "PengadaanPekerjaRumah" ("rumah " + $h.Id)
        $w = Get-Workers
        $roster = @(Get-WorkerRoster)
        $w | Add-Member -MemberType NoteProperty -Name Count -Value (([int]$w.Count) + 1) -Force
        $roster = @($roster) + (New-WorkerEntry $false)   # pekerja baru: nama acak
        $w | Add-Member -MemberType NoteProperty -Name Roster -Value $roster -Force
        $h | Add-Member -MemberType NoteProperty -Name Cost -Value (([double]$h.Cost) + $cost) -Force
        Add-WorkStat 'HouseSpend' $cost
        $script:WorkersTableDirty = $true
        Update-WorkerUI
        Update-AllUI
        & $fillPicker
    })

    $btnPickBatal.Add_Click({ $form.DialogResult = [System.Windows.Forms.DialogResult]::Cancel; $form.Close() })

    $previousDialogOpen = [bool]$Global:UIDialogOpen
    $Global:UIDialogOpen = $true
    try { [void]$form.ShowDialog() } finally { $Global:UIDialogOpen = $previousDialogOpen }
}

$btnBuildT21.Add_Click({ Build-House "Type 21" })
$btnBuildT45.Add_Click({ Build-House "Type 45" })
$btnBuildT90.Add_Click({ Build-House "Type 90" })
$btnBuildT120.Add_Click({ Build-House "Type 120" })
$btnBuildHire.Add_Click({ Hire-Worker })
$btnBuildAddWorker.Add_Click({
    $h = Get-SelBuildHouse
    if ($null -eq $h -or (Test-HouseDone $h)) { return }
    # Popup: pilih pekerja (tabel) untuk mengerjakan rumah yang dipilih
    Show-WorkerPicker $h
})

$btnBuyHebel.Add_Click({
    $qty = 100
    if ($rbQty500.Checked) { $qty = 500 }
    elseif ($rbQty1000.Checked) { $qty = 1000 }
    $cost = $qty * (Get-Cfg 'HebelPrice' 300.0)
    if ([double]$Global:GameState.Player.Money -lt $cost) {
        [System.Windows.Forms.MessageBox]::Show(("Uang tidak cukup! Butuh Rp {0:N0}" -f $cost))
        return
    }
    Add-PlayerMoney (-$cost) "BeliBahan" ("Hebel x$qty")
    $m = Get-Materials
    $m | Add-Member -MemberType NoteProperty -Name Hebel -Value (([double]$m.Hebel) + $qty) -Force
    Update-BuildUI
    Update-AllUI
})

$btnBuySemen.Add_Click({
    $qty = 100
    if ($rbQty500.Checked) { $qty = 500 }
    elseif ($rbQty1000.Checked) { $qty = 1000 }
    $cost = $qty * (Get-Cfg 'SemenPrice' 2000.0)
    if ([double]$Global:GameState.Player.Money -lt $cost) {
        [System.Windows.Forms.MessageBox]::Show(("Uang tidak cukup! Butuh Rp {0:N0}" -f $cost))
        return
    }
    Add-PlayerMoney (-$cost) "BeliBahan" ("Semen x$qty")
    $m = Get-Materials
    $m | Add-Member -MemberType NoteProperty -Name Semen -Value (([double]$m.Semen) + $qty) -Force
    Update-BuildUI
    Update-AllUI
})

$btnBuyPasir.Add_Click({
    $qty = 100
    if ($rbQty500.Checked) { $qty = 500 }
    elseif ($rbQty1000.Checked) { $qty = 1000 }
    $cost = $qty * (Get-Cfg 'PasirPrice' 15000.0)
    if ([double]$Global:GameState.Player.Money -lt $cost) {
        [System.Windows.Forms.MessageBox]::Show(("Uang tidak cukup! Butuh Rp {0:N0}" -f $cost))
        return
    }
    Add-PlayerMoney (-$cost) "BeliBahan" ("Pasir x$qty")
    $m = Get-Materials
    $m | Add-Member -MemberType NoteProperty -Name Pasir -Value (([double]$m.Pasir) + $qty) -Force
    Update-BuildUI
    Update-AllUI
})

# Ganti jumlah beli (radio 100/500/1000) -> perbarui teks & warna tombol beli seketika
foreach ($rb in @($rbQty100, $rbQty500, $rbQty1000)) {
    $rb.Add_CheckedChanged({ try { Update-BuildUI } catch { } })
}

$btnBuildSell.Add_Click({
    $h = Get-SelBuildHouse
    if ($null -eq $h) { return }
    $id = $h.Id
    if ($null -eq $h -or -not (Test-HouseDone $h)) {
        [System.Windows.Forms.MessageBox]::Show("Rumah itu belum selesai dibangun.")
        return
    }
    foreach ($m in @(Get-HouseMarketME)) {
        $mIdP = $m.PSObject.Properties['Id']
        if ($null -ne $mIdP -and [string]$mIdP.Value -eq [string]$id) {
            [System.Windows.Forms.MessageBox]::Show("Rumah itu sudah dipasang di Pasar Rumah - menunggu pembeli.")
            return
        }
    }
    $ask = Get-HouseSellPrice $h
    $a = Get-Auction
    if ((Test-AuctionAlive $a) -and [string]$a.HouseId -eq [string]$id) {
        $ask = Get-AuctionSellPrice $a $h
        $Global:GameState | Add-Member -MemberType NoteProperty -Name Auction -Value $null -Force
    }
    $fac = @()
    $fP = $h.PSObject.Properties['Facilities']
    if ($null -ne $fP -and $null -ne $fP.Value) { $fac = @($fP.Value) }
    if (Send-HouseRequest (@{ Action = "Jual"; HouseId = [string]$id; Profile = $Global:ActiveProfileName; HargaMinta = $ask; Type = [string]$h.Type; Cost = $h.Cost; Facilities = $fac })) {
        Update-AllUI
        [System.Windows.Forms.MessageBox]::Show(("Rumah dipasang di Pasar Rumah - harga minta Rp {0:N0}. Uang masuk (setelah pajak) saat payout diproses, rumah keluar dari daftar bangunan saat itu." -f $ask))
    } else {
        [System.Windows.Forms.MessageBox]::Show("Gagal menulis antrian permintaan (house_requests.json). Coba lagi.")
    }
})

$btnBuildAuction.Add_Click({
    $h = Get-SelBuildHouse
    if ($null -eq $h) { return }
    $id = $h.Id
    if ($null -eq $h -or -not (Test-HouseDone $h)) {
        [System.Windows.Forms.MessageBox]::Show("Rumah itu belum selesai dibangun.")
        return
    }
    if (Test-AuctionAlive (Get-Auction)) {
        [System.Windows.Forms.MessageBox]::Show("Sudah ada lelang berjalan. Tunggu selesai atau jual dulu.")
        return
    }
    $markup = (Get-Cfg 'BuildSellMarkupPct' 50.0)
    $maxPct = (Get-Cfg 'AuctionMaxMarkupPct' 120.0)
    if ($maxPct -le $markup) { $maxPct = $markup + 20.0 }
    $endPct = $markup + (Get-Random -Minimum 0 -Maximum ([int](($maxPct - $markup) * 10) + 1)) / 10.0
    $auction = [PSCustomObject]@{ HouseId = [string]$id; EndUtc = [DateTime]::UtcNow.AddSeconds((Get-Cfg 'AuctionDurationSec' 30.0)).ToString('o'); StartPct = $markup; EndPct = $endPct }
    $Global:GameState | Add-Member -MemberType NoteProperty -Name Auction -Value $auction -Force
    Update-BuildUI
})

$lvBuilds.Add_Click({ $script:LastBuildSelTable = "proses" })
$lvBuildsDone.Add_Click({ $script:LastBuildSelTable = "done" })

function Update-BuildSelButtons {
    $h = Get-SelBuildHouse
    $okSel = ($null -ne $h -and (Test-HouseDone $h))
    $btnBuildSell.Enabled = $okSel
    $btnBuildSewa.Enabled = $okSel
}
$lvBuilds.Add_SelectedIndexChanged({ Update-BuildSelButtons })
$lvBuildsDone.Add_SelectedIndexChanged({ Update-BuildSelButtons })

$btnBuildSewa.Add_Click({
    $h = Get-SelBuildHouse
    if ($null -eq $h) { return }
    $id = $h.Id
    if ($null -eq $h -or -not (Test-HouseDone $h)) {
        [System.Windows.Forms.MessageBox]::Show("Rumah itu belum selesai dibangun.")
        return
    }
    $a = Get-Auction
    if ((Test-AuctionAlive $a) -and [string]$a.HouseId -eq [string]$id) {
        [System.Windows.Forms.MessageBox]::Show("Rumah sedang dilelang. Tunggu lelang selesai dulu.")
        return
    }
    $rental = [PSCustomObject]@{ Id = [Guid]::NewGuid().ToString("N"); Type = [string]$h.Type; Cost = [double]$h.Cost; Facilities = @(); Renting = $true }
    $Global:GameState.Rentals = @(Get-Rentals) + @($rental)
    $Global:GameState.Houses = @(@(Get-Houses) | Where-Object { $_.Id -ne $id })
    Update-BuildUI
    Update-MarketUI
    Update-AllUI
    [System.Windows.Forms.MessageBox]::Show(("Rumah {0} dipindah ke 'Rumah Milik (Sewa)' di tab Pasar Rumah! Sewa Rp {1:N0}/jam berjalan (bisa Berhenti Sewa / tambah fasilitas)." -f $h.Type, (Get-RentPerHour $rental)))
})

$lvBuilds.Add_DoubleClick({
    $h = Get-SelBuildHouse
    if ($null -eq $h) { return }
    $type = "Rumah"
    $tProp = $h.PSObject.Properties['Type']
    if ($null -ne $tProp) { $type = [string]$tProp.Value }
    $done = Test-HouseDone $h
    $sisaTxt = "0 (selesai)"
    if (-not $done) {
        $remSec = Get-HouseRemainingSec $h
        if ($remSec -lt 0) { $sisaTxt = "-" }
        elseif ($remSec -lt 3600) { $sisaTxt = "{0}m {1:00}s" -f [int]($remSec / 60), ([int]$remSec % 60) }
        else { $sisaTxt = "{0}j {1:00}m" -f [int]($remSec / 3600), ([int]($remSec % 3600) / 60) }
    }
    $t = Get-TypeNeeds $type
    $hebelPrice = Get-Cfg 'HebelPrice' 300.0
    $semenPrice = Get-Cfg 'SemenPrice' 2000.0
    $pasirPrice = Get-Cfg 'PasirPrice' 15000.0
    $cHebel = $t.Hebel * $hebelPrice
    $cSemen = $t.Semen * $semenPrice
    $cPasir = $t.Pasir * $pasirPrice
    $matCost = $cHebel + $cSemen + $cPasir
    $cost = [double]$h.Cost
    $hireCost = $cost - $matCost
    if ($hireCost -lt 0) { $hireCost = 0.0 }
    $nilai = Get-HouseBaseValue $h
    $markup = Get-Cfg 'BuildSellMarkupPct' 50.0
    $pajakPct = Get-Cfg 'SellTaxPct' 10.0
    $jual = $nilai * (1 + ($markup / 100))
    $pajak = $jual * ($pajakPct / 100)
    $net = $jual - $pajak
    $profit = $net - $cost
    $lines = @()
    $lines += "RINCIAN RUMAH"
    $lines += ("Tipe        : {0}" -f $type)
    $lines += ("Status      : {0}" -f $(if ($done) { "Selesai" } else { "Membangun" }))
    $lines += ("Sisa Waktu  : {0}" -f $sisaTxt)
    $lines += ("Pekerja     : {0} (kecepatan +{1:N0}%)" -f [int]$h.Workers, (((Get-WorkerSpeedFactor) - 1.0) * 100))
    $lines += ""
    $lines += ("--- BIAYA (Total Rp {0:N0}) ---" -f $cost)
    $lines += "Bahan sesuai tipe:"
    $lines += ("  Hebel : {0:N0} x Rp {1:N0} = Rp {2:N0}" -f $t.Hebel, $hebelPrice, $cHebel)
    $lines += ("  Semen : {0:N0} x Rp {1:N0} = Rp {2:N0}" -f $t.Semen, $semenPrice, $cSemen)
    $lines += ("  Pasir : {0:N0} x Rp {1:N0} = Rp {2:N0}" -f $t.Pasir, $pasirPrice, $cPasir)
    $lines += ("  Subtotal bahan      = Rp {0:N0}" -f $matCost)
    $lines += ("  Pengadaan pekerja   = Rp {0:N0}" -f $hireCost)
    $lines += ""
    $lines += "--- RUMUS HARGA JUAL ---"
    $lines += ("Nilai dasar (biaya aktual)   : Rp {0:N0}" -f $nilai)
    $lines += ("+ Markup jual {0:N0}%          : Rp {1:N0}" -f $markup, $jual)
    $lines += ("- Pajak jual {0:N0}%           : Rp {1:N0}" -f $pajakPct, $pajak)
    $lines += ("= Diterima (net)            : Rp {0:N0}" -f $net)
    $lines += ("Keuntungan = net - biaya    : Rp {0:N0}" -f $profit)
    $a = Get-Auction
    if ((Test-AuctionAlive $a) -and [string]$a.HouseId -eq [string]$h.Id) {
        $lines += ""
        $lines += ("Lelang aktif: +{0:N1}% = Rp {1:N0}" -f (Get-AuctionPct $a), (Get-AuctionSellPrice $a $h))
    }
    [System.Windows.Forms.MessageBox]::Show(($lines -join "`r`n"), "Detail Rumah")
})
# --- FUNGSI UPDATE UI UTAMA ---
# ==== PERF PROBE (diagnostik sementara - catat tahap tick yang lambat) ====
$Global:PerfLogPath = Join-Path $Global:RootPath "Data\perf_gui.log"
$Global:PerfBeat = 0
function Log-Perf([string]$stage, [double]$ms) {
    try {
        if ((Test-Path $Global:PerfLogPath) -and ((Get-Item $Global:PerfLogPath -ErrorAction Stop).Length -gt 1048576)) {
            [IO.File]::WriteAllText($Global:PerfLogPath, "", [Text.Encoding]::UTF8)
        }
        $line = "[{0:HH:mm:ss}] {1} {2:N0} ms" -f [DateTime]::Now, $stage, $ms
        [IO.File]::AppendAllText($Global:PerfLogPath, $line + [Environment]::NewLine, [Text.Encoding]::UTF8)
    } catch { }
}

function Write-ChartError([string]$Key, $Err) {
    try {
        if ($null -eq $script:ChartErrorKeys) { $script:ChartErrorKeys = @{} }
        if ($script:ChartErrorKeys.ContainsKey($Key)) { return }
        $script:ChartErrorKeys[$Key] = $true
        $message = [string]$Err
        if ($null -ne $Err -and $null -ne $Err.Exception) { $message = $Err.Exception.Message }
        $logPath = Join-Path (Join-Path $Global:RootPath 'Data') 'chart_gui.log'
        $line = "[{0:o}] {1}: {2}" -f [DateTime]::Now, $Key, $message
        [IO.File]::AppendAllText($logPath, $line + [Environment]::NewLine, [Text.Encoding]::UTF8)
    } catch { }
}

function Update-AllUI {
    $swAll = [System.Diagnostics.Stopwatch]::StartNew()
    $swSub = [System.Diagnostics.Stopwatch]::StartNew()
    Sync-StockRows
    if ($swSub.Elapsed.TotalMilliseconds -gt 200) { Log-Perf "Update-AllUI/Sync-StockRows" $swSub.Elapsed.TotalMilliseconds }
    if ($null -ne $Global:GameState) {
        $lblCashDash.Text = "Cash: Rp " + ("{0:N2}" -f [double]$Global:GameState.Player.Money)
        $lblMenuCash.Text = "Cash: Rp " + ("{0:N0}" -f [double]$Global:GameState.Player.Money)
        $lvl = [int]$Global:GameState.Sectors.Clicker.Level
        $lblClickLvl.Text = "Clicker Level: $lvl"
        $lblClickVal.Text = "Click Value: Rp " + ("{0:N2}" -f [Math]::Max(1.0, [double]$lvl))
        Update-ClickerUI
        
        $baseRate = [double]$Global:GameState.Sectors.Clicker.AutoRate
        $miStats.Text = ("Cash: Rp {0:N0}  |  Lv {1}  |  Auto: Rp {2:N2}/s  |  Stock: -  |  Click: -" -f `
            [double]$Global:GameState.Player.Money, $lvl, $baseRate)
        $buffMult = 1.0
        $buffActive = $false
        $timeStr = ""
        $stockSecLeft = 0
        
        if ($null -ne $Global:GameState.Flags.PSObject.Properties['StockBuffUntil']) {
            try {
                $until = [DateTime]::Parse($Global:GameState.Flags.StockBuffUntil, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
                if ([DateTime]::UtcNow -lt $until) {
                    $buffActive = $true
                    $buffMult = [double]$Global:GameState.Flags.StockBuffMult
                    $stockSecLeft = [int](($until - [DateTime]::UtcNow).TotalSeconds)
                    if ($stockSecLeft -lt 60) { $timeStr = "${stockSecLeft}s" } else { $ts = [TimeSpan]::FromSeconds($stockSecLeft); $timeStr = ("{0}m {1:00}s" -f [int]$ts.TotalMinutes, $ts.Seconds) }
                }
            } catch {}
        }
        
        $clickBuffMult = 1.0
        $clickSecLeft = 0
        if ($null -ne $Global:GameState.Flags.PSObject.Properties['ClickBuffUntil']) {
            try {
                $untilC = [DateTime]::Parse($Global:GameState.Flags.ClickBuffUntil, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
                if ([DateTime]::UtcNow -lt $untilC) {
                    $clickBuffMult = [double]$Global:GameState.Flags.ClickBuffMult
                    $clickSecLeft = [int](($untilC - [DateTime]::UtcNow).TotalSeconds)
                }
            } catch {}
        }
        
        if ($buffActive) {
            $totalRate = $baseRate * $buffMult
            $lblAutoRate.Text = "Auto Income: Rp {0:N2}/s (Buff {1}x => Rp {2:N2}/s)" -f $baseRate, $buffMult, $totalRate
            $lblAutoRate.ForeColor = [System.Drawing.Color]::Orange
            $lblBuffInfo.Text = "Stock Buff: " + $buffMult + "x (" + $timeStr + ")"
            $lblBuffStock.Text = "Buff: " + $buffMult + "x (" + $timeStr + ")"
        } else {
            $lblAutoRate.Text = "Auto Income: Rp {0:N2}/s" -f $baseRate
            $lblAutoRate.ForeColor = $ColorText
            $lblBuffInfo.Text = "Stock Buff: Tidak Ada"
            $lblBuffStock.Text = "Stock Buff: -"
        }
        $effClickMult = $clickBuffMult * $buffMult
        $effClickLeft = [Math]::Max($clickSecLeft, $stockSecLeft)
        if ($effClickMult -gt 1.0 -and $effClickLeft -gt 0) {
            if ($effClickLeft -lt 60) { $effTime = "${effClickLeft}s" } else { $tsE = [TimeSpan]::FromSeconds($effClickLeft); $effTime = ("{0}m {1:00}s" -f [int]$tsE.TotalMinutes, $tsE.Seconds) }
            $lblClickBuffInfo.Text = "Click Buff: " + $effClickMult + "x (" + $effTime + ")"
            $lblClickBuffInfo.ForeColor = [System.Drawing.Color]::Orange
        } else {
            $lblClickBuffInfo.Text = "Click Buff: Tidak Ada"
            $lblClickBuffInfo.ForeColor = [System.Drawing.Color]::Gray
        }
        # Bar status menubar paling kiri: cash | level | auto income | stock buff | click buff
        try {
            $mbStock = "-"
            if ($buffActive) { if ($timeStr -ne "") { $mbStock = "" + $buffMult + "x (" + $timeStr + ")" } else { $mbStock = "" + $buffMult + "x" } }
            $mbClick = "-"
            if ($effClickMult -gt 1.0 -and $effClickLeft -gt 0) {
                if ($effClickLeft -lt 60) { $mbClick = "" + $effClickMult + "x (" + $effClickLeft + "s)" }
                else { $tsM = [TimeSpan]::FromSeconds($effClickLeft); $mbClick = "" + $effClickMult + "x (" + [int]$tsM.TotalMinutes + "m " + $tsM.Seconds + "s)" }
            }
            $avail = Get-SmartTradingAvailability
            $smartText = ""
            if ($avail.OnCooldown) {
                $remain = [int]$avail.RemainingSec
                if ($remain -lt 0) { $remain = 0 }
                $smartText = ("Smart: {0:00}:{1:00}" -f [int]($remain/60), $remain%60)
            } else {
                $smartText = ("Smart: {0}" -f $avail.Uses)
            }
            $miStats.Text = ("Cash: Rp {0:N0}  |  Lv {1}  |  Auto: Rp {2:N2}/s  |  Stock: {3}  |  Click: {4}  |  {5}" -f `
                [double]$Global:GameState.Player.Money, $lvl, $baseRate, $mbStock, $mbClick, $smartText)
        } catch { }
    }
    
    $stocks = Load-StocksData
    Update-PremiumStocks $stocks
    Update-SmartTrading $stocks
    if ($null -ne $panelGoodsMine -and $panelGoodsMine.Visible -and $null -ne $Global:MiningCurrentKey) {
        $mineEntry = Get-MiningBusinessByKey $Global:MiningCurrentKey
        if ($null -ne $mineEntry) { Update-MiningUi $mineEntry }
    }
    if ($null -ne $panelGoodsFactory -and $panelGoodsFactory.Visible -and $null -ne $Global:FactoryCurrentKey) {
        $factoryEntry = Get-MiningBusinessByKey $Global:FactoryCurrentKey
        if ($null -ne $factoryEntry) { Update-HebelFactoryUi $factoryEntry }
    }
    $totalVal = 0.0; $totalCost = 0.0
    
    foreach ($row in $dgvStocks.Rows) {
        $ticker = $row.Tag
        if (-not $ticker) { continue }
        
        $s = $stocks | Where-Object { $_.Ticker -eq $ticker } | Select-Object -First 1
        if (-not $s) { continue }
        
        $wpPending = ((Get-PremFlag ("PremPB_" + [string]$ticker)) -or (Get-PremFlag ("PremWP_" + [string]$ticker)))
        $slArmed = Get-PremFlag ("PremSL_" + [string]$ticker)
        $owned = 0; $avg = 0.0; $plVal = 0.0
        if (($null -ne $Global:GameState.PSObject.Properties['Portfolio']) -and ($null -ne $Global:GameState.Portfolio.PSObject.Properties[$ticker])) {
            $p = $Global:GameState.Portfolio.$ticker
            $owned = [int]$p.Shares; $avg = [double]$p.AvgPrice
            # PENDING (menunggu profit) tidak dihitung ke total nilai/P-L portofolio
            if ($owned -gt 0 -and -not $wpPending) { 
                $totalVal += ($s.Price * $owned)
                $totalCost += ($avg * $owned)
                $plVal = ($s.Price - $avg) * $owned
            }
        }
        
        $trendPct = 0.0
        $histTrend = @(Get-HistoryFor $s)
        if ($histTrend.Count -gt 1) {
            $baseP = 0.0
            try { $baseP = [double](Get-HistPricePt $histTrend[0]) } catch { $baseP = 0.0 }
            if ($baseP -gt 0) { $trendPct = (($s.Price - $baseP) / $baseP) * 100 }
        }
        $trendStr = "{0:F2}%" -f $trendPct
        if ($trendPct -gt 0) { $trendStr = "+$trendStr" }
        
        $sinyal = "[TUNGGU]"
        if ($trendPct -gt 1.5) { $sinyal = "[BELI]" } elseif ($trendPct -lt -1.5) { $sinyal = "[JUAL]" }
        if ($wpPending) {
            $pctNow = 0.0
            try { if ($avg -gt 0) { $pctNow = (([double]$s.Price - $avg) / $avg) * 100.0 } } catch { }
            $sinyal = ("[PENDING BUY {0:F2}% / target {1:F1}%]" -f $pctNow, [double](Get-Cfg 'Premium_WaitProfitPct' 1.0))
        } elseif ($slArmed) {
            $sinyal = "[STOP LOSS AKTIF]"
        }
        $stStatus = Get-FlagValue ("PremST_" + [string]$ticker) $null
        if ($null -ne $stStatus) {
            if ($stStatus -eq "Pending") { $sinyal = "[SMART PENDING]" }
            elseif ($stStatus -eq "Running") { $sinyal = "[SMART RUNNING]" }
        }
        
        $avgStr = if ($owned -gt 0) { "Rp " + ("{0:N2}" -f $avg) } else { "-" }
        $plStr = if ($owned -gt 0) { "Rp " + ("{0:N2}" -f $plVal) } else { "-" }

        $row.Cells["HargaSkrg"].Value = "Rp " + ("{0:N2}" -f $s.Price)
        $row.Cells["HargaBeli"].Value = $avgStr
        $row.Cells["Dimiliki"].Value = $owned
        
        $nilaiSaham = $s.Price * $owned
        $nilaiStr = if ($owned -gt 0) { "Rp " + ("{0:N2}" -f $nilaiSaham) } else { "-" }
        $row.Cells["NilaiSaham"].Value = $nilaiStr
        $row.Cells["PL"].Value = $plStr
        
        if ($owned -gt 0) {
            if ($plVal -gt 0) { $row.Cells["PL"].Style.ForeColor = $ColorSuccess }
            elseif ($plVal -lt 0) { $row.Cells["PL"].Style.ForeColor = $ColorDanger }
            else { $row.Cells["PL"].Style.ForeColor = $ColorText }
        } else { $row.Cells["PL"].Style.ForeColor = $ColorText }

        $row.Cells["Tren"].Value = $trendStr
        $row.Cells["Sinyal"].Value = $sinyal
    }

    $swSub.Restart()
    Update-StockCards $stocks
    if ($swSub.Elapsed.TotalMilliseconds -gt 200) { Log-Perf "Update-AllUI/Update-StockCards" $swSub.Elapsed.TotalMilliseconds }
    $lblCashInfo.Text = "Cash: Rp " + ("{0:N2}" -f [double]$Global:GameState.Player.Money)
    $lblStockVal.Text = "Nilai Saham: Rp " + ("{0:N2}" -f $totalVal)
    $pl = $totalVal - $totalCost
    $lblPL.Text = "Total P/L: Rp " + ("{0:N2}" -f $pl)
    if ($pl -gt 0) { $lblPL.ForeColor = $ColorSuccess } elseif ($pl -lt 0) { $lblPL.ForeColor = $ColorDanger } else { $lblPL.ForeColor = $ColorText }
    
    $swSub.Restart()
    $houseVal = 0.0
    foreach ($h in @(Get-Houses)) { $houseVal += Get-HouseBaseValue $h }
    foreach ($r in @(Get-Rentals)) { $houseVal += Get-HouseBaseValue $r }
    $netWorth = [double]$Global:GameState.Player.Money + $totalVal + $houseVal
    $lblAssets.Text = "Assets: Rp " + ("{0:N2}" -f ($totalVal + $houseVal))
    $lblNetWorth.Text = "Net Worth: Rp " + ("{0:N2}" -f $netWorth)
    if ($swSub.Elapsed.TotalMilliseconds -gt 200) { Log-Perf "Update-AllUI/Assets" $swSub.Elapsed.TotalMilliseconds }
    if ($swAll.Elapsed.TotalMilliseconds -gt 400) { Log-Perf "Update-AllUI (total)" $swAll.Elapsed.TotalMilliseconds }
}

function Initialize-Table {
    $stocks = Load-StocksData
    $owned = Get-OwnedTickerSet
    $dgvStocks.Rows.Clear()
    $sno = 0
    foreach ($s in $stocks) {
        if (-not $owned.ContainsKey([string]$s.Ticker)) { continue }
        $sno++
        $rowIndex = $dgvStocks.Rows.Add([string]$sno, $s.Ticker, "", "", "", "", "", "", "")
        $dgvStocks.Rows[$rowIndex].Tag = $s.Ticker
    }
    if ($dgvStocks.Rows.Count -gt 0) { $dgvStocks.Rows[0].Selected = $true }
    Sync-StockCards $stocks
}

function Sync-StockRows {
    try {
        $stocks = Load-StocksData
        Sync-StockCards $stocks
        if ($null -eq $stocks -or @($stocks).Count -eq 0) { return }
        $owned = Get-OwnedTickerSet
        # tabel hanya memuat saham yang DIMILIKI (saham belum dibeli tampil sebagai kartu)
        $liveTickers = @{}
        foreach ($s in @($stocks)) {
            $tk = [string]$s.Ticker
            if ($owned.ContainsKey($tk)) { $liveTickers[$tk] = $true }
        }
        $rowTickers = @{}
        foreach ($row in $dgvStocks.Rows) { if ($row.Tag) { $rowTickers[[string]$row.Tag] = $true } }
        foreach ($tk in $liveTickers.Keys) {
            if (-not $rowTickers.ContainsKey($tk)) {
                $rowIndex = $dgvStocks.Rows.Add([string]($dgvStocks.Rows.Count + 1), $tk, "", "", "", "", "", "", "")
                $dgvStocks.Rows[$rowIndex].Tag = $tk
                Write-Host "[STOCK] Saham masuk tabel (dimiliki): $tk"
            }
        }
        $stale = @()
        foreach ($row in $dgvStocks.Rows) { if ($row.Tag -and -not $liveTickers.ContainsKey([string]$row.Tag)) { $stale += $row } }
        foreach ($row in $stale) {
            Write-Host "[STOCK] Saham keluar dari tabel (tidak dimiliki lagi): $($row.Tag)"
            $dgvStocks.Rows.Remove($row)
        }
    } catch {
        Write-Host "[STOCK][ERROR] Sync-StockRows: $($_.Exception.Message)" -ForegroundColor Yellow
    }
}

# ===== FUNGSI KARTU SAHAM =====
function Hide-CardBuyStrip {
    # strip beli diganti menu klik kanan; fungsi ini kini membatalkan pilihan kartu
    $Global:CardSelTicker = ""
    foreach ($tk2 in @($Global:StockCards.Keys)) {
        try { $Global:StockCards[$tk2].Panel.BackColor = [System.Drawing.Color]::FromArgb(42, 42, 50) } catch {}
    }
}

function New-StockCard([string]$tk) {
    $card = New-Object System.Windows.Forms.Panel
    $card.Tag = $tk
    $card.Size = New-Object System.Drawing.Size(205, 145)
    $card.Margin = New-Object System.Windows.Forms.Padding(6)
    $card.BackColor = [System.Drawing.Color]::FromArgb(42, 42, 50)
    $card.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $card.Cursor = [System.Windows.Forms.Cursors]::Hand

    $lblT = New-Object System.Windows.Forms.Label
    $lblT.Text = $tk
    $lblT.Font = New-Object System.Drawing.Font("Segoe UI", 11, [System.Drawing.FontStyle]::Bold)
    $lblT.ForeColor = $ColorAccent
    $lblT.Location = New-Object System.Drawing.Point(8, 6)
    $lblT.Size = New-Object System.Drawing.Size(185, 20)
    $lblT.Tag = $tk

    $lblP = New-Object System.Windows.Forms.Label
    $lblP.Text = "Rp -"
    $lblP.Font = New-Object System.Drawing.Font("Consolas", 13, [System.Drawing.FontStyle]::Bold)
    $lblP.ForeColor = $ColorText
    $lblP.Location = New-Object System.Drawing.Point(8, 28)
    $lblP.Size = New-Object System.Drawing.Size(185, 26)
    $lblP.Tag = $tk

    $lblD = New-Object System.Windows.Forms.Label
    $lblD.Text = "Data 1 jam belum tersedia"
    $lblD.Font = New-Object System.Drawing.Font("Segoe UI", 8.5)
    $lblD.ForeColor = [System.Drawing.Color]::Gray
    $lblD.Location = New-Object System.Drawing.Point(8, 56)
    $lblD.Size = New-Object System.Drawing.Size(185, 18)
    $lblD.Tag = $tk

    $mini = New-Object System.Windows.Forms.DataVisualization.Charting.Chart
    $mini.Tag = $tk
    $mini.Location = New-Object System.Drawing.Point(6, 78)
    $mini.Size = New-Object System.Drawing.Size(150, 48)
    $mini.BackColor = $ColorPanel
    try {
        $miniArea = New-Object System.Windows.Forms.DataVisualization.Charting.ChartArea
        $miniArea.BackColor = $ColorPanel
        $miniArea.AxisX.LabelStyle.ForeColor = $ColorGrid
        $miniArea.AxisY.LabelStyle.ForeColor = $ColorGrid
        $miniArea.AxisX.MajorGrid.LineColor = $ColorGrid
        $miniArea.AxisY.MajorGrid.LineColor = $ColorGrid
        $miniArea.AxisX.IsMarginVisible = $false
        $miniArea.AxisY.IsStartedFromZero = $false
        try { $miniArea.AxisX.LabelStyle.Enabled = $false } catch {}
        try { $miniArea.AxisY.LabelStyle.Enabled = $false } catch {}
        $mini.ChartAreas.Add($miniArea)
        $miniSeries = New-Object System.Windows.Forms.DataVisualization.Charting.Series
        $miniSeries.ChartType = [System.Windows.Forms.DataVisualization.Charting.SeriesChartType]::Line
        $miniSeries.XValueType = [System.Windows.Forms.DataVisualization.Charting.ChartValueType]::DateTime
        $miniSeries.BorderWidth = 1
        $miniSeries.Color = $ColorAccent
        $miniSeries.MarkerStyle = [System.Windows.Forms.DataVisualization.Charting.MarkerStyle]::Circle
        $miniSeries.MarkerSize = 3
        $miniSeries.MarkerColor = $ColorAccent
        $mini.Series.Add($miniSeries)
    } catch { Write-ChartError "New-StockCard/$tk" $_ }

    $clickHandler = {
        # Klik kartu saat mode layar penuh -> pulihkan tampilan normal dulu
        # (agar grafik besar saham terpilih langsung terlihat di bawah)
        try { if ($Global:CardsMaximized) { Set-CardsMaximized $false } } catch { }
        Select-StockCard ([string]$this.Tag)
    }
    $rightHandler = {
        param($sender, $e)
        if ($e.Button -eq [System.Windows.Forms.MouseButtons]::Right) {
            Select-StockCard ([string]$sender.Tag)
            # Tanda proses/loading sebelum menu opsi beli muncul
            Show-StockMenuLoading { $null = Load-StocksData }
            try { $Global:menuCardBuy.Hide() } catch { }
            try { $Global:menuCardBuy.Show($sender, $e.Location) } catch { }
        }
    }
    foreach ($c in @($card, $lblT, $lblP, $lblD, $mini)) {
        $c.Add_Click($clickHandler)
        $c.Add_MouseUp($rightHandler)
    }
    $btnReload = New-Object System.Windows.Forms.Button
    $btnReload.Text = "Reload"
    $btnReload.Tag = $tk
    $btnReload.Location = New-Object System.Drawing.Point(158, 90)
    $btnReload.Size = New-Object System.Drawing.Size(40, 24)
    $btnReload.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnReload.Font = New-Object System.Drawing.Font("Segoe UI", 7)
    $btnReload.BackColor = [System.Drawing.Color]::FromArgb(60, 60, 70)
    $btnReload.ForeColor = [System.Drawing.Color]::White
    $btnReload.Visible = $false
    $btnReload.Add_Click({
        try { $Global:StockCards[[string]$this.Tag].ReloadPending = $true } catch { }
    })

    $lblDir = New-Object System.Windows.Forms.Label
    $lblDir.Tag = $tk
    $lblDir.Text = "-"
    $lblDir.Font = New-Object System.Drawing.Font("Segoe UI", 10, [System.Drawing.FontStyle]::Bold)
    $lblDir.ForeColor = [System.Drawing.Color]::Gray
    $lblDir.Location = New-Object System.Drawing.Point(6, 78)
    $lblDir.Size = New-Object System.Drawing.Size(191, 48)
    $lblDir.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
    $lblDir.Visible = $false
    $lblDir.BackColor = [System.Drawing.Color]::FromArgb(30, 30, 36)

    $lblUpd = New-Object System.Windows.Forms.Label
    $lblUpd.Tag = $tk
    $lblUpd.Text = ""
    $lblUpd.Font = New-Object System.Drawing.Font("Segoe UI", 7)
    $lblUpd.ForeColor = [System.Drawing.Color]::Gray
    $lblUpd.Location = New-Object System.Drawing.Point(6, 127)
    $lblUpd.Size = New-Object System.Drawing.Size(191, 14)
    $lblUpd.Visible = $false

    $card.Controls.Add($lblT)
    $card.Controls.Add($lblP)
    $card.Controls.Add($lblD)
    $card.Controls.Add($mini)
    $card.Controls.Add($btnReload)
    $card.Controls.Add($lblDir)
    $card.Controls.Add($lblUpd)

    $Global:flowCards.Controls.Add($card)
    $Global:StockCards[$tk] = @{ Panel = $card; Price = $lblP; Delta = $lblD; Chart = $mini; Series = $miniSeries; Area = $miniArea; Base = 0.0; Reload = $btnReload; Dir = $lblDir; Upd = $lblUpd; ReloadPending = $false; LastReload = $null }
    try { Set-CardGraphMode $Global:StockCards[$tk] } catch { }
    return $card
}

function Remove-StockCard([string]$tk) {
    if (-not $Global:StockCards.ContainsKey($tk)) { return }
    try {
        $info = $Global:StockCards[$tk]
        $Global:flowCards.Controls.Remove($info.Panel)
        $info.Panel.Dispose()
    } catch {}
    $Global:StockCards.Remove($tk)
    if ($Global:CardSelTicker -eq $tk) { Hide-CardBuyStrip }
}

function Select-StockCard([string]$tk) {
    if (-not $Global:StockCards.ContainsKey($tk)) { return }
    $Global:CardSelTicker = $tk
    foreach ($tk2 in $Global:StockCards.Keys) {
        try {
            if ($tk2 -eq $tk) { $Global:StockCards[$tk2].Panel.BackColor = [System.Drawing.Color]::FromArgb(0, 70, 130) }
            else { $Global:StockCards[$tk2].Panel.BackColor = [System.Drawing.Color]::FromArgb(42, 42, 50) }
        } catch {}
    }
    # grafik besar mengikuti kartu (kosongkan pilihan tabel supaya tidak menimpa)
    try { $dgvStocks.ClearSelection() } catch {}
    $Global:SelectedTicker = $tk
    $Global:IsZoomed = $false
    $Global:ZoomLevel = 1.0
    Update-Chart
}

function Get-OwnedTickerSet {
    $owned = @{}
    try {
        if (($null -ne $Global:GameState) -and ($null -ne $Global:GameState.PSObject.Properties['Portfolio']) -and ($null -ne $Global:GameState.Portfolio)) {
            foreach ($p in $Global:GameState.Portfolio.PSObject.Properties) {
                $shares = 0.0
                $shP = $p.Value.PSObject.Properties['Shares']
                if ($null -ne $shP) { try { $shares = [double]$shP.Value } catch {} }
                if ($shares -gt 0) { $owned[$p.Name] = $true }
            }
        }
    } catch {}
    return $owned
}

function Sync-StockCards([object[]]$stocks = $null) {
    try {
        if ($null -eq $stocks) { $stocks = @(Load-StocksData) }
        # Data gagal dibaca (kosong/korup): JANGAN hapus semua kartu - pertahankan
        # tampilan terakhir sampai data sehat kembali (anti wipe total).
        if ($null -eq $stocks -or @($stocks).Count -eq 0) { return }
        $owned = Get-OwnedTickerSet
        $live = @{}
        foreach ($s in @($stocks)) {
            if ($null -eq $s) { continue }
            $tk = [string]$s.Ticker
            if ([string]::IsNullOrWhiteSpace($tk)) { continue }
            $live[$tk] = $true
            $hasCard = $Global:StockCards.ContainsKey($tk)
            if ($owned.ContainsKey($tk)) {
                if ($hasCard) { Remove-StockCard $tk }
            } else {
                if (-not $hasCard) { New-StockCard $tk | Out-Null }
            }
        }
        if ($live.Count -eq 0) { return }
        $dead = @()
        foreach ($tk in @($Global:StockCards.Keys)) { if (-not $live.ContainsKey($tk)) { $dead += $tk } }
        foreach ($tk in $dead) { Remove-StockCard $tk }
    } catch {
        Write-Host "[STOCK][ERROR] Sync-StockCards: $($_.Exception.Message)" -ForegroundColor Yellow
    }
}

# ===== MODE GRAFIK KARTU (live / manual / off) =====
function Set-CardGraphMode($info) {
    if ($null -eq $info) { return }
    $mode = Get-PrefCardGraph
    try {
        if ($mode -eq "off") {
            $info.Chart.Visible = $false
            $info.Reload.Visible = $false
            $info.Upd.Visible = $false
            $info.Dir.Visible = $true
        } elseif ($mode -eq "manual") {
            $info.Chart.Visible = $true
            $info.Dir.Visible = $false
            $info.Reload.Visible = $true
            $info.Upd.Visible = $true
            if ($null -eq $info.LastReload) { $info.Upd.Text = "belum dimuat - klik Reload" }
            else { $info.Upd.Text = ("update {0:N0} dtk lalu" -f ([DateTime]::Now - $info.LastReload).TotalSeconds) }
        } else {
            $info.Chart.Visible = $true
            $info.Dir.Visible = $false
            $info.Reload.Visible = $false
            $info.Upd.Visible = $false
        }
    } catch { }
}

function Apply-CardGraphModeAll {
    $Global:CardStaggerPos = 0
    $Global:CardStaggerDue = $true
    foreach ($tk2 in @($Global:StockCards.Keys)) {
        try { Set-CardGraphMode $Global:StockCards[$tk2] } catch { }
    }
}

# Arah + durasi: berapa detik harga terakhir NAIK/TURUN/DIAM terus-menerus
# (logika pasangan berurutan sama seperti Get-MomentumStocks, tapi per ticker)
function Get-CardDirection($hist) {
    $res = @{ Dir = "diam"; Sec = 0 }
    try {
        # List+Add: $array += itu O(n^2) di PS 5.1. Waktu dipakai dari cache
        # Add-HistPointTimeCache lewat Get-HistPointTime (parse sekali per titik).
        $ptsList = New-Object System.Collections.Generic.List[object]
        foreach ($pt in @($hist)) {
            $t = Get-HistPointTime $pt $null
            $p = Get-HistPricePt $pt
            if ($null -ne $t -and $p -gt 0) { $ptsList.Add(@($t, $p)) }
        }
        $pts = $ptsList.ToArray()
        $n = $pts.Count
        if ($n -lt 2) { return $res }
        $dir = "diam"
        if ([double]$pts[$n-1][1] -gt [double]$pts[$n-2][1]) { $dir = "naik" }
        elseif ([double]$pts[$n-1][1] -lt [double]$pts[$n-2][1]) { $dir = "turun" }
        $runStart = $n - 2
        for ($i = $n - 1; $i -ge 1; $i--) {
            $c = [double]$pts[$i][1]
            $p = [double]$pts[$i-1][1]
            $d = "diam"
            if ($c -gt $p) { $d = "naik" } elseif ($c -lt $p) { $d = "turun" }
            if ($d -ne $dir) { break }
            $runStart = $i - 1
        }
        $sec = 0
        try { $sec = [int]([DateTime]$pts[$n-1][0]).Subtract([DateTime]$pts[$runStart][0]).TotalSeconds } catch { $sec = 0 }
        $res.Dir = $dir
        $res.Sec = $sec
    } catch { }
    return $res
}

function Get-HistoryPtsFromDb([string]$Ticker) {
    # Query SQLite LANGSUNG (DB-first) untuk satu ticker, SATU materialisasi per baris.
    # Dipakai Fetch-HistoryPts dan Process-HistRefreshQ sebagai pengganti
    # Start-Job/HistoryWorker (Start-Job di PS 5.1 spawn process = freeze UI).
    # TIDAK memakai Get-StockHistoryDB/Invoke-DbQuery: jalur itu membuat
    # [ordered]@{} + [pscustomobject] per baris (lalu dikonversi lagi 2x) - komentar
    # di kode sendiri mencatat 1000 baris = 1-2 detik per query. Di sini tiap baris
    # langsung jadi hashtable (pembaca titik mendukung IDictionary) dan urutan
    # dikembalikan ke waktu naik seperti Get-StockHistoryDB.
    # Return array titik, atau @() bila DB kosong/gagal.
    if ([string]::IsNullOrWhiteSpace($Ticker)) { return @() }
    $cmd = $null
    $reader = $null
    try {
        $db = Get-GameDb
        if ($null -eq $db) { return @() }
        $cmd = $db.CreateCommand()
        $cmd.CommandText = "SELECT TimeIso, O, H, L, C FROM stock_history WHERE Ticker = @t ORDER BY TimeIso DESC LIMIT 1000;"
        $cmd.CommandTimeout = 10
        $null = $cmd.Parameters.AddWithValue("@t", [string]$Ticker)
        $reader = $cmd.ExecuteReader()
        $ptsList = New-Object System.Collections.Generic.List[object]
        while ($reader.Read()) {
            $tIso = [string]$reader.GetValue(0)
            $oV = [double]$reader.GetValue(1)
            $hV = [double]$reader.GetValue(2)
            $lV = [double]$reader.GetValue(3)
            $cV = [double]$reader.GetValue(4)
            $ptsList.Add(@{ Time = $tIso; O = $oV; H = $hV; L = $lV; C = $cV; Price = $cV })
        }
        $arr = $ptsList.ToArray()
        if ($arr.Count -gt 1) { [Array]::Reverse($arr) }
        return $arr
    } catch { return @() }
    finally {
        if ($null -ne $reader) { try { $reader.Dispose() } catch { } }
        if ($null -ne $cmd) { try { $cmd.Dispose() } catch { } }
    }
}

# Ambil titik history mentah utk satu saham: DB dulu (stock_history via
# Get-HistoryPtsFromDb), fallback ke History di JSON (mode lama / DB mati).
# Titik berformat {Time,O,H,L,C,Price} - hashtable dari DB, PSCustomObject dari
# JSON; semua pembaca titik mendukung keduanya (Get-EntryField menangani IDictionary).
function Fetch-HistoryPts($s) {
    $tk = ""
    try { $tk = [string]$s.Ticker } catch { }
    if ([string]::IsNullOrWhiteSpace($tk)) { return @() }
    $pts = @(Get-HistoryPtsFromDb $tk)
    if ($pts.Count -eq 0) {
        $pts = @()
        try {
            $hP = $s.PSObject.Properties['History']
            if ($null -ne $hP -and $null -ne $hP.Value) { $pts = @($hP.Value) }
        } catch { $pts = @() }
    }
    # Parse waktu LAZY lewat Get-HistPointTime saat titik dipakai (di-cache di _Dt),
    # bukan eager untuk seluruh titik saat fetch.
    return $pts
}

function Enqueue-HistoryRefresh([string]$Ticker) {
    if ([string]::IsNullOrWhiteSpace($Ticker)) { return }
    try {
        if ($null -eq $script:HistRefreshQ) { $script:HistRefreshQ = New-Object System.Collections.Generic.List[string] }
        if ($null -eq $script:HistRefreshActive) { $script:HistRefreshActive = @{} }
        if ($script:HistRefreshActive.ContainsKey($Ticker)) { return }
        if (-not $script:HistRefreshQ.Contains($Ticker)) { $script:HistRefreshQ.Add($Ticker) }
    } catch { }
}

function Get-HistoryFor($s, [switch]$Force) {
    if ($null -eq $s) { return @() }
    $tk = ""
    try { $tk = [string]$s.Ticker } catch { }
    if ([string]::IsNullOrWhiteSpace($tk)) { return @() }
    try {
        $now = [DateTime]::Now
        if ($null -eq $script:HistCache) { $script:HistCache = @{} }
        if ($Force) {
            if ($script:HistCache.ContainsKey($tk)) {
                $cached = $script:HistCache[$tk]
                if ($null -ne $cached -and ($now - [DateTime]$cached.At).TotalSeconds -lt 30.0) { return $cached.Data }
            }
            $pts = @(Fetch-HistoryPts $s)
            $script:HistCache[$tk] = @{ At = $now; Data = $pts }
            return $pts
        }
        if ($script:HistCache.ContainsKey($tk)) {
            $ce = $script:HistCache[$tk]
            if ($null -ne $ce) {
                $age = 999999.0
                try { $age = ($now - [DateTime]$ce.At).TotalSeconds } catch { }
                if ($age -lt 30.0) { return $ce.Data }
                Enqueue-HistoryRefresh $tk
                return $ce.Data
            }
        }
        Enqueue-HistoryRefresh $tk
        return @()
    } catch { return @() }
}

function Restore-HistoryFromMain([string]$Ticker) {
    try {
        $stock = Load-StocksData | Where-Object { [string]$_.Ticker -eq $Ticker } | Select-Object -First 1
        if ($null -eq $stock) { return $false }
        $points = @(Fetch-HistoryPts $stock)
        if ($points.Count -eq 0) { return $false }
        if ($null -eq $script:HistCache) { $script:HistCache = @{} }
        $script:HistCache[$Ticker] = @{ At = [DateTime]::Now; Data = $points }
        return $true
    } catch { return $false }
}

function Process-HistRefreshQ {
    try {
        if ($null -eq $script:HistRefreshQ -or $script:HistRefreshQ.Count -eq 0) { return }
        $now = [DateTime]::Now
        if ($null -ne $script:HistRefreshRetryAt -and $now -lt $script:HistRefreshRetryAt) { return }
        if ($null -eq $script:HistRefreshActive) { $script:HistRefreshActive = @{} }
        # Satu ticker per tick, query SQLite LANGSUNG di UI thread (DB-first).
        # Start-Job/HistoryWorker dihapus: di PS 5.1 Start-Job spawn powershell.exe
        # baru (2-4 dtk block per panggilan - penyebab freeze berkala di perf_gui.log).
        $ticker = [string]$script:HistRefreshQ[0]
        $script:HistRefreshQ.RemoveAt(0)
        if ([string]::IsNullOrWhiteSpace($ticker)) { return }
        $script:HistRefreshActive[$ticker] = $true
        try {
            $swQ = [System.Diagnostics.Stopwatch]::StartNew()
            $points = @(Get-HistoryPtsFromDb $ticker)
            $swQ.Stop()
            if ($swQ.Elapsed.TotalMilliseconds -gt 200) { Log-Perf ("HistRef/DbQuery/pts" + $points.Count) $swQ.Elapsed.TotalMilliseconds }
            if ($points.Count -eq 0) {
                # DB kosong/gagal utk ticker ini: fallback JSON History.
                # Restore-HistoryFromMain mengisi HistCache di dalam (via Fetch-HistoryPts).
                # Re-queue langsung (bukan Enqueue-HistoryRefresh) karena status aktif
                # ticker ini baru dibersihkan di finally blok.
                $swF = [System.Diagnostics.Stopwatch]::StartNew()
                $fbOk = Restore-HistoryFromMain $ticker
                $swF.Stop()
                if ($swF.Elapsed.TotalMilliseconds -gt 200) { Log-Perf ("HistRef/Fallback/ok" + $fbOk) $swF.Elapsed.TotalMilliseconds }
                if (-not $fbOk) {
                    if (-not $script:HistRefreshQ.Contains($ticker)) { $script:HistRefreshQ.Add($ticker) }
                    $script:HistRefreshRetryAt = $now.AddSeconds(5)
                }
                return
            }
            # TANPA annotate eager di sini: parse waktu dilakukan LAZY lewat
            # Get-HistPointTime saat titik benar-benar dipakai (di-cache di _Dt).
            # Annotate 1000 titik per refresh = 1000x DateTimeOffset.Parse di UI thread.
            if ($null -eq $script:HistCache) { $script:HistCache = @{} }
            $script:HistCache[$ticker] = @{ At = $now; Data = $points }
            $script:HistRefreshRetryAt = $null
        } catch {
            # Gagal tak terduga: kembalikan ke antrean dengan jeda retry singkat.
            if (-not $script:HistRefreshQ.Contains($ticker)) { $script:HistRefreshQ.Add($ticker) }
            $script:HistRefreshRetryAt = $now.AddSeconds(5)
        } finally {
            $null = $script:HistRefreshActive.Remove($ticker)
        }
    } catch { }
}

function Stop-HistoryRefreshWorker {
    # Tidak lagi memakai job; cukup kosongkan antrean dan status aktif.
    try {
        if ($null -ne $script:HistRefreshQ) { $script:HistRefreshQ.Clear() }
        if ($null -ne $script:HistRefreshActive) { $script:HistRefreshActive.Clear() }
    } catch { }
    $script:HistRefreshRetryAt = $null
}

# Parse waktu titik history SEKALI lalu cache di point itu sendiri (_Dt).
# Loop gambar (Update-StockCards/Update-Chart) memanggil Get-HistPointTime ribuan
# kali per tick untuk titik yang sama; tanpa cache, DateTimeOffset.Parse berulang
# inilah penyebab Update-StockCards memakan 4-8 detik per tick (perf_gui.log).
# Titik berupa primitif/string tidak bisa diberi properti - langsung return $null.
function Add-HistPointTimeCache($pt) {
    if ($null -eq $pt) { return $null }
    $isDict = ($pt -is [System.Collections.IDictionary])
    if (-not $isDict -and ($pt -is [ValueType] -or $pt -is [string])) { return $null }
    try {
        if ($isDict) {
            if ($pt.Contains('_Dt') -and $null -ne $pt['_Dt']) { return [DateTime]$pt['_Dt'] }
        } else {
            $dtProp = $pt.PSObject.Properties['_Dt']
            if ($null -ne $dtProp -and $null -ne $dtProp.Value) { return [DateTime]$dtProp.Value }
        }
    } catch { }
    $parsed = $null
    try {
        $timeValue = Get-EntryField $pt 'Time'
        if ($null -ne $timeValue) {
            if ($timeValue -is [DateTimeOffset]) { $parsed = $timeValue.LocalDateTime }
            elseif ($timeValue -is [DateTime]) {
                if ($timeValue.Kind -eq [DateTimeKind]::Utc) { $parsed = $timeValue.ToLocalTime() }
                else { $parsed = $timeValue }
            } else {
                $timeStr = [string]$timeValue
                if ($timeStr -match '^\d{10,13}$') {
                    if ($timeStr.Length -eq 13) { $parsed = [DateTimeOffset]::FromUnixTimeMilliseconds([long]$timeStr).LocalDateTime }
                    else { $parsed = [DateTimeOffset]::FromUnixTimeSeconds([long]$timeStr).LocalDateTime }
                } else {
                    try { $parsed = [DateTimeOffset]::Parse($timeStr, [System.Globalization.CultureInfo]::InvariantCulture).LocalDateTime } catch { }
                    if ($null -eq $parsed) { try { $parsed = [DateTime]::Parse($timeStr) } catch { } }
                }
            }
        }
    } catch { }
    if ($null -eq $parsed) { return $null }
    try {
        if ($isDict) { $pt['_Dt'] = $parsed }
        else { $pt | Add-Member -NotePropertyName '_Dt' -NotePropertyValue $parsed -Force }
    } catch { }
    return $parsed
}

function Get-HistPointTime($pt, $fallback) {
    $parsed = Add-HistPointTimeCache $pt
    if ($null -ne $parsed) { return $parsed }
    return $fallback
}

function Get-ChartWindowCutoff($Points, [DateTime]$Now, [double]$Minutes) {
    $cutoff = $Now.AddMinutes(-$Minutes)
    # Points urut waktu NAIK. Pindai dari titik TERBARU: kasus umum (ada data
    # dalam window) selesai setelah ±1 parse, bukan memindai seluruh titik
    # (DateTimeOffset.Parse per titik mahal - dulu bisa 1000 parse per panggilan,
    # dipanggil untuk setiap kartu setiap tick). Semantik identik dengan pemindaian
    # maju: return cutoff bila ada titik >= cutoff atau waktu invalid; bila semua
    # titik lebih tua dari cutoff, return latest - Minutes.
    $arr = @($Points)
    $latest = $null
    for ($i = $arr.Count - 1; $i -ge 0; $i--) {
        $time = Get-HistPointTime $arr[$i] $null
        if ($null -eq $time) { return $cutoff }
        if ($null -eq $latest) { $latest = $time }
        if ($time -ge $cutoff) { return $cutoff }
    }
    if ($null -ne $latest) { return $latest.AddMinutes(-$Minutes) }
    return $cutoff
}

function Get-OldChartPoints($Points, [DateTime]$Cutoff) {
    $old = New-Object System.Collections.Generic.List[object]
    foreach ($point in @($Points)) {
        $time = Get-HistPointTime $point $null
        if ($null -ne $time -and $time -le $Cutoff) { $old.Add($point) }
    }
    return $old.ToArray()
}

function Get-ChartHistoryFor($s) {
    if ($null -eq $s) { return @() }
    $tk = ""
    try { $tk = [string]$s.Ticker } catch { }
    if ([string]::IsNullOrWhiteSpace($tk)) { return @() }
    try {
        $now = [DateTime]::Now
        if ($null -eq $script:ChartHistDisplay) { $script:ChartHistDisplay = @{} }
        if ($null -eq $script:ChartHistPending) { $script:ChartHistPending = @{} }
        $live = @(Get-HistoryFor $s)
        if ($script:ChartHistPending.ContainsKey($tk)) {
            $pending = $script:ChartHistPending[$tk]
            if ($null -ne $pending -and $now -ge [DateTime]$pending.VisibleAt) {
                $script:ChartHistDisplay[$tk] = @{ At = [DateTime]$pending.At; Data = $pending.Data }
                $script:ChartForceDraw = $true
                $null = $script:ChartHistPending.Remove($tk)
            }
        }
        if (-not $script:ChartHistPending.ContainsKey($tk) -and $live.Count -gt 0) {
            $script:ChartHistPending[$tk] = @{ At = $now; Data = $live; VisibleAt = $now.AddSeconds(60.0) }
            if (-not $script:ChartHistDisplay.ContainsKey($tk)) {
                $old = @(Get-OldChartPoints $live $now.AddMinutes(-1.0))
                if ($old.Count -gt 0) {
                    $script:ChartHistDisplay[$tk] = @{ At = $now; Data = $old }
                    $script:ChartForceDraw = $true
                }
            }
        }
        if ($script:ChartHistDisplay.ContainsKey($tk)) {
            $display = $script:ChartHistDisplay[$tk]
            if ($null -ne $display) { return $display.Data }
        }
        return @()
    } catch { return @() }
}

function Request-ChartRedraw {
    $script:ChartForceDraw = $true
    if (-not [string]::IsNullOrWhiteSpace($Global:SelectedTicker)) { Enqueue-HistoryRefresh $Global:SelectedTicker }
}

function Update-CardDirLabel($info, $s) {
    try {
        $hist = @(Get-HistoryFor $s)
        $di = Get-CardDirection $hist
        if ($di.Dir -eq "naik") {
            $info.Dir.Text = ("+ NAIK ({0} dtk)" -f $di.Sec)
            $info.Dir.ForeColor = $ColorSuccess
        } elseif ($di.Dir -eq "turun") {
            $info.Dir.Text = ("- TURUN ({0} dtk)" -f $di.Sec)
            $info.Dir.ForeColor = $ColorDanger
        } else {
            $info.Dir.Text = ("= DIAM ({0} dtk)" -f $di.Sec)
            $info.Dir.ForeColor = [System.Drawing.Color]::Gray
        }
    } catch { }
}

function Update-StockCards([object[]]$stocks = $null) {
    if ($Global:StockCards.Count -eq 0) { return }
    $now = [DateTime]::Now
    $cutoff = $now.AddMinutes(-60.0)
    $cardMode = Get-PrefCardGraph
    $chartRefresh = (($cardMode -eq "live") -and (($Global:CardChartTick % 5) -eq 0))
    if ($cardMode -eq "auto") {
        $autoSec = Get-PrefCardAutoSec
        $elapsed = 999999.0
        if ($null -ne $Global:CardAutoLast) { try { $elapsed = ([DateTime]::Now - $Global:CardAutoLast).TotalSeconds } catch { } }
        if ($elapsed -ge $autoSec) {
            $chartRefresh = $true; $Global:CardAutoLast = [DateTime]::Now
            # paket data disiapkan di belakang: antrekan refresh history semua saham
            try {
                if ($null -eq $script:HistRefreshQ) { $script:HistRefreshQ = New-Object System.Collections.Generic.List[string] }
                foreach ($s0 in @($stocks)) {
                    if ($null -eq $s0) { continue }
                    $tk0 = [string]$s0.Ticker
                    if ([string]::IsNullOrWhiteSpace($tk0)) { continue }
                    if (-not $script:HistRefreshQ.Contains($tk0)) { $script:HistRefreshQ.Add($tk0) }
                }
            } catch { }
        }
        try {
            $remain = $autoSec - $elapsed
            if ($remain -lt 0) { $remain = 0 }
            $lblCardCountdown.Visible = $true
            $lblCardCountdown.Text = ("reload grafik dalam {0:N0} dtk" -f [Math]::Ceiling($remain))
        } catch { }
    } else {
        try { $lblCardCountdown.Visible = $false } catch { }
    }
    $Global:CardChartTick++
    # ===== STAGGER: pilih maksimal beberapa kartu per tick utk redraw grafik =====
    $batch = 6
    $doStagger = $false
    if ($cardMode -eq "live") {
        # rolling tiap tick: tiap kartu ter-refresh tiap ~6 tick (mirip lama, tapi tanpa burst)
        $doStagger = $true
    } elseif ($cardMode -eq "auto") {
        if ($chartRefresh) { $Global:CardStaggerDue = $true }
        $doStagger = [bool]$Global:CardStaggerDue
    }
    $drawSet = @{}
    if ($doStagger) {
        $tickerList = @()
        foreach ($s0 in @($stocks)) {
            if ($null -eq $s0) { continue }
            $tk0 = [string]$s0.Ticker
            if (-not [string]::IsNullOrWhiteSpace($tk0)) { $tickerList += $tk0 }
        }
        $cnt = $tickerList.Count
        if ($cnt -gt 0) {
            if ($Global:CardStaggerPos -ge $cnt) { $Global:CardStaggerPos = 0 }
            for ($k = 0; $k -lt $batch; $k++) {
                $drawSet[$tickerList[(($Global:CardStaggerPos + $k) % $cnt)]] = $true
            }
            $nextPos = $Global:CardStaggerPos + $batch
            if ($nextPos -ge $cnt) {
                # satu ronde penuh selesai
                $Global:CardStaggerPos = 0
                if ($cardMode -eq "auto") { $Global:CardStaggerDue = $false }
            } else {
                $Global:CardStaggerPos = $nextPos
            }
        }
    }
    foreach ($s in @($stocks)) {
        if ($null -eq $s) { continue }
        $tk = [string]$s.Ticker
        if ([string]::IsNullOrWhiteSpace($tk)) { continue }
        if (-not $Global:StockCards.ContainsKey($tk)) { continue }
        $info = $Global:StockCards[$tk]
        $price = 0.0
        try { $price = [double]$s.Price } catch {}
        try { $info.Price.Text = "Rp {0:N2}" -f $price } catch {}

        # grafik mini 1 jam + harga dasar utk up/down (mode: live / manual / off)
        # stagger: hanya kartu yang dipilih batch tick ini; kartu di luar layar dilewati
        $doChart = $false
        if ($cardMode -eq "manual") {
            # manual: reload tetap langsung saat tombol Reload diklik (1 kartu = murah)
            $doChart = $false
        } elseif (($cardMode -eq "live" -or $cardMode -eq "auto") -and $doStagger -and $drawSet.ContainsKey($tk)) {
            $doChart = $true
            try {
                $pnl = $info.Panel
                if (-not $pnl.Visible) { $doChart = $false }
                else {
                    $b = $pnl.Bounds
                    $cl = $pnl.Parent.ClientRectangle
                    if (($b.Bottom -lt 0) -or ($b.Top -gt $cl.Bottom) -or ($b.Right -lt 0) -or ($b.Left -gt $cl.Right)) { $doChart = $false }
                }
            } catch { }
        }
        $forceHist = $false
        if ($cardMode -eq "manual") {
            try {
                if ($info.ReloadPending) { $info.ReloadPending = $false; $info.LastReload = [DateTime]::Now; $doChart = $true; $forceHist = $true }
                if ($null -eq $info.LastReload) { $info.Upd.Text = "belum dimuat - klik Reload" }
                else { $info.Upd.Text = ("update {0:N0} dtk lalu" -f ([DateTime]::Now - $info.LastReload).TotalSeconds) }
            } catch { }
        } elseif ($cardMode -eq "off") {
            try { Update-CardDirLabel $info $s } catch { }
        }
        if ($doChart) {
            $basePrice = 0.0
            $haveBase = $false
            try {
                if ($forceHist) { Enqueue-HistoryRefresh $tk }
                $hist = @(Get-ChartHistoryFor $s)
                $cutoff = Get-ChartWindowCutoff $hist $now 60.0
                if ($hist.Count -gt 0) {
                    $total = $hist.Count
                    if ($total -gt 0) {
                        # hemat parse: cari titik pertama dalam window dari belakang
                        $startIdx = 0
                        for ($si = $total - 1; $si -ge 0; $si--) {
                            $dt0 = Get-HistPointTime $hist[$si] $null
                            if ($null -ne $dt0 -and $dt0 -lt $cutoff) { $startIdx = $si + 1; break }
                        }
                        if ($startIdx -ge $total) { $startIdx = $total - 1 }
                        $stride = [Math]::Max(1, [int][Math]::Ceiling((($total - $startIdx) / 240.0)))
                        $info.Series.Points.Clear()
                        $pts = 0
                        for ($i = $startIdx; $i -lt $total; $i++) {
                            $pt = $hist[$i]
                            $dt = Get-HistPointTime $pt $null
                            if ($null -eq $dt) { $dt = $now.AddSeconds(($i + 1) - $total) }
                            $pricePt = Get-HistPricePt $pt
                            if ($dt -ge $cutoff) {
                                if (-not $haveBase) { $basePrice = $pricePt; $haveBase = $true }
                                if ((($pts % $stride) -eq 0) -or ($pts -eq ($total - 1))) { [void]$info.Series.Points.AddXY([DateTime]$dt, [double]$pricePt) }
                                $pts++
                            }
                        }
                        if ($info.Series.Points.Count -gt 0) {
                            $ymin = [double]::MaxValue; $ymax = [double]::MinValue
                            foreach ($p2 in $info.Series.Points) {
                                if ($p2.YValues[0] -lt $ymin) { $ymin = $p2.YValues[0] }
                                if ($p2.YValues[0] -gt $ymax) { $ymax = $p2.YValues[0] }
                            }
                            $m = ($ymax - $ymin) * 0.1
                            if ($m -eq 0) { $m = 1.0 }
                            $info.Area.AxisY.Minimum = [Math]::Floor($ymin - $m)
                            $info.Area.AxisY.Maximum = [Math]::Ceiling($ymax + $m)
                        }
                    }
                }
            } catch { Write-ChartError "Update-StockCards/$tk" $_ }
            $info.Base = $basePrice
        }

        # label up/down vs 1 jam lalu (pakai dasar yang di-cache tiap detik)
        try {
            $base = [double]$info.Base
            if ($base -gt 0) {
                $d = $price - $base
                $pct = ($d / $base) * 100.0
                if ($d -gt 0) { $info.Delta.Text = "NAIK +{0:N2} (+{1:N2}%)" -f $d, $pct; $info.Delta.ForeColor = $ColorSuccess }
                elseif ($d -lt 0) { $info.Delta.Text = "TURUN {0:N2} ({1:N2}%)" -f $d, $pct; $info.Delta.ForeColor = $ColorDanger }
                else { $info.Delta.Text = "TETAP (1 jam)"; $info.Delta.ForeColor = [System.Drawing.Color]::Gray }
            } else {
                $info.Delta.Text = "Data 1 jam belum tersedia"
                $info.Delta.ForeColor = [System.Drawing.Color]::Gray
            }
        } catch {}
    }
}

function Update-AnnounceUI {
    try {
        if (Test-Path $Global:AnnouncePath) {
            $mt = (Get-Item $Global:AnnouncePath).LastWriteTimeUtc.Ticks
            if ($mt -ne $Global:AnnounceStamp) {
                $Global:AnnounceStamp = $mt
                $items = Read-JsonSafe $Global:AnnouncePath @()
                if ($null -eq $items) { $items = @() }
                $items = @($items)
                $lines = @()
                $start = [Math]::Max(0, @($items).Count - 6)
                for ($i = $start; $i -lt @($items).Count; $i++) {
                    $it = $items[$i]
                    $msg = ""
                    $pMsg = $it.PSObject.Properties['Message']
                    if ($null -ne $pMsg) { $msg = [string]$pMsg.Value }
                    $t = [DateTime]::Now
                    $pTime = $it.PSObject.Properties['Time']
                    if ($null -ne $pTime) {
                        try { $t = [DateTime]::Parse([string]$pTime.Value, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind).ToLocalTime() } catch { }
                    }
                    $lines += ($t.ToString("dd-MM HH:mm") + "  " + $msg)
                }
                $lblAnnounce.Text = "PENGUMUMAN:" + [Environment]::NewLine + ($lines -join [Environment]::NewLine)
            }
        }
    } catch { }
}

function Update-Chart {
    if ($null -eq $script:ChartForceDraw) { $script:ChartForceDraw = $true }
    if ($null -eq $script:ChartLastKey) { $script:ChartLastKey = "" }
    if ($dgvStocks.SelectedRows.Count -gt 0) {
        $selTicker = $dgvStocks.SelectedRows[0].Tag
        if ($Global:SelectedTicker -ne $selTicker) { 
            $Global:SelectedTicker = $selTicker 
            $Global:IsZoomed = $false
            $Global:ZoomLevel = 1.0
        }
    }
    if ($Global:SelectedTicker -eq "") { return }

    # Guard redraw: candle menit hanya berubah per menit - jangan gambar ulang tiap detik
    $nowKey = [DateTime]::Now
    $drawKey = "{0}|{1}|{2}|{3}" -f $Global:SelectedTicker, $nowKey.ToString("yyyyMMddHHmm"), $Global:CurrentTimeframe, $Global:ChartCandles
    if (-not $script:ChartForceDraw -and $drawKey -eq $script:ChartLastKey) { return }
    $script:ChartForceDraw = $false
    $script:ChartLastKey = $drawKey

    $stocks = Load-StocksData
    $selData = $stocks | Where-Object { $_.Ticker -eq $Global:SelectedTicker } | Select-Object -First 1

    $selHist = @()
    if ($selData) { $selHist = @(Get-ChartHistoryFor $selData) }
    if ($selHist.Count -gt 0) {
        $chart.Series[0].Points.Clear()

        # Mode candlestick vs garis
        if ($Global:ChartCandles) {
            $chart.Series[0].ChartType = [System.Windows.Forms.DataVisualization.Charting.SeriesChartType]::Candlestick
            # badan candle lebih lebar agar terbaca (relatif thd jarak antar candle)
            $chart.Series[0]["PointWidth"] = "0.8"
            $chartArea.AxisX.LabelStyle.Format = "HH:mm"
        } else {
            $chart.Series[0].ChartType = [System.Windows.Forms.DataVisualization.Charting.SeriesChartType]::Line
            $chartArea.AxisX.LabelStyle.Format = "HH:mm:ss"
        }
        
        $minPrice = [double]::MaxValue
        $maxPrice = [double]::MinValue
        $now = [DateTime]::Now
        $selHistArr = @($selHist)
        $cutoff = Get-ChartWindowCutoff $selHistArr $now $Global:CurrentTimeframe
        # buffer candle utk agregasi (digambar setelah loop)
        $cBuf = @()

        # hemat parse: data urut waktu naik - cari titik pertama dalam window dr belakang
        $startIdx = 0
        for ($si = $selHistArr.Count - 1; $si -ge 0; $si--) {
            $dt0 = Get-HistPointTime $selHistArr[$si] $null
            if ($null -ne $dt0 -and $dt0 -lt $cutoff) { $startIdx = $si + 1; break }
        }
        if ($startIdx -ge $selHistArr.Count) { $startIdx = $selHistArr.Count - 1 }
        $idx = $startIdx

        for ($i = $startIdx; $i -lt $selHistArr.Count; $i++) {
            $pt = $selHistArr[$i]
            try {
                $price = Get-HistPricePt $pt
                $oV = $price; $hV = $price; $lV = $price
                $valueO = Get-EntryField $pt 'O'; if ($null -ne $valueO) { $oV = [double]$valueO }
                $valueH = Get-EntryField $pt 'H'; if ($null -ne $valueH) { $hV = [double]$valueH }
                $valueL = Get-EntryField $pt 'L'; if ($null -ne $valueL) { $lV = [double]$valueL }
                $dt = Get-HistPointTime $pt $null
                if ($null -eq $dt) { $dt = [DateTime]::Now.AddSeconds($idx - $selHist.Count) }

                if ($dt -ge $cutoff) {
                    if ($Global:ChartCandles) {
                        if ($lV -lt $minPrice) { $minPrice = $lV }
                        if ($hV -gt $maxPrice) { $maxPrice = $hV }
                        # candlestick: urutan Y = High, Low, Open, Close (digambar setelah agregasi)
                        $cBuf += [PSCustomObject]@{ Dt = $dt; O = $oV; H = $hV; L = $lV; C = $price }
                    } else {
                        if ($price -lt $minPrice) { $minPrice = $price }
                        if ($price -gt $maxPrice) { $maxPrice = $price }
                        [void]$chart.Series[0].Points.AddXY([DateTime]$dt, [double]$price)
                    }
                }
                $idx++
            } catch { Write-ChartError "Update-Chart/$Global:SelectedTicker" $_ }
        }

        # Agregasi candle: bila candle dalam rentang tampil terlalu banyak (>120),
        # gabungkan beberapa candle 1 menit jadi candle lebih besar agar bentuknya terbaca
        if ($Global:ChartCandles -and $cBuf.Count -gt 0) {
            $bucket = [Math]::Ceiling($cBuf.Count / 120.0)
            if ($bucket -lt 1) { $bucket = 1 }
            for ($bi = 0; $bi -lt $cBuf.Count; $bi += $bucket) {
                $be = $bi + $bucket - 1
                if ($be -gt $cBuf.Count - 1) { $be = $cBuf.Count - 1 }
                $bO = $cBuf[$bi].O
                $bC = $cBuf[$be].C
                $bH = [double]::MinValue
                $bL = [double]::MaxValue
                for ($bj = $bi; $bj -le $be; $bj++) {
                    if ($cBuf[$bj].H -gt $bH) { $bH = $cBuf[$bj].H }
                    if ($cBuf[$bj].L -lt $bL) { $bL = $cBuf[$bj].L }
                }
                [void]$chart.Series[0].Points.AddXY([DateTime]$cBuf[$bi].Dt, [double]$bH, [double]$bL, [double]$bO, [double]$bC)
            }
        }

        if ($chart.Series[0].Points.Count -gt 0) {
            # mode candle tetap "HH:mm" (candle 1 menit); mode garis pakai detik
            if (-not $Global:ChartCandles) { $chartArea.AxisX.LabelStyle.Format = "HH:mm:ss" }
            
            if ($Global:IsZoomed) {
                $firstPt = $chart.Series[0].Points[0].XValue
                $lastPt = $chart.Series[0].Points[$chart.Series[0].Points.Count - 1].XValue
                $fullRange = $lastPt - $firstPt
                $newRange = $fullRange * $Global:ZoomLevel
                
                $center = ($firstPt + $lastPt) / 2
                $newMin = $center - ($newRange / 2)
                $newMax = $center + ($newRange / 2)
                
                if ($newMin -lt $firstPt) { $newMin = $firstPt }
                if ($newMax -gt $lastPt) { $newMax = $lastPt }

                $chartArea.AxisX.Minimum = $newMin
                $chartArea.AxisX.Maximum = $newMax
                
                $visibleMin = [double]::MaxValue
                $visibleMax = [double]::MinValue
                foreach ($pt in $chart.Series[0].Points) {
                    if ($pt.XValue -ge $newMin -and $pt.XValue -le $newMax) {
                        $yHi = $pt.YValues[0]
                        $yLo = $pt.YValues[0]
                        if ($pt.YValues.Count -gt 1 -and $pt.YValues[1] -lt $yLo) { $yLo = $pt.YValues[1] }
                        if ($yLo -lt $visibleMin) { $visibleMin = $yLo }
                        if ($yHi -gt $visibleMax) { $visibleMax = $yHi }
                    }
                }
                if ($visibleMin -ne [double]::MaxValue -and $visibleMax -ne [double]::MinValue) {
                    $vMargin = ($visibleMax - $visibleMin) * 0.1
                    if ($vMargin -eq 0) { $vMargin = 1.0 }
                    $chartArea.AxisY.Minimum = [Math]::Floor($visibleMin - $vMargin)
                    $chartArea.AxisY.Maximum = [Math]::Ceiling($visibleMax + $vMargin)
                }
            } else {
                $firstPt = $chart.Series[0].Points[0].XValue
                $lastPt = $chart.Series[0].Points[$chart.Series[0].Points.Count - 1].XValue
                $chartArea.AxisX.Minimum = $firstPt
                $chartArea.AxisX.Maximum = $lastPt
                
                if ($minPrice -ne [double]::MaxValue -and $maxPrice -ne [double]::MinValue) {
                    $margin = ($maxPrice - $minPrice) * 0.1
                    if ($margin -eq 0) { $margin = 1.0 }
                    $chartArea.AxisY.Minimum = [Math]::Floor($minPrice - $margin)
                    $chartArea.AxisY.Maximum = [Math]::Ceiling($maxPrice + $margin)
                }
            }
            if ($chartArea.AxisX.Minimum -ge $chartArea.AxisX.Maximum) {
                $centerX = $chart.Series[0].Points[0].XValue
                $chartArea.AxisX.Minimum = $centerX - (1.0 / 1440.0)
                $chartArea.AxisX.Maximum = $centerX + (1.0 / 1440.0)
            }
        }

        $chart.Titles.Clear()
        $title = New-Object System.Windows.Forms.DataVisualization.Charting.Title
        $title.Text = "Grafik $Global:SelectedTicker ($($Global:CurrentTimeframe) Mnt)"
        $title.ForeColor = $ColorText
        $title.Font = New-Object System.Drawing.Font("Segoe UI", 12, [System.Drawing.FontStyle]::Bold)
        [void]$chart.Titles.Add($title)
    }
}

function Do-Buy([int]$qty, [string]$tickerOverride = "") {
    $target = if ($tickerOverride -ne "") { $tickerOverride } else { $Global:SelectedTicker }
    if ($target -eq "") { return $false }
    $stocks = Load-StocksData
    $stock = $stocks | Where-Object { $_.Ticker -eq $target } | Select-Object -First 1
    if (-not $stock) { return $false }
    
    $cost = $stock.Price * $qty
    $isPlayer = $false
    $ipP = $stock.PSObject.Properties['IsPlayer']
    if ($null -ne $ipP -and $ipP.Value) { $isPlayer = $true }
    $fee = 0.0
    if ($isPlayer) { $fee = [Math]::Round($cost * ((Get-Cfg 'Saham_DividenPct' 5.0) / 100.0), 2) }
    $total = $cost + $fee
    if ((Get-PlayerMoney) -ge $total) {
        Add-PlayerMoney (-$total) "BeliSaham" ("$qty lembar $target @ Rp " + (Format-Rupiah $stock.Price $true) + $(if ($fee -gt 0) { " (termasuk fee Rp $fee)" } else { "" }))
        if ($fee -gt 0) { Send-DividendPool $target $fee | Out-Null }
        Send-TradeLog (@{ Ticker = $target; Side = "BELI"; Qty = [double]$qty; Price = [double]$stock.Price; Trader = [string]$Global:ActiveProfileName }) | Out-Null
        if ($null -eq $Global:GameState.PSObject.Properties['Portfolio']) {
            $Global:GameState | Add-Member -MemberType NoteProperty -Name "Portfolio" -Value (New-Object PSObject)
        }
        if ($null -eq $Global:GameState.Portfolio.PSObject.Properties[$target]) {
            $Global:GameState.Portfolio | Add-Member -MemberType NoteProperty -Name $target -Value ([PSCustomObject]@{ Shares = 0; AvgPrice = 0.0 })
        }
        $port = $Global:GameState.Portfolio.$target
        $oldTotal = $port.AvgPrice * $port.Shares
        $port.Shares += $qty
        $port.AvgPrice = ($oldTotal + $cost) / $port.Shares
        
        $buffMult = 1.0; $buffSec = 0
        if ($qty -ge $Global:Config.StockBuyBuff400_Qty) { 
            $buffMult = $Global:Config.StockBuyBuff400_Mult; $buffSec = $Global:Config.StockBuyBuff400_Sec 
        } elseif ($qty -ge $Global:Config.StockBuyBuff200_Qty) { 
            $buffMult = $Global:Config.StockBuyBuff200_Mult; $buffSec = $Global:Config.StockBuyBuff200_Sec 
        } elseif ($qty -ge $Global:Config.StockBuyBuff100_Qty) { 
            $buffMult = $Global:Config.StockBuyBuff100_Mult; $buffSec = $Global:Config.StockBuyBuff100_Sec 
        } elseif ($qty -ge $Global:Config.StockBuyBuff50_Qty) { 
            $buffMult = $Global:Config.StockBuyBuff50_Mult; $buffSec = $Global:Config.StockBuyBuff50_Sec 
        } elseif ($qty -ge $Global:Config.StockBuyBuff10_Qty) { 
            $buffMult = $Global:Config.StockBuyBuff10_Mult; $buffSec = $Global:Config.StockBuyBuff10_Sec 
        }
        
        if ($buffSec -gt 0) {
            if (Get-Command Sync-ClickerTabIncome -ErrorAction SilentlyContinue) {
                Sync-ClickerTabIncome -NowUtc ([DateTime]::UtcNow) -IsMainTabSelected (Test-DashboardMainTabSelected)
            }
            $Global:GameState.Flags | Add-Member -MemberType NoteProperty -Name "StockBuffUntil" -Value ([DateTime]::UtcNow.AddSeconds($buffSec).ToString('o')) -Force
            $Global:GameState.Flags | Add-Member -MemberType NoteProperty -Name "StockBuffMult" -Value $buffMult -Force
            if (Get-Command Sync-ClickerTabIncome -ErrorAction SilentlyContinue) {
                Sync-ClickerTabIncome -NowUtc ([DateTime]::UtcNow) -IsMainTabSelected (Test-DashboardMainTabSelected)
            }
        }
        
        Update-AllUI
        return $true
    }
    return $false
}

function Add-Receipt($id, $status, $message) {
    try {
        $receipts = @()
        $rObj = Read-JsonSafe $Global:ReceiptsPath $null
        if ($null -eq $rObj) {
            if (Test-Path $Global:ReceiptsPath) {
                Write-Host "[WEB BELI][WARN] Gagal baca receipts.json (lanjut dgn daftar baru)" -ForegroundColor Yellow
            }
        } else { $receipts = @($rObj) }
        $cutoffDt = [DateTime]::UtcNow.AddMinutes(-15)
        $kept = @()
        foreach ($r in $receipts) {
            $rId = $r.PSObject.Properties['Id']
            if ($null -ne $rId -and $rId.Value -eq $id) { continue }
            $tVal = $null
            try { $tVal = [DateTime]$r.PSObject.Properties['Time'].Value } catch { }
            if ($null -ne $tVal -and $tVal.ToUniversalTime() -ge $cutoffDt) { $kept += $r }
        }
        $receipts = @($kept)
        $receipts += @{ Id = $id; Status = $status; Message = $message; Time = [DateTime]::UtcNow.ToString('o') }
        if ($receipts.Count -gt 50) { $receipts = @($receipts | Select-Object -Last 50) }
        if (-not (Write-JsonSafe $Global:ReceiptsPath @($receipts) 5)) {
            Write-Host ("[WEB BELI][ERROR] GAGAL menulis kuitansi " + $id + " setelah 10 percobaan") -ForegroundColor Red
        }
        # Fase 3b: cermin kuitansi ke SQLite (silent-fail - JSON tetap sumber kebenaran)
        Mirror-SeReceipts @($receipts)
    } catch {
        Write-Host ("[WEB BELI][ERROR] Add-Receipt exception: " + $_.Exception.Message) -ForegroundColor Red
    }
}

function Get-OrderId($o) {
    if (($null -ne $o.PSObject.Properties['Id']) -and $o.Id) { return [string]$o.Id }
    return ([string]$o.Ticker) + "|" + [string]$o.Qty + "|" + [string]$o.Time
}

function Write-QueueSafe($orders, [switch]$LockHeld) {
    return (Write-JsonSafe $Global:QueuePath @($orders) 5 -LockHeld:$LockHeld)
}

function Enter-QueueLock {
    if ($null -ne (Get-UiJsonLockContext -Path $Global:QueueLockPath)) {
        return [PSCustomObject]@{ Reentrant = $true }
    }
    for ($i = 0; $i -lt 60; $i++) {
        try { return [System.IO.File]::Open($Global:QueueLockPath, [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None) }
        catch { Start-Sleep -Milliseconds 50 }
    }
    return $null
}

function Process-WebQueue {
    param([switch]$SkipSchedule)

    if (-not $SkipSchedule -and (Get-Command Invoke-UiJsonOperation -ErrorAction SilentlyContinue)) {
        $scheduleResult = Invoke-UiJsonOperation -Key 'Dashboard-WebQueue' -LockPaths @($Global:QueueLockPath, "$Global:ReceiptsPath.lock", "$Global:TradesPath.lock", "$Global:DivPoolPath.lock") -Operation { Process-WebQueue -SkipSchedule }
        return $scheduleResult
    }
    if ($Global:ActiveProfileName -eq "" -or $null -eq $Global:GameState) { return }
    $toExecute = @()
    $swWq = [System.Diagnostics.Stopwatch]::StartNew()
    $lockFs = Enter-QueueLock
    if ($swWq.Elapsed.TotalMilliseconds -gt 200) { Log-Perf "WEBQ/LockWait" $swWq.Elapsed.TotalMilliseconds }
    if ($null -eq $lockFs) { Write-Host "[WEB BELI][WARN] Kunci antrian tidak tersedia (tunggu 3 detik habis) - tick ini dilewati" -ForegroundColor Yellow; return }
    try {
        $parsed = Read-JsonSafe $Global:QueuePath $null
        if ($null -eq $parsed) {
            if (Test-Path $Global:QueuePath) { Write-Host "[WEB BELI][WARN] Antrian tidak bisa dibaca (korup tanpa .bak baik) - tick dilewati" -ForegroundColor Yellow }
            return
        }
        $script:collected = @()
        Collect-Orders $parsed
        $orders = @($script:collected)
        if ($orders.Count -eq 0) { return }
        Log-Perf ("WEBQ/Orders x" + $orders.Count) 0

        $stocks = Load-StocksData
        if ($stocks.Count -eq 0) { return }

        $executeIds = @()
        foreach ($o in $orders) {
            if ($o.Action -ne "BUY" -and $o.Action -ne "SELL") { continue }
            $oid = Get-OrderId $o
            if ($Global:ProcessedOrderIds -contains $oid) { continue }
            if ($o.Profile -ieq $Global:ActiveProfileName) {
                $qty = 0
                try { $qty = [int]$o.Qty } catch { $qty = 0 }
                if ($o.Action -eq "SELL") {
                    # JUAL via web: langsung dieksekusi (hasil jual menambah uang,
                    # tidak perlu cek cash). Validasi kepemilikan di Do-WebSell -
                    # bila profil tidak punya saham, order dibatalkan dgn receipt Failed.
                    $executeIds += $oid
                    $toExecute += , @{ o = $o; qty = $qty }
                    continue
                }
                $stock = $stocks | Where-Object { $_.Ticker -eq [string]$o.Ticker } | Select-Object -First 1
                if (-not $stock -or $qty -lt 1 -or $qty -gt 1000) {
                    $Global:ProcessedOrderIds.Add($oid)
                    Add-Receipt $oid "Failed" "Ticker/qty tidak valid"
                    Write-Host "[WEB BELI] Order dibatalkan (ticker/qty tidak valid)" -ForegroundColor Yellow
                    continue
                }
                $cost = $stock.Price * $qty
                if ($Global:GameState.Player.Money -ge $cost) {
                    $executeIds += $oid
                    $toExecute += , @{ o = $o; qty = $qty }
                } elseif (-not ($Global:QueueSeenIds -contains $oid)) {
                    $Global:QueueSeenIds.Add($oid)
                    Add-Receipt $oid "Held" "Uang belum cukup - order ditahan sampai uang cukup"
                    Write-Host ("[WEB BELI] Uang belum cukup untuk {0} x{1}. Order ditahan." -f $o.Ticker, $qty) -ForegroundColor Yellow
                }
            }
            elseif (-not ($Global:QueueSeenIds -contains $oid)) {
                $Global:QueueSeenIds.Add($oid)
                Write-Host ("[WEB BELI] Order untuk profil '{0}' menunggu (GUI ini: '{1}')" -f $o.Profile, $Global:ActiveProfileName) -ForegroundColor DarkGray
            }
        }

        if ($executeIds.Count -gt 0 -or $Global:ProcessedOrderIds.Count -gt 0) {
            $remaining = @($orders | Where-Object { -not ($Global:ProcessedOrderIds -contains (Get-OrderId $_)) })
            $queueWritten = Write-QueueSafe $remaining -LockHeld
            if (-not $queueWritten) { return }
            $remainingIds = @($remaining | ForEach-Object { Get-OrderId $_ })
            $processedToKeep = @($Global:ProcessedOrderIds | Where-Object { $remainingIds -contains $_ })
            $Global:ProcessedOrderIds.Clear()
            foreach ($processedId in $processedToKeep) { $Global:ProcessedOrderIds.Add($processedId) }
            if ($remaining.Count -eq 0) { $Global:QueueSeenIds.Clear() }
        }
    } catch { Write-Host ("[WEB BELI][ERROR] Process-WebQueue: " + $_.Exception.Message) -ForegroundColor Red }
    finally { if ($lockFs -is [System.IO.FileStream]) { try { $lockFs.Close() } catch {} } }

    foreach ($x in $toExecute) {
        $o = $x.o
        $oid = Get-OrderId $o
        if ($o.Action -eq "SELL") {
            $resSell = Do-WebSell ([string]$o.Ticker) ([int]$x.qty)
            if ($resSell -eq "OK") {
                $Global:ProcessedOrderIds.Add($oid)
                Add-Receipt $oid "Executed" "Jual tercatat di dashboard"
                $qtyTxt = "$($x.qty)"
                if ($x.qty -lt 1) { $qtyTxt = "SEMUA" }
                Write-Host ("[WEB JUAL] Profil '{0}' menjual {1} lembar {2} (order {3})" -f $Global:ActiveProfileName, $qtyTxt, $o.Ticker, $oid.Substring(0, 8)) -ForegroundColor Green
            } else {
                $Global:ProcessedOrderIds.Add($oid)
                Add-Receipt $oid "Failed" $resSell
                Write-Host ("[WEB JUAL] Order jual {0} dibatalkan: {1}" -f $o.Ticker, $resSell) -ForegroundColor Yellow
            }
            continue
        }
        if (Do-Buy $x.qty $o.Ticker) {
            $Global:ProcessedOrderIds.Add($oid)
            Add-Receipt $oid "Executed" "Beli tercatat di dashboard"
            Write-Host ("[WEB BELI] Profil '{0}' membeli {1} lembar {2} (order {3})" -f $Global:ActiveProfileName, $x.qty, $o.Ticker, $oid.Substring(0, 8)) -ForegroundColor Green
        } else {
            Add-Receipt $oid "Held" "GUI menunda eksekusi (harga/uang berubah) - order tetap ditahan"
            Write-Host ("[WEB BELI][WARN] Eksekusi tertunda utk {0} x{1} - order tetap di antrian" -f $o.Ticker, $x.qty) -ForegroundColor Yellow
        }
    }

    if ($Global:ProcessedOrderIds.Count -gt 0) {
        $lockFs3 = Enter-QueueLock
        if ($null -ne $lockFs3) {
            try {
                $q = Read-JsonSafe $Global:QueuePath $null
                if ($null -ne $q) {
                    $q = @($q)
                    $remaining = @($q | Where-Object { -not ($Global:ProcessedOrderIds -contains (Get-OrderId $_)) })
                    if (Write-QueueSafe $remaining -LockHeld) {
                        $remainingIds = @($remaining | ForEach-Object { Get-OrderId $_ })
                        $processedToKeep = @($Global:ProcessedOrderIds | Where-Object { $remainingIds -contains $_ })
                        $Global:ProcessedOrderIds.Clear()
                        foreach ($processedId in $processedToKeep) { $Global:ProcessedOrderIds.Add($processedId) }
                        if ($remaining.Count -eq 0) { $Global:QueueSeenIds.Clear() }
                    }
                }
            } catch { Write-Host ("[WEB BELI][ERROR] Gagal membersihkan antrian: " + $_.Exception.Message) -ForegroundColor Red } finally { if ($lockFs3 -is [System.IO.FileStream]) { try { $lockFs3.Close() } catch {} } }
        }
    }
}

function Collect-Orders($node) {
    if ($node -is [System.Array]) { foreach ($i in $node) { Collect-Orders $i }; return }
    if ($node -is [System.Management.Automation.PSCustomObject]) {
        if ($null -ne $node.PSObject.Properties['Ticker']) { $script:collected += , $node; return }
        foreach ($p in $node.PSObject.Properties) { Collect-Orders $p.Value }
    }
}

function Do-Sell($qty) {
    if ($Global:SelectedTicker -eq "") { return }
    $stocks = Load-StocksData
    $stock = $stocks | Where-Object { $_.Ticker -eq $Global:SelectedTicker } | Select-Object -First 1
    if (-not $stock) { return }
    
    $port = $Global:GameState.Portfolio.$($Global:SelectedTicker)
    if ($null -eq $port) { return }
    
    if ($qty -eq -1) { $qty = [Math]::Floor($port.Shares / 2) }
    if ($qty -eq 0) { $qty = $port.Shares }
    
    if ($port.Shares -lt $qty) { $qty = $port.Shares }
    
    if ($qty -gt 0) {
        $earn = $stock.Price * $qty
        Add-PlayerMoney $earn "JualSaham" ("$qty lembar $($Global:SelectedTicker) @ Rp $([Math]::Round($stock.Price, 2))")
        Send-TradeLog (@{ Ticker = $Global:SelectedTicker; Side = "JUAL"; Qty = [double]$qty; Price = [double]$stock.Price; Trader = [string]$Global:ActiveProfileName }) | Out-Null
        $port.Shares -= $qty
        if ($port.Shares -eq 0) { $port.AvgPrice = 0 }
        Update-AllUI
    }
}

function Do-WebSell($ticker, $qtyReq) {
    # Jual saham utk order dari web (/api/sell). Return "OK" atau pesan alasan gagal.
    try {
        $stocks = Load-StocksData
        $stock = $stocks | Where-Object { $_.Ticker -eq [string]$ticker } | Select-Object -First 1
        if (-not $stock) { return "Ticker tidak valid" }

        $port = $null
        if ($null -ne $Global:GameState) {
            $pfObj = $null
            $pfProp = $Global:GameState.PSObject.Properties['Portfolio']
            if ($null -ne $pfProp) { $pfObj = $pfProp.Value }
            elseif ($Global:GameState -is [System.Collections.IDictionary] -and $Global:GameState.Contains("Portfolio")) { $pfObj = $Global:GameState["Portfolio"] }
            if ($null -ne $pfObj) {
                if ($pfObj -is [System.Collections.IDictionary]) {
                    if ($pfObj.Contains($ticker)) { $port = $pfObj[$ticker] }
                } else {
                    $pp = $pfObj.PSObject.Properties[$ticker]
                    if ($null -ne $pp) { $port = $pp.Value }
                }
            }
        }
        if ($null -eq $port) { return "Tidak punya saham $ticker" }
        $owned = 0
        try { $owned = [int]$port.Shares } catch { $owned = 0 }
        if ($owned -lt 1) { return "Tidak punya saham $ticker" }

        $qty = [int]$qtyReq
        if ($qty -lt 1 -or $qty -gt $owned) { $qty = $owned }   # -1 / lebih -> jual semua
        if ($qty -lt 1) { return "Jumlah jual tidak valid" }

        $earn = [double]$stock.Price * $qty
        Add-PlayerMoney $earn "JualSaham" ("WEB JUAL $qty lembar $ticker @ Rp " + [Math]::Round($stock.Price, 2))
        Send-TradeLog (@{ Ticker = [string]$ticker; Side = "JUAL"; Qty = [double]$qty; Price = [double]$stock.Price; Trader = [string]$Global:ActiveProfileName }) | Out-Null
        $port.Shares = [double]$port.Shares - $qty
        if ([double]$port.Shares -le 0) { $port.Shares = 0; $port.AvgPrice = 0 }
        Update-AllUI
        return "OK"
    } catch {
        Write-Host ("[WEB JUAL][ERROR] Do-WebSell: " + $_.Exception.Message) -ForegroundColor Red
        return "Error internal dashboard"
    }
}

function Do-SellGlobal() {
    $totalEarn = 0
    $stocks = Load-StocksData
    if ($null -ne $Global:GameState.PSObject.Properties['Portfolio']) {
        foreach ($ticker in @($Global:GameState.Portfolio.PSObject.Properties | ForEach-Object { $_.Name })) {
            $port = $Global:GameState.Portfolio.$ticker
            if ($port.Shares -gt 0) {
                $s = $stocks | Where-Object { $_.Ticker -eq $ticker } | Select-Object -First 1
                if ($s) {
                    $earn = $s.Price * $port.Shares
                    Add-PlayerMoney $earn "JualSaham" ("JUAL SEMUA $([int]$port.Shares) lembar $ticker")
                    Send-TradeLog (@{ Ticker = [string]$ticker; Side = "JUAL"; Qty = [double]$port.Shares; Price = [double]$s.Price; Trader = [string]$Global:ActiveProfileName }) | Out-Null
                    $totalEarn += $earn
                    $port.Shares = 0; $port.AvgPrice = 0
                }
            }
        }
    }
    Update-AllUI
    [System.Windows.Forms.MessageBox]::Show("Semua saham berhasil dijual. Total didapat: Rp " + ("{0:N2}" -f $totalEarn))
}

function Show-IpoDialog {
    $form = New-Object System.Windows.Forms.Form
    $form.Text = "IPO Perusahaan"
    $form.ClientSize = New-Object System.Drawing.Size(340, 270)
    $form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $form.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $form.MaximizeBox = $false

    $lblNama = New-Object System.Windows.Forms.Label
    $lblNama.Text = "Nama perusahaan:"
    $lblNama.Location = New-Object System.Drawing.Point(15, 15)
    $lblNama.AutoSize = $true
    $form.Controls.Add($lblNama)
    $txtNama = New-Object System.Windows.Forms.TextBox
    $txtNama.Location = New-Object System.Drawing.Point(15, 35)
    $txtNama.Width = 310
    $form.Controls.Add($txtNama)

    $lblTicker = New-Object System.Windows.Forms.Label
    $lblTicker.Text = "Ticker (3-6 huruf/angka):"
    $lblTicker.Location = New-Object System.Drawing.Point(15, 65)
    $lblTicker.AutoSize = $true
    $form.Controls.Add($lblTicker)
    $txtTicker = New-Object System.Windows.Forms.TextBox
    $txtTicker.Location = New-Object System.Drawing.Point(15, 85)
    $txtTicker.Width = 310
    $form.Controls.Add($txtTicker)

    $lblLembar = New-Object System.Windows.Forms.Label
    $lblLembar.Text = "Jumlah lembar (100-100000):"
    $lblLembar.Location = New-Object System.Drawing.Point(15, 115)
    $lblLembar.AutoSize = $true
    $form.Controls.Add($lblLembar)
    $txtLembar = New-Object System.Windows.Forms.TextBox
    $txtLembar.Location = New-Object System.Drawing.Point(15, 135)
    $txtLembar.Width = 310
    $txtLembar.Text = "1000"
    $form.Controls.Add($txtLembar)

    $lblHarga = New-Object System.Windows.Forms.Label
    $lblHarga.Text = "Harga papan per lembar (Rp):"
    $lblHarga.Location = New-Object System.Drawing.Point(15, 165)
    $lblHarga.AutoSize = $true
    $form.Controls.Add($lblHarga)
    $txtHarga = New-Object System.Windows.Forms.TextBox
    $txtHarga.Location = New-Object System.Drawing.Point(15, 185)
    $txtHarga.Width = 310
    $form.Controls.Add($txtHarga)

    $btnOk = New-Object System.Windows.Forms.Button
    $btnOk.Text = "Daftarkan"
    $btnOk.Size = New-Object System.Drawing.Size(110, 30)
    $btnOk.Location = New-Object System.Drawing.Point(15, 222)
    $form.Controls.Add($btnOk)
    $btnBatal = New-Object System.Windows.Forms.Button
    $btnBatal.Text = "Batal"
    $btnBatal.Size = New-Object System.Drawing.Size(110, 30)
    $btnBatal.Location = New-Object System.Drawing.Point(140, 222)
    $form.Controls.Add($btnBatal)

    $btnOk.Add_Click({
        $nama = $txtNama.Text.Trim()
        $tk = ($txtTicker.Text.ToUpper()) -replace '[^A-Z0-9]', ''
        $lembar = 0
        try { $lembar = [int]$txtLembar.Text.Trim() } catch { $lembar = 0 }
        $harga = 0.0
        try { $harga = [double]$txtHarga.Text.Trim() } catch { $harga = 0.0 }
        if ($nama -eq "") { [System.Windows.Forms.MessageBox]::Show("Nama perusahaan wajib diisi."); return }
        if ($tk.Length -lt 3 -or $tk.Length -gt 6) { [System.Windows.Forms.MessageBox]::Show("Ticker harus 3-6 huruf/angka."); return }
        if ($lembar -lt 100 -or $lembar -gt 100000) { [System.Windows.Forms.MessageBox]::Show("Lembar harus 100-100000."); return }
        if ($harga -le 0) { [System.Windows.Forms.MessageBox]::Show("Harga papan harus lebih dari 0."); return }
        $txtTicker.Text = $tk
        $form.DialogResult = [System.Windows.Forms.DialogResult]::OK
        $form.Close()
    })
    $btnBatal.Add_Click({ $form.DialogResult = [System.Windows.Forms.DialogResult]::Cancel; $form.Close() })

    $Global:UIDialogOpen = $true
    try { $result = $form.ShowDialog() } finally { $Global:UIDialogOpen = $false }
    if ($result -ne [System.Windows.Forms.DialogResult]::OK) { return $null }
    $lembar = 0
    try { $lembar = [int]$txtLembar.Text.Trim() } catch { $lembar = 0 }
    $harga = 0.0
    try { $harga = [double]$txtHarga.Text.Trim() } catch { $harga = 0.0 }
    return @{ Name = [string]$txtNama.Text.Trim(); Ticker = [string]$txtTicker.Text; Shares = $lembar; Harga = $harga }
}

function Start-IpoDialog {
    if ($null -eq $Global:GameState) { return }
    $prof = [string]$Global:ActiveProfileName
    if ($prof -eq "") { return }
    $companies = @(Get-Companies)
    foreach ($c in $companies) {
        $op = $c.PSObject.Properties['Owner']
        if ($null -ne $op -and [string]$op.Value -ieq $prof) {
            [System.Windows.Forms.MessageBox]::Show(("Profil ini sudah punya perusahaan terdaftar ({0}). Hanya 1 IPO per profil." -f ([string]$c.Ticker)))
            return
        }
    }
    $ipo = Show-IpoDialog
    if ($null -eq $ipo) { return }
    $tk = ([string]$ipo.Ticker).ToUpper()
    $dup = $false
    foreach ($c in $companies) { if ([string]$c.Ticker -eq $tk) { $dup = $true; break } }
    if (-not $dup) {
        foreach ($st in (Load-StocksData)) { if ([string]$st.Ticker -eq $tk) { $dup = $true; break } }
    }
    if ($dup) { [System.Windows.Forms.MessageBox]::Show("Ticker sudah dipakai saham lain. Pilih ticker lain."); return }
    if (Send-IpoRequest (@{ Profile = $prof; Ticker = $tk; Name = [string]$ipo.Name; Shares = [double]$ipo.Shares; Harga = [double]$ipo.Harga })) {
        [System.Windows.Forms.MessageBox]::Show(("Permintaan IPO {0} dikirim - MarketEngine memprosesnya dalam beberapa detik; saham muncul di daftar setelah itu." -f $tk))
    } else {
        [System.Windows.Forms.MessageBox]::Show("Gagal menulis antrian permintaan (ipo_requests.json). Coba lagi.")
    }
}

function Process-DividendPayout {
    param([switch]$SkipSchedule)

    if (-not $SkipSchedule -and (Get-Command Invoke-UiJsonOperation -ErrorAction SilentlyContinue)) {
        $scheduleResult = Invoke-UiJsonOperation -Key 'Dashboard-DividendPayout' -LockPaths @("$Global:DivPayoutsPath.lock") -Operation { Process-DividendPayout -SkipSchedule }
        return $scheduleResult
    }
    if ($Global:ActiveProfileName -eq "" -or $null -eq $Global:GameState) { return }
    try {
        $ok = Invoke-WithFileLock -Path "$Global:DivPayoutsPath.lock" -TimeoutMs 2000 -ScriptBlock {
            $fresh = @(Get-DividendPayouts)
            $changed = $false
            foreach ($p in $fresh) {
                $stP = $p.PSObject.Properties['Status']
                if ($null -eq $stP -or [string]$stP.Value -ne "Menunggu") { continue }
                $oP = $p.PSObject.Properties['Owner']
                if ($null -eq $oP -or [string]$oP.Value -ine $Global:ActiveProfileName) { continue }
                $nom = 0.0
                $nP = $p.PSObject.Properties['Nominal']
                if ($null -ne $nP) { try { $nom = [double]$nP.Value } catch { $nom = 0.0 } }
                $tk = ""
                $tP = $p.PSObject.Properties['Ticker']
                if ($null -ne $tP) { $tk = [string]$tP.Value }
                $jenis = ""
                $jP = $p.PSObject.Properties['Jenis']
                if ($null -ne $jP) { $jenis = [string]$jP.Value }
                if ($jenis -eq "Delist") {
                    # kompensasi delisting: bayar di harga terakhir + hapus lembar dari portfolio
                    Add-PlayerMoney $nom "Delisting" ("kompensasi delisting saham " + $tk)
                    try {
                        if ($null -ne $Global:GameState.PSObject.Properties['Portfolio']) {
                            $ppD = $Global:GameState.Portfolio.PSObject.Properties[$tk]
                            if ($null -ne $ppD) { $Global:GameState.Portfolio.PSObject.Properties.Remove($tk) }
                        }
                    } catch { }
                    Write-Host ("[SAHAM] Kompensasi delisting Rp {0:N0} dari {1} masuk ke profil {2}" -f $nom, $tk, $Global:ActiveProfileName) -ForegroundColor Green
                } else {
                    Add-PlayerMoney $nom "Dividen" ("payout dividen saham")
                    Add-WorkStat 'DividenIncome' $nom
                    Write-Host ("[SAHAM] Dividen Rp {0:N0} dari {1} masuk ke profil {2}" -f $nom, $tk, $Global:ActiveProfileName) -ForegroundColor Green
                }
                $p | Add-Member -MemberType NoteProperty -Name Status -Value "Lunas" -Force
                $changed = $true
            }
            if ($changed) {
                $saved = Save-DividendPayouts $fresh -LockHeld
                if ($saved) { Mirror-SeDivPayouts $fresh }
                return $saved
            }
            return $true
        }
        if ($ok) { Update-AllUI }
    } catch {
        Write-Host ("[SAHAM][ERROR] Proses dividen: " + $_.Exception.Message) -ForegroundColor Red
    }
}

# --- EVENT HANDLERS ---
# Beli Naik: loading -> pindai saham naik terus N dtk -> menu pilih qty 1~400
$btnBuyMomentum.Add_Click({
    try {
        Show-StockMenuLoading { $null = Get-MomentumStocks $true }
        $list = @(Get-MomentumStocks $true)
        if ($list.Count -eq 0) {
            [System.Windows.Forms.MessageBox]::Show(("Tidak ada saham yang naik terus-menerus {0} detik terakhir." -f [int](Get-Cfg 'Saham_MomentumDetik' 30.0)))
            return
        }
        $hdrM = $Global:menuBuyMomentum.Items[0]
        try { $hdrM.Text = ("Naik {0} dtk: {1}" -f [int](Get-Cfg 'Saham_MomentumDetik' 30.0), (($list | ForEach-Object { [string]$_.Ticker }) -join ", ")) } catch { }
        $Global:menuBuyMomentum.Show([System.Windows.Forms.Cursor]::Position)
    } catch { }
})
# Jual Turun: loading -> konfirmasi -> jual semua lembar saham yang turun terus N dtk
$btnSellMomentum.Add_Click({
    try { Show-StockMenuLoading { $null = Get-MomentumStocks $false } } catch { }
    Sell-MomentumAll
})
$btnSellAll.Add_Click({ Do-SellGlobal })

$dgvStocks.Add_SelectionChanged({ Update-Chart })

# --- TIMER ---
$script:ClickerPendingGain = 0.0
$script:ClickerPendingSeconds = 0.0
function Flush-ClickerPendingGain {
    if ($null -eq $Global:GameState) { return }
    $pendingGain = [double]$script:ClickerPendingGain
    $script:ClickerPendingGain = 0.0
    $script:ClickerPendingSeconds = 0.0
    if ($pendingGain -ne 0) {
        $Global:GameState.Player.Money += $pendingGain
        try { Add-LedgerBuffered "AutoKlik" $pendingGain "agregat per menit" } catch { }
    }
}
function Test-DashboardMainTabSelected {
    if ($null -eq $tabControl -or $null -eq $tabMain) { return $false }
    return ($tabControl.SelectedTab -eq $tabMain)
}

function Add-ClickerPendingInterval {
    param(
        [DateTime]$StartUtc,
        [DateTime]$EndUtc,
        [PSCustomObject]$Snapshot
    )

    if ($null -eq $Snapshot) { return }
    $seconds = ($EndUtc - $StartUtc).TotalSeconds
    if ($seconds -le 0) { return }
    $gain = Get-ClickerIntervalGain -AutoRate $Snapshot.AutoRate -StartUtc $StartUtc -EndUtc $EndUtc -BuffUntilUtc $Snapshot.BuffUntilUtc -BuffMultiplier $Snapshot.BuffMultiplier
    $script:ClickerPendingGain = [double]$script:ClickerPendingGain + [double]$gain
    $script:ClickerPendingSeconds = [double]$script:ClickerPendingSeconds + $seconds
}

function Add-ClickerAwayInterval {
    param(
        [DateTime]$StartUtc,
        [DateTime]$EndUtc,
        [PSCustomObject]$Snapshot
    )

    if ($null -eq $Snapshot) { return }
    $seconds = ($EndUtc - $StartUtc).TotalSeconds
    if ($seconds -le 0) { return }
    $gain = Get-ClickerIntervalGain -AutoRate $Snapshot.AutoRate -StartUtc $StartUtc -EndUtc $EndUtc -BuffUntilUtc $Snapshot.BuffUntilUtc -BuffMultiplier $Snapshot.BuffMultiplier
    $script:ClickerAwayBankedGain = [double]$script:ClickerAwayBankedGain + [double]$gain
}

function Sync-ClickerTabIncome {
    param(
        [DateTime]$NowUtc = [DateTime]::UtcNow,
        [bool]$IsMainTabSelected,
        [switch]$Finalize,
        [switch]$CreditBanked
    )

    if ($script:ClickerTabSyncBusy -or $script:ClickerIncomeClosed) { return }
    if ($null -eq $Global:GameState) { return }
    $script:ClickerTabSyncBusy = $true
    try {
        if (-not $script:ClickerIncomeInitialized) {
            $initialSnapshot = Get-ClickerIncomeSnapshot -GameState $Global:GameState -NowUtc $NowUtc
            if ($null -eq $script:ClickerPendingGain) { $script:ClickerPendingGain = 0.0 }
            if ($null -eq $script:ClickerPendingSeconds) { $script:ClickerPendingSeconds = 0.0 }
            $script:ClickerIncomeInitialized = $true
            $script:ClickerMainTabActive = $IsMainTabSelected
            $script:ClickerLastIncomeUtc = $NowUtc
            $script:ClickerActiveSnapshot = $initialSnapshot
            $script:ClickerAwayStartedUtc = $null
            $script:ClickerAwaySnapshot = $null
            $script:ClickerAwayBankedGain = 0.0
            if (-not $IsMainTabSelected -and -not $Finalize) {
                $script:ClickerAwayStartedUtc = $NowUtc
                $script:ClickerAwaySnapshot = $initialSnapshot
            }
            if ($Finalize) {
                Flush-ClickerPendingGain
                $script:ClickerIncomeClosed = $true
            }
            return
        }

        if ($NowUtc -lt $script:ClickerLastIncomeUtc) { $NowUtc = $script:ClickerLastIncomeUtc }
        if ($script:ClickerMainTabActive) {
            Add-ClickerPendingInterval -StartUtc $script:ClickerLastIncomeUtc -EndUtc $NowUtc -Snapshot $script:ClickerActiveSnapshot
            $script:ClickerLastIncomeUtc = $NowUtc
            $currentSnapshot = Get-ClickerIncomeSnapshot -GameState $Global:GameState -NowUtc $NowUtc
            if (-not $IsMainTabSelected) {
                Flush-ClickerPendingGain
                $script:ClickerMainTabActive = $false
                $script:ClickerAwayBankedGain = 0.0
                if (-not $Finalize) {
                    $script:ClickerAwayStartedUtc = $NowUtc
                    $script:ClickerAwaySnapshot = $currentSnapshot
                } else {
                    $script:ClickerAwayStartedUtc = $null
                    $script:ClickerAwaySnapshot = $null
                }
            } else {
                $script:ClickerActiveSnapshot = $currentSnapshot
            }
        } else {
            if ($null -ne $script:ClickerAwayStartedUtc -and $null -ne $script:ClickerAwaySnapshot) {
                Add-ClickerAwayInterval -StartUtc $script:ClickerAwayStartedUtc -EndUtc $NowUtc -Snapshot $script:ClickerAwaySnapshot
                $script:ClickerAwayStartedUtc = $NowUtc
                $script:ClickerAwaySnapshot = Get-ClickerIncomeSnapshot -GameState $Global:GameState -NowUtc $NowUtc
                $script:ClickerLastIncomeUtc = $NowUtc
            }
            if ($IsMainTabSelected -or $Finalize) {
                $script:ClickerPendingGain = [double]$script:ClickerPendingGain + [double]$script:ClickerAwayBankedGain
                $script:ClickerAwayBankedGain = 0.0
                $script:ClickerAwayStartedUtc = $null
                $script:ClickerAwaySnapshot = $null
                Flush-ClickerPendingGain
                if ($IsMainTabSelected -and -not $Finalize) {
                    $script:ClickerMainTabActive = $true
                    $script:ClickerLastIncomeUtc = $NowUtc
                    $script:ClickerActiveSnapshot = Get-ClickerIncomeSnapshot -GameState $Global:GameState -NowUtc $NowUtc
                }
            } elseif ($CreditBanked) {
                # Crash-proof: saat save (termasuk autosave tiap slow tick) income
                # yang dibank selama di tab lain dikredit ke Money + ledger, lalu
                # akumulasi away lanjut dari titik ini - save selalu memuat semua income.
                $script:ClickerPendingGain = [double]$script:ClickerPendingGain + [double]$script:ClickerAwayBankedGain
                $script:ClickerAwayBankedGain = 0.0
                $script:ClickerAwayStartedUtc = $NowUtc
                $script:ClickerAwaySnapshot = Get-ClickerIncomeSnapshot -GameState $Global:GameState -NowUtc $NowUtc
                Flush-ClickerPendingGain
            }
        }
        if ($Finalize) {
            Flush-ClickerPendingGain
            $script:ClickerIncomeClosed = $true
        }
    } finally {
        $script:ClickerTabSyncBusy = $false
    }
}

function Test-DashboardSlowTick {
    param([DateTime]$NowUtc = [DateTime]::UtcNow)

    if ($NowUtc -lt $script:DashboardLastTickUtc) { return $false }
    $elapsed = ($NowUtc - $script:DashboardLastTickUtc).TotalSeconds
    $script:DashboardLastTickUtc = $NowUtc
    $script:DashboardSlowTickElapsed += $elapsed
    $doSlowTick = ($script:DashboardSlowTickElapsed -ge 5.0)
    if ($doSlowTick) { $script:DashboardSlowTickElapsed = 0.0 }
    return $doSlowTick
}

# --- TAB LOG (monitor event non-blocking) ---
# Menampung alert otomatis (STOP LOSS, PENDING BUY, dst) sebagai baris log -
# tidak memblokir UI seperti MessageBox modal.
$tabLog = New-Object System.Windows.Forms.TabPage
$tabLog.Text = "Log"
$tabLog.BackColor = $ColorBg
$script:txtGameLog = New-Object System.Windows.Forms.TextBox
$script:txtGameLog.Multiline = $true
$script:txtGameLog.ReadOnly = $true
$script:txtGameLog.ScrollBars = [System.Windows.Forms.ScrollBars]::Both
$script:txtGameLog.WordWrap = $false
$script:txtGameLog.Font = New-Object System.Drawing.Font("Consolas", 9)
$script:txtGameLog.BackColor = [System.Drawing.Color]::FromArgb(15, 15, 18)
$script:txtGameLog.ForeColor = $ColorText
$script:txtGameLog.Dock = [System.Windows.Forms.DockStyle]::Fill
$tabLog.Controls.Add($script:txtGameLog)
$tabControl.TabPages.Add($tabLog)

# ===== PAPAN SAHAM (leaderboard kategori, on-demand) =====
function New-PapanListView($parent, [string[]]$cols, [int[]]$widths) {
    $lv = New-Object System.Windows.Forms.ListView
    $lv.View = [System.Windows.Forms.View]::Details
    $lv.FullRowSelect = $true
    $lv.GridLines = $true
    $lv.Dock = [System.Windows.Forms.DockStyle]::Fill
    for ($i = 0; $i -lt $cols.Count; $i++) { [void]$lv.Columns.Add($cols[$i], $widths[$i]) }
    $parent.Controls.Add($lv)
    return $lv
}

function Add-PapanRow($lv, [string[]]$values, $foreColor) {
    $item = New-Object System.Windows.Forms.ListViewItem($values[0])
    for ($i = 1; $i -lt $values.Count; $i++) { [void]$item.SubItems.Add($values[$i]) }
    if ($null -ne $foreColor) { $item.ForeColor = $foreColor }
    [void]$lv.Items.Add($item)
}

function Get-PapanTrades([int]$WindowSec) {
    # Agregat transaksi per ticker. Filter waktu memakai Sec (unix detik, numerik
    # dan tidak tergantung format string waktu).
    try {
        $db = Get-GameDb
        if ($null -eq $db) { return @() }
        $sql = "SELECT Ticker, SUM(CASE WHEN Side='BELI' THEN Qty ELSE 0 END) AS BeliQty, SUM(CASE WHEN Side='JUAL' THEN Qty ELSE 0 END) AS JualQty, COUNT(*) AS Transaksi FROM trades"
        $params = @{}
        if ($WindowSec -gt 0) { $sql += " WHERE Sec >= @cut"; $params.cut = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() - $WindowSec }
        $sql += " GROUP BY Ticker"
        return @(Invoke-DbQuery -Connection $db -Sql $sql -Params $params)
    } catch { return @() }
}

function Get-PapanStabil([string]$CutLocalIso) {
    # Volatilitas per ticker dari candle: range (MaxH-MinL) thd rata-rata close.
    try {
        $db = Get-GameDb
        if ($null -eq $db) { return @() }
        $sql = "SELECT Ticker, MAX(H) AS MaxH, MIN(L) AS MinL, AVG(C) AS AvgC, COUNT(*) AS N FROM stock_history"
        $params = @{}
        if (-not [string]::IsNullOrWhiteSpace($CutLocalIso)) { $sql += " WHERE TimeIso >= @cut"; $params.cut = $CutLocalIso }
        $sql += " GROUP BY Ticker"
        return @(Invoke-DbQuery -Connection $db -Sql $sql -Params $params)
    } catch { return @() }
}

function Get-PapanTrenRow([string]$Ticker, [string]$ListedLocalIso) {
    # Hitung komposisi candle naik/turun sejak pendaftaran untuk SATU ticker.
    # ListedLocalIso dikonversi ke format lokal agar bisa dibandingkan dengan TimeIso.
    try {
        $db = Get-GameDb
        if ($null -eq $db) { return $null }
        $cmd = $db.CreateCommand()
        $cmd.CommandText = "SELECT COUNT(*) AS N, SUM(CASE WHEN C>O THEN 1 ELSE 0 END) AS UpN, SUM(CASE WHEN C<O THEN 1 ELSE 0 END) AS DownN FROM stock_history WHERE Ticker = @t AND TimeIso >= @listed;"
        $cmd.CommandTimeout = 10
        $null = $cmd.Parameters.AddWithValue("@t", [string]$Ticker)
        $null = $cmd.Parameters.AddWithValue("@listed", $ListedLocalIso)
        $reader = $cmd.ExecuteReader()
        try {
            if (-not $reader.Read()) { return $null }
            return @{ N = [int]$reader.GetValue(0); UpN = [int]$reader.GetValue(1); DownN = [int]$reader.GetValue(2) }
        } finally { $reader.Dispose() }
    } catch { return $null }
    finally { if ($null -ne $cmd) { try { $cmd.Dispose() } catch { } } }
}

function Update-PapanData {
    $papanSection = "init"
    try {
        $windowText = [string]$cboPapanWindow.SelectedItem
        $windowSec = 0
        if ($windowText -eq '1 jam') { $windowSec = 3600 }
        elseif ($windowText -eq '24 jam') { $windowSec = 86400 }
        $cutLocal = ""
        if ($windowSec -gt 0) { $cutLocal = [DateTime]::Now.AddSeconds(-1.0 * $windowSec).ToString("o") }

        $papanSection = "data"
        $stocks = @(Load-StocksData)
        $companies = @(Get-CompaniesDB)
        $trades = @(Get-PapanTrades $windowSec)
        $lv = $script:PapanLists

        $papanSection = "transaksi"
        # --- Paling dibeli / paling sepi (berbasis transaksi, mengikuti window) ---
        $lv.Dibeli.Items.Clear()
        $rank = 0
        foreach ($t in @($trades | Where-Object { [double]$_.BeliQty -gt 0 } | Sort-Object { [double]$_.BeliQty } -Descending | Select-Object -First 10)) {
            $rank++
            Add-PapanRow $lv.Dibeli ([string[]]@([string]$rank, [string]$t.Ticker, ([int][double]$t.BeliQty).ToString(), ([int][double]$t.JualQty).ToString(), [string][int]$t.Transaksi)) $null
        }
        $lv.Sepi.Items.Clear()
        $rank = 0
        foreach ($t in @($trades | Where-Object { [int]$t.Transaksi -gt 0 } | Sort-Object { [int]$_.Transaksi } | Select-Object -First 10)) {
            $rank++
            Add-PapanRow $lv.Sepi ([string[]]@([string]$rank, [string]$t.Ticker, [string][int]$t.Transaksi, ([int][double]$t.BeliQty).ToString(), ([int][double]$t.JualQty).ToString())) $null
        }

        $papanSection = "kuat/lemah"
        # --- Kuat / lemah: level harga (kini) & performansi sejak pendaftaran ---
        $perfRows = @()
        foreach ($c in $companies) {
            $hp = 0.0
            try { $hp = [double]$c.HargaPapan } catch { }
            if ($hp -le 0) { continue }
            $st = $stocks | Where-Object { [string]$_.Ticker -eq [string]$c.Ticker } | Select-Object -First 1
            if (-not $st) { continue }
            $perfRows += [PSCustomObject]@{ Ticker = [string]$c.Ticker; Perf = (([double]$st.Price - $hp) / $hp) * 100.0; HargaPapan = $hp; HargaKini = [double]$st.Price }
        }
        $hargaTop = @($stocks | Where-Object { [double]$_.Price -gt 0 } | Sort-Object { [double]$_.Price } -Descending | Select-Object -First 10)
        $hargaBottom = @($stocks | Where-Object { [double]$_.Price -gt 0 } | Sort-Object { [double]$_.Price } | Select-Object -First 10)
        $perfTop = @($perfRows | Sort-Object Perf -Descending | Select-Object -First 10)
        $perfBottom = @($perfRows | Sort-Object Perf | Select-Object -First 10)
        $perfOf = { param($tk) $r = $perfRows | Where-Object { $_.Ticker -eq $tk } | Select-Object -First 1; if ($null -ne $r) { [string][Math]::Round([double]$r.Perf, 2) } else { "-" } }

        $lv.Kuat.Items.Clear()
        $rank = 0
        foreach ($s in $hargaTop) { $rank++; Add-PapanRow $lv.Kuat ([string[]]@('Harga', [string]$rank, [string]$s.Ticker, (Format-Rupiah ([double]$s.Price)), (& $perfOf $s.Ticker))) $ColorSuccess }
        $rank = 0
        foreach ($p in $perfTop) { $rank++; Add-PapanRow $lv.Kuat ([string[]]@('Performansi', [string]$rank, $p.Ticker, (Format-Rupiah $p.HargaKini), ([string][Math]::Round([double]$p.Perf, 2) + '%'))) $ColorSuccess }
        $lv.Lemah.Items.Clear()
        $rank = 0
        foreach ($s in $hargaBottom) { $rank++; Add-PapanRow $lv.Lemah ([string[]]@('Harga', [string]$rank, [string]$s.Ticker, (Format-Rupiah ([double]$s.Price)), (& $perfOf $s.Ticker))) ([System.Drawing.Color]::FromArgb(255, 120, 120)) }
        $rank = 0
        foreach ($p in $perfBottom) { $rank++; Add-PapanRow $lv.Lemah ([string[]]@('Performansi', [string]$rank, $p.Ticker, (Format-Rupiah $p.HargaKini), ([string][Math]::Round([double]$p.Perf, 2) + '%'))) ([System.Drawing.Color]::FromArgb(255, 120, 120)) }

        $papanSection = "stabil"
        # --- Paling stabil (volatilitas terendah, mengikuti window) ---
        $stabRows = @()
        foreach ($r in @(Get-PapanStabil $cutLocal)) {
            $n = [int]$r.N
            $avg = [double]$r.AvgC
            if ($n -lt 2 -or $avg -le 0) { continue }
            $range = [double]$r.MaxH - [double]$r.MinL
            $stabRows += [PSCustomObject]@{ Ticker = [string]$r.Ticker; Vol = ($range / $avg) * 100.0; Range = $range; Avg = $avg; N = $n }
        }
        $lv.Stabil.Items.Clear()
        $rank = 0
        foreach ($r in @($stabRows | Sort-Object Vol | Select-Object -First 10)) {
            $rank++
            Add-PapanRow $lv.Stabil ([string[]]@([string]$rank, $r.Ticker, ([string][Math]::Round([double]$r.Vol, 3) + '%'), (Format-Rupiah $r.Range), (Format-Rupiah $r.Avg), [string]$r.N)) $null
        }

        $papanSection = "tren"
        # --- Konsisten sejak pendaftaran (NAIK / STABIL / TURUN) ---
        $trenRows = @()
        foreach ($c in $companies) {
            $hp = 0.0
            try { $hp = [double]$c.HargaPapan } catch { }
            $st = $stocks | Where-Object { [string]$_.Ticker -eq [string]$c.Ticker } | Select-Object -First 1
            if ($hp -le 0 -or -not $st) { continue }
            $listedLocal = ""
            try { $listedLocal = ([DateTimeOffset]::Parse([string]$c.ListedAt, [System.Globalization.CultureInfo]::InvariantCulture).LocalDateTime).ToString("o") } catch { continue }
            $agg = Get-PapanTrenRow $c.Ticker $listedLocal
            if ($null -eq $agg -or [int]$agg.N -eq 0) { continue }
            $perf = (([double]$st.Price - $hp) / $hp) * 100.0
            $upRatio = [double]$agg.UpN / [int]$agg.N
            $downRatio = [double]$agg.DownN / [int]$agg.N
            $klass = "STABIL"; $sortKey = 1
            if ($perf -gt 0 -and $upRatio -ge 0.55) { $klass = "NAIK"; $sortKey = 0 }
            elseif ($perf -lt 0 -and $downRatio -ge 0.55) { $klass = "TURUN"; $sortKey = 2 }
            $trenRows += [PSCustomObject]@{ Ticker = [string]$c.Ticker; Klass = $klass; SortKey = $sortKey; Perf = $perf; UpPct = $upRatio * 100.0; DownPct = $downRatio * 100.0; Listed = $listedLocal }
        }
        $lv.Tren.Items.Clear()
        foreach ($r in @($trenRows | Sort-Object @{ Expression = 'SortKey' }, @{ Expression = 'Perf'; Descending = $true })) {
            $fc = $ColorSuccess
            if ($r.Klass -eq "TURUN") { $fc = [System.Drawing.Color]::FromArgb(255, 120, 120) }
            elseif ($r.Klass -eq "STABIL") { $fc = [System.Drawing.Color]::Gray }
            Add-PapanRow $lv.Tren ([string[]]@($r.Ticker, $r.Klass, ([string][Math]::Round([double]$r.Perf, 2) + '%'), ([string][Math]::Round([double]$r.UpPct, 1) + '%'), ([string][Math]::Round([double]$r.DownPct, 1) + '%'), $r.Listed)) $fc
        }

        if ($null -ne $script:PapanStamp) { $script:PapanStamp.Text = ("Diperbarui " + [DateTime]::Now.ToString("HH:mm:ss") + " (on-demand)") }
    } catch {
        $papanMsg = ("Papan Saham [{0}]: {1}" -f $papanSection, $_.Exception.Message)
        if ($null -ne $script:PapanStamp) { $script:PapanStamp.Text = $papanMsg }
        try { Write-GameEventLog $papanMsg } catch { }
    }
}

# ===== TAB PAPAN SAHAM (leaderboard kategori, muat on-demand) =====
$tabPapan = New-Object System.Windows.Forms.TabPage
$tabPapan.Text = "  Papan Saham  "
$tabPapan.BackColor = $ColorPanel
$tabPapan.Padding = New-Object System.Windows.Forms.Padding -ArgumentList 12
$tabControl.TabPages.Add($tabPapan)

# Docking kanonik: Fill lebih dulu, Top menyusul, Bottom paling akhir.
$tabsPapan = New-Object System.Windows.Forms.TabControl
$tabsPapan.Dock = [System.Windows.Forms.DockStyle]::Fill
$tabPapan.Controls.Add($tabsPapan)

$panelPapanStrip = New-Object System.Windows.Forms.Panel
$panelPapanStrip.Dock = [System.Windows.Forms.DockStyle]::Top
$panelPapanStrip.Height = 40
$panelPapanStrip.BackColor = $ColorBg
$tabPapan.Controls.Add($panelPapanStrip)

$lblPapanWindow = New-Object System.Windows.Forms.Label
$lblPapanWindow.Text = "Window:"
$lblPapanWindow.AutoSize = $true
$lblPapanWindow.ForeColor = $ColorText
$lblPapanWindow.Location = New-Object System.Drawing.Point(10, 13)
$panelPapanStrip.Controls.Add($lblPapanWindow)

$cboPapanWindow = New-Object System.Windows.Forms.ComboBox
$cboPapanWindow.DropDownStyle = [System.Windows.Forms.ComboBoxStyle]::DropDownList
[void]$cboPapanWindow.Items.Add("1 jam")
[void]$cboPapanWindow.Items.Add("24 jam")
[void]$cboPapanWindow.Items.Add("Semua")
$cboPapanWindow.SelectedIndex = 2
$cboPapanWindow.Location = New-Object System.Drawing.Point(70, 9)
$cboPapanWindow.Size = New-Object System.Drawing.Size(100, 24)
$panelPapanStrip.Controls.Add($cboPapanWindow)

$btnPapanRefresh = New-Object System.Windows.Forms.Button
$btnPapanRefresh.Text = "Refresh"
$btnPapanRefresh.Location = New-Object System.Drawing.Point(180, 7)
$btnPapanRefresh.Size = New-Object System.Drawing.Size(100, 28)
$btnPapanRefresh.BackColor = $ColorSuccess
$btnPapanRefresh.ForeColor = [System.Drawing.Color]::White
$btnPapanRefresh.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$panelPapanStrip.Controls.Add($btnPapanRefresh)

$script:PapanStamp = New-Object System.Windows.Forms.Label
$script:PapanStamp.Text = ""
$script:PapanStamp.AutoSize = $true
$script:PapanStamp.ForeColor = [System.Drawing.Color]::Gray
$script:PapanStamp.Location = New-Object System.Drawing.Point(290, 13)
$panelPapanStrip.Controls.Add($script:PapanStamp)

$lblPapanNote = New-Object System.Windows.Forms.Label
$lblPapanNote.Text = "Window berlaku untuk transaksi (dibeli/sepi) & stabilitas; performansi & tren selalu sejak pendaftaran. Data dimuat on-demand."
$lblPapanNote.Dock = [System.Windows.Forms.DockStyle]::Bottom
$lblPapanNote.Height = 22
$lblPapanNote.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
$lblPapanNote.ForeColor = [System.Drawing.Color]::Gray
$tabPapan.Controls.Add($lblPapanNote)

$script:PapanLists = @{}
$papanDefs = @(
    @{ Key = 'Dibeli'; Title = '  Paling Dibeli  '; Cols = @('Peringkat', 'Ticker', 'Beli (lembar)', 'Jual (lembar)', 'Transaksi'); Widths = @(70, 100, 130, 130, 100) },
    @{ Key = 'Sepi'; Title = '  Paling Sepi  '; Cols = @('Peringkat', 'Ticker', 'Transaksi', 'Beli (lembar)', 'Jual (lembar)'); Widths = @(70, 100, 100, 130, 130) },
    @{ Key = 'Kuat'; Title = '  Paling Kuat  '; Cols = @('Papan', 'Peringkat', 'Ticker', 'Harga (Rp)', 'Performansi'); Widths = @(110, 70, 100, 140, 120) },
    @{ Key = 'Lemah'; Title = '  Paling Lemah  '; Cols = @('Papan', 'Peringkat', 'Ticker', 'Harga (Rp)', 'Performansi'); Widths = @(110, 70, 100, 140, 120) },
    @{ Key = 'Stabil'; Title = '  Paling Stabil  '; Cols = @('Peringkat', 'Ticker', 'Volatilitas', 'Range (Rp)', 'Rata-rata (Rp)', 'Candle'); Widths = @(70, 100, 110, 140, 140, 80) },
    @{ Key = 'Tren'; Title = '  Tren sejak Pendaftaran  '; Cols = @('Ticker', 'Klasifikasi', 'Performansi', 'Candle Naik', 'Candle Turun', 'Sejak'); Widths = @(100, 100, 110, 110, 110, 175) }
)
foreach ($d in $papanDefs) {
    $tp = New-Object System.Windows.Forms.TabPage
    $tp.Text = $d.Title
    $tp.BackColor = $ColorPanel
    $tp.Padding = New-Object System.Windows.Forms.Padding -ArgumentList 8
    $tabsPapan.TabPages.Add($tp)
    $script:PapanLists[$d.Key] = New-PapanListView $tp $d.Cols $d.Widths
}

$tabPapan.Add_Enter({ Update-PapanData })
$btnPapanRefresh.Add_Click({ Update-PapanData })
$cboPapanWindow.Add_SelectedIndexChanged({ Update-PapanData })

$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 1000
$timer.Add_Tick({
    if ($null -ne $Global:GameState) {
        $nowUtc = [DateTime]::UtcNow
        $doSlowTick = Test-DashboardSlowTick -NowUtc $nowUtc
        Sync-ClickerTabIncome -NowUtc $nowUtc -IsMainTabSelected (Test-DashboardMainTabSelected)
        Process-UiJsonQueue
        $swTick = [System.Diagnostics.Stopwatch]::StartNew()
        $swStage = [System.Diagnostics.Stopwatch]::StartNew()
        if ($doSlowTick) {
            Flush-ClickerPendingGain
            Process-WebQueue
            try { Invoke-MiningAutomationTick } catch { }
            Process-HousePayout
            Process-HouseBuyer
            Process-DividendPayout
            if ($swStage.Elapsed.TotalMilliseconds -gt 200) { Log-Perf "TICK/WebQueuePayout" $swStage.Elapsed.TotalMilliseconds }
        }
        $swStage.Restart()
        $Global:GameState.Player.PlaytimeSec += 1
        Advance-Houses
        Advance-Rentals 1.0
        # Finansial mode background: Dashboard muncul lagi saat Jendela Finansial ditutup
        if (Test-FinansialReturn) { $form.Show(); $form.WindowState = [System.Windows.Forms.FormWindowState]::Normal; $form.Activate() }
        # Flush buffer ledger (klik/auto-klik/sewa) tiap 60 detik -> 1 baris agregat per kategori
        if (([DateTime]::UtcNow - $Global:LedgerLastFlushUtc).TotalSeconds -ge 60) {
            $swStage.Restart()
            Flush-LedgerBuffers
            if ($swStage.Elapsed.TotalMilliseconds -gt 200) { Log-Perf "TICK/Flush-Ledger" $swStage.Elapsed.TotalMilliseconds }
        }
        
        $Global:SaveCounter++
        if ($Global:SaveCounter -ge 30) {
            $Global:SaveCounter = 0
            $swStage.Restart()
            Save-GameData
            if ($swStage.Elapsed.TotalMilliseconds -gt 200) { Log-Perf "TICK/Save-GameData" $swStage.Elapsed.TotalMilliseconds }
        }
        
        if ($swStage.Elapsed.TotalMilliseconds -gt 200) { Log-Perf "TICK/GameLogic" $swStage.Elapsed.TotalMilliseconds }
        $swStage.Restart()
        if (-not $Global:UIDialogOpen) {
        $swStage.Restart()
        Process-HistRefreshQ
        if ($swStage.Elapsed.TotalMilliseconds -gt 200) { Log-Perf "TICK/HistRefresh" $swStage.Elapsed.TotalMilliseconds }
        try { Update-AllUI } catch { Write-ChartError "TICK/Update-AllUI" $_ }
        if ($swStage.Elapsed.TotalMilliseconds -gt 200) { Log-Perf "TICK/Update-AllUI" $swStage.Elapsed.TotalMilliseconds }
        $swStage.Restart()
        try { Update-Chart } catch { Write-ChartError "TICK/Update-Chart" $_ }
        if ($swStage.Elapsed.TotalMilliseconds -gt 200) { Log-Perf "TICK/Update-Chart" $swStage.Elapsed.TotalMilliseconds }
        if ($tabControl.SelectedTab -eq $tabIpo) { Sync-IpoRows; Update-IpoDetail }
        if ($panelBuild.Visible) { Update-BuildUI }
        if ($panelStat.Visible) { Update-WorkStatsUI }
        if ($panelContract.Visible) { Update-ContractsUI }
        if ($panelWorker.Visible) { Update-WorkerUI }
        if ($panelMarket.Visible) { Update-MarketUI }
        if ($swStage.Elapsed.TotalMilliseconds -gt 200) { Log-Perf "TICK/IpoPanels" $swStage.Elapsed.TotalMilliseconds }
        } # end if (-not UIDialogOpen)
        Ensure-Contracts
        $Global:EngineCheckCounter++
        if ($Global:EngineCheckCounter -ge 15) { $Global:EngineCheckCounter = 0; Ensure-MarketEngine }
        $Global:WorkCfgCheck++
        if ($Global:WorkCfgCheck -ge 3) {
            $Global:WorkCfgCheck = 0
            Update-AnnounceUI
            try {
                $mt = 0
                if (Test-Path $Global:WorkConfigPath) { $mt = (Get-Item $Global:WorkConfigPath).LastWriteTimeUtc.Ticks }
                if ($mt -ne $Global:WorkCfgStamp) {
                    $Global:WorkCfgStamp = $mt
                    if (Get-Command Reset-ConfigToDefaults -ErrorAction SilentlyContinue) {
                        Reset-ConfigToDefaults $Global:Config
                    }
                    if ($mt -ne 0 -and (Get-Command Import-WorkConfigOverride -ErrorAction SilentlyContinue)) {
                        [void](Import-WorkConfigOverride -Target $Global:Config -Path $Global:WorkConfigPath)
                    }
                    Write-Host "[ADMIN] work_config.json dimuat ulang dari default + override terbaru" -ForegroundColor Cyan
                }
            } catch { }
        }
        if ($swStage.Elapsed.TotalMilliseconds -gt 200) { Log-Perf "TICK/Ensure+Cfg" $swStage.Elapsed.TotalMilliseconds }
        $Global:PerfBeat++
        if ($Global:PerfBeat -ge 60) { $Global:PerfBeat = 0; Log-Perf "TICK/beat60" $swTick.Elapsed.TotalMilliseconds }
        if ($swTick.Elapsed.TotalMilliseconds -gt 400) { Log-Perf "TICK/TOTAL" $swTick.Elapsed.TotalMilliseconds }
    }
})

Ensure-MarketEngine
Initialize-Table
Update-AllUI
Update-Chart
Show-WorkPanel $panelStat
Update-WorkStatsUI
Update-BuildUI
Update-ContractsUI
foreach ($f in (Get-FacilityDefs)) { [void]$cmbFacility.Items.Add($f.Name) }
Update-MarketUI
Update-WorkerUI
Update-AnnounceUI
$script:ClickerPendingGain = 0.0
$script:ClickerPendingSeconds = 0.0
$script:ClickerIncomeInitialized = $false
$script:ClickerIncomeClosed = $false
$script:ClickerTabSyncBusy = $false
$script:ClickerMainTabActive = $false
$script:ClickerLastIncomeUtc = [DateTime]::MinValue
$script:ClickerActiveSnapshot = $null
$script:ClickerAwayStartedUtc = $null
$script:ClickerAwaySnapshot = $null
$script:ClickerAwayBankedGain = 0.0
$script:DashboardLastTickUtc = [DateTime]::UtcNow
$script:DashboardSlowTickElapsed = 0.0
Sync-ClickerTabIncome -NowUtc ([DateTime]::UtcNow) -IsMainTabSelected (Test-DashboardMainTabSelected)
$tabControl.Add_SelectedIndexChanged({
    Sync-ClickerTabIncome -NowUtc ([DateTime]::UtcNow) -IsMainTabSelected (Test-DashboardMainTabSelected)
})
$timer.Start()

$form.Add_FormClosing({
    [SleepPreventer]::AllowSleep()
    $timer.Stop()
    Sync-ClickerTabIncome -NowUtc ([DateTime]::UtcNow) -IsMainTabSelected (Test-DashboardMainTabSelected) -Finalize
    # Flush buffer ledger SEBELUM save terakhir & proses keluar. Tanpa ini, arus uang
    # <=60 detik terakhir (Klik/AutoKlik/SewaRumah) masuk file save tapi hilang dari
    # ledger -> drift positif permanen setiap game ditutup (terdeteksi audit Opsi C).
    Clear-UiJsonQueue
    Flush-ClickerPendingGain
    try { Flush-LedgerBuffers } catch { }
    Save-GameData -Blocking
    Unlock-GuiProfile
    Stop-HistoryRefreshWorker
    $timer.Stop()
    try { Close-GameDb } catch { }
})

[void]$form.ShowDialog()

if ($Global:ActiveProfileName -eq "") {
    $scriptPath = $MyInvocation.MyCommand.Path
    & powershell -ExecutionPolicy Bypass -File $scriptPath
}