# FinancialGUI.ps1 - Jendela FINANSIAL (evolusi LedgerGUI, PR #110 -> mode bergantian/background)
#   - Tab 1: Neraca (ringkasan per kategori) | Tab 2: Buku Besar (transaksi terbaru)
#   - Dibuka dari Dashboard (tombol Finansial) ATAU mandiri via Start-FinancialGUI.vbs.
#   - param:
#       -ProfileName : nama profil pemain (kosong = mode viewer mandiri, tanpa tombol kembali)
#       -Mode        : "switch" (default) | "background"
#           switch     -> saat jendela ditutup, Dashboard dibuka LAGI otomatis (bergantian)
#           background -> Dashboard tetap hidup tersembunyi; unhide sendiri via polling Data\finansial.pid
#   - Waktu ditampilkan dalam waktu LOKAL host (WIB / UTC+7). Reload manual + auto 30 dtk opsional.

param([string]$ProfileName = "", [string]$Mode = "switch")

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$root = Split-Path -Parent $PSScriptRoot
. (Join-Path $root "Modules\Db.ps1")
. (Join-Path $root "Modules\DataStore.ps1")

# --- SINGLETON: hanya SATU instance Jendela Finansial ---
$script:InstLockPath = Join-Path $root "Data\finansial.lock"
$_dataDir = Split-Path -Parent $script:InstLockPath
if (-not (Test-Path $_dataDir)) { try { New-Item -ItemType Directory -Path $_dataDir | Out-Null } catch {} }
try {
    $script:InstLock = [System.IO.File]::Open($script:InstLockPath, [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
    try { [System.IO.File]::WriteAllText($script:InstLockPath, "$PID") } catch {}
} catch {
    $holder = ""
    try { $holder = [System.IO.File]::ReadAllText($script:InstLockPath).Trim() } catch {}
    if ($holder -eq "") { $holder = "tidak diketahui" }
    try { [System.Windows.Forms.MessageBox]::Show("Jendela Finansial sudah berjalan (PID $holder). Hanya satu instance yang diizinkan.", "Sudah Berjalan") | Out-Null } catch { Write-Host "[Finansial] Sudah berjalan (PID $holder)" }
    exit 1
}

# --- Penanda proses (dipakai Dashboard mode background utk unhide saat jendela ini ditutup) ---
$script:PidMarkerPath = Join-Path $root "Data\finansial.pid"
try { [System.IO.File]::WriteAllText($script:PidMarkerPath, "$PID|$Mode|$ProfileName") } catch {}

# --- Helper format ---
function Format-Rupiah([double]$v) {
    $n = [long][Math]::Round($v, 0)
    $s = [Math]::Abs($n).ToString("#,##0", [System.Globalization.CultureInfo]::InvariantCulture).Replace(",", ".")
    if ($n -lt 0) { return ("-" + $s) }
    return $s
}

function ConvertTo-LocalTimeText([string]$iso) {
    try {
        $dto = [DateTimeOffset]::Parse($iso, [System.Globalization.CultureInfo]::InvariantCulture)
        return $dto.LocalDateTime.ToString("dd/MM/yyyy HH:mm:ss")
    } catch { return $iso }
}

# --- State ---
$script:LastRefresh = [DateTime]::Now
$script:DbBroken = $false

# --- Form ---
$form = New-Object System.Windows.Forms.Form
$formTitle = "ClickTycoonIdle - Finansial"
if ($ProfileName -ne "") { $formTitle = "ClickTycoonIdle - Finansial ($ProfileName)" }
$form.Text = $formTitle
$form.Size = New-Object System.Drawing.Size(940, 680)
$form.MinimumSize = New-Object System.Drawing.Size(760, 520)
$form.StartPosition = "CenterScreen"
$form.BackColor = [System.Drawing.Color]::FromArgb(20, 20, 20)
$form.ForeColor = [System.Drawing.Color]::White

# --- Panel atas: judul + kontrol ---
$top = New-Object System.Windows.Forms.Panel
$top.Dock = [System.Windows.Forms.DockStyle]::Top
$top.Height = 70
$top.BackColor = [System.Drawing.Color]::FromArgb(26, 26, 26)
$form.Controls.Add($top)

$lblTitle = New-Object System.Windows.Forms.Label
$lblTitle.Text = "Finansial - Neraca & Buku Besar (ledger SQLite, waktu lokal host)"
$lblTitle.Location = New-Object System.Drawing.Point(12, 8)
$lblTitle.AutoSize = $true
$lblTitle.ForeColor = [System.Drawing.Color]::FromArgb(120, 190, 255)
$top.Controls.Add($lblTitle)

$btnRefresh = New-Object System.Windows.Forms.Button
$btnRefresh.Text = "Refresh"
$btnRefresh.Location = New-Object System.Drawing.Point(640, 30)
$btnRefresh.Size = New-Object System.Drawing.Size(110, 30)
$btnRefresh.BackColor = [System.Drawing.Color]::FromArgb(0, 110, 60)
$btnRefresh.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnRefresh.ForeColor = [System.Drawing.Color]::White
$top.Controls.Add($btnRefresh)

$btnBack = New-Object System.Windows.Forms.Button
$btnBack.Text = "Kembali ke Dashboard"
$btnBack.Location = New-Object System.Drawing.Point(762, 30)
$btnBack.Size = New-Object System.Drawing.Size(160, 30)
$btnBack.BackColor = [System.Drawing.Color]::FromArgb(30, 90, 170)
$btnBack.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnBack.ForeColor = [System.Drawing.Color]::White
$btnBack.Visible = ($ProfileName -ne "")
$top.Controls.Add($btnBack)

# --- Tab: Neraca + Buku Besar ---
$tabs = New-Object System.Windows.Forms.TabControl
$tabs.Dock = [System.Windows.Forms.DockStyle]::Fill
$form.Controls.Add($tabs)

$tabNeraca = New-Object System.Windows.Forms.TabPage
$tabNeraca.Text = "  Neraca  "
$tabNeraca.BackColor = [System.Drawing.Color]::FromArgb(24, 24, 24)
$tabs.TabPages.Add($tabNeraca)

$tabLedger = New-Object System.Windows.Forms.TabPage
$tabLedger.Text = "  Buku Besar  "
$tabLedger.BackColor = [System.Drawing.Color]::FromArgb(24, 24, 24)
$tabs.TabPages.Add($tabLedger)

# === TAB NERACA ===
$lblTotals = New-Object System.Windows.Forms.Label
$lblTotals.Text = "Masuk: Rp -   |   Keluar: Rp -   |   Netto: Rp -"
$lblTotals.Dock = [System.Windows.Forms.DockStyle]::Top
$lblTotals.Height = 34
$lblTotals.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
$lblTotals.Padding = New-Object System.Windows.Forms.Padding(8, 0, 0, 0)
$lblTotals.Font = New-Object System.Drawing.Font("Consolas", 11, [System.Drawing.FontStyle]::Bold)
$tabNeraca.Controls.Add($lblTotals)

$lvSummary = New-Object System.Windows.Forms.ListView
$lvSummary.View = [System.Windows.Forms.View]::Details
$lvSummary.FullRowSelect = $true
$lvSummary.HideSelection = $true
$lvSummary.Dock = [System.Windows.Forms.DockStyle]::Fill
$lvSummary.BackColor = [System.Drawing.Color]::FromArgb(24, 24, 24)
$lvSummary.ForeColor = [System.Drawing.Color]::White
$lvSummary.Font = New-Object System.Drawing.Font("Consolas", 9)
[void]$lvSummary.Columns.Add("Kategori", 200)
[void]$lvSummary.Columns.Add("Arah", 90)
[void]$lvSummary.Columns.Add("Jumlah Transaksi", 150)
[void]$lvSummary.Columns.Add("Total (Rp)", 190)
$tabNeraca.Controls.Add($lvSummary)
$tabNeraca.Controls.SetChildIndex($lvSummary, 1)

$lblSumNote = New-Object System.Windows.Forms.Label
$lblSumNote.Text = "Ringkasan dari SELURUH data ledger (tidak terpengaruh filter)."
$lblSumNote.Dock = [System.Windows.Forms.DockStyle]::Bottom
$lblSumNote.Height = 22
$lblSumNote.ForeColor = [System.Drawing.Color]::Gray
$tabNeraca.Controls.Add($lblSumNote)

# === TAB BUKU BESAR ===
$strip = New-Object System.Windows.Forms.Panel
$strip.Dock = [System.Windows.Forms.DockStyle]::Top
$strip.Height = 40
$tabLedger.Controls.Add($strip)

$lblDirection = New-Object System.Windows.Forms.Label
$lblDirection.Text = "Arah:"
$lblDirection.Location = New-Object System.Drawing.Point(10, 11)
$lblDirection.AutoSize = $true
$strip.Controls.Add($lblDirection)

$cboDirection = New-Object System.Windows.Forms.ComboBox
$cboDirection.DropDownStyle = [System.Windows.Forms.ComboBoxStyle]::DropDownList
[void]$cboDirection.Items.Add("Semua")
[void]$cboDirection.Items.Add("MASUK")
[void]$cboDirection.Items.Add("KELUAR")
$cboDirection.SelectedIndex = 0
$cboDirection.Location = New-Object System.Drawing.Point(54, 8)
$cboDirection.Size = New-Object System.Drawing.Size(100, 24)
$strip.Controls.Add($cboDirection)

$lblLimit = New-Object System.Windows.Forms.Label
$lblLimit.Text = "Baris:"
$lblLimit.Location = New-Object System.Drawing.Point(168, 11)
$lblLimit.AutoSize = $true
$strip.Controls.Add($lblLimit)

$cboLimit = New-Object System.Windows.Forms.ComboBox
$cboLimit.DropDownStyle = [System.Windows.Forms.ComboBoxStyle]::DropDownList
foreach ($n in @(100, 500, 1000, 5000)) { [void]$cboLimit.Items.Add([string]$n) }
$cboLimit.SelectedIndex = 1   # default 500
$cboLimit.Location = New-Object System.Drawing.Point(212, 8)
$cboLimit.Size = New-Object System.Drawing.Size(80, 24)
$strip.Controls.Add($cboLimit)

$chkAuto = New-Object System.Windows.Forms.CheckBox
$chkAuto.Text = "Auto 30 dtk"
$chkAuto.Location = New-Object System.Drawing.Point(308, 10)
$chkAuto.AutoSize = $true
$strip.Controls.Add($chkAuto)

$lblStamp = New-Object System.Windows.Forms.Label
$lblStamp.Text = "Diperbarui -"
$lblStamp.Location = New-Object System.Drawing.Point(428, 11)
$lblStamp.AutoSize = $true
$lblStamp.ForeColor = [System.Drawing.Color]::Gray
$strip.Controls.Add($lblStamp)

$lvLedger = New-Object System.Windows.Forms.ListView
$lvLedger.View = [System.Windows.Forms.View]::Details
$lvLedger.FullRowSelect = $true
$lvLedger.HideSelection = $true
$lvLedger.Dock = [System.Windows.Forms.DockStyle]::Fill
$lvLedger.BackColor = [System.Drawing.Color]::FromArgb(24, 24, 24)
$lvLedger.ForeColor = [System.Drawing.Color]::White
$lvLedger.Font = New-Object System.Drawing.Font("Consolas", 9)
[void]$lvLedger.Columns.Add("No", 55)
[void]$lvLedger.Columns.Add("Waktu", 150)
[void]$lvLedger.Columns.Add("Kategori", 170)
[void]$lvLedger.Columns.Add("Arah", 80)
[void]$lvLedger.Columns.Add("Jumlah (Rp)", 140)
[void]$lvLedger.Columns.Add("Detail", 300)
$tabLedger.Controls.Add($lvLedger)
$tabLedger.Controls.SetChildIndex($lvLedger, 1)

$lblDbWarn = New-Object System.Windows.Forms.Label
$lblDbWarn.Text = ""
$lblDbWarn.Dock = [System.Windows.Forms.DockStyle]::Bottom
$lblDbWarn.Height = 22
$lblDbWarn.ForeColor = [System.Drawing.Color]::FromArgb(255, 170, 60)
$tabLedger.Controls.Add($lblDbWarn)

# --- Muat data ---
function Update-LedgerData {
    $dirSel = ""
    if ($cboDirection.SelectedIndex -ge 1) { $dirSel = [string]$cboDirection.SelectedItem }
    $limitSel = 500
    try { $limitSel = [int]([string]$cboLimit.SelectedItem) } catch { $limitSel = 500 }

    $rows = @(Get-LedgerRecent -Limit $limitSel -Direction $dirSel -Profile $ProfileName)
    $sum = @(Get-LedgerSummary -Profile $ProfileName)

    $totIn = 0.0; $totOut = 0.0
    foreach ($s in $sum) {
        if ([string]$s.Direction -eq "MASUK") { $totIn += [double]$s.Total }
        else { $totOut += [double]$s.Total }
    }
    $lblTotals.Text = ("Masuk: Rp {0}   |   Keluar: Rp {1}   |   Netto: Rp {2}" -f (Format-Rupiah $totIn), (Format-Rupiah $totOut), (Format-Rupiah ($totIn - $totOut)))
    if (($totIn - $totOut) -ge 0) { $lblTotals.ForeColor = [System.Drawing.Color]::FromArgb(0, 200, 100) }
    else { $lblTotals.ForeColor = [System.Drawing.Color]::FromArgb(255, 90, 90) }

    if ($rows.Count -eq 0 -and $sum.Count -eq 0) {
        $script:DbBroken = $true
        $lblDbWarn.Text = "Tidak ada data ledger / DB tidak dapat dibuka. Jalankan game dulu (hook ledger menulis saat ada arus uang)."
    } else {
        $script:DbBroken = $false
        $lblDbWarn.Text = ""
    }

    # Neraca
    $lvSummary.BeginUpdate()
    $lvSummary.Items.Clear()
    foreach ($s in $sum) {
        $item = New-Object System.Windows.Forms.ListViewItem([string]$s.Category)
        [void]$item.SubItems.Add([string]$s.Direction)
        [void]$item.SubItems.Add([string][int]$s.Jumlah)
        [void]$item.SubItems.Add((Format-Rupiah ([double]$s.Total)))
        if ([string]$s.Direction -eq "MASUK") { $item.ForeColor = [System.Drawing.Color]::FromArgb(0, 200, 100) }
        else { $item.ForeColor = [System.Drawing.Color]::FromArgb(255, 120, 120) }
        [void]$lvSummary.Items.Add($item)
    }
    $lvSummary.EndUpdate()

    # Buku besar
    $lvLedger.BeginUpdate()
    $lvLedger.Items.Clear()
    $no = 0
    foreach ($r in $rows) {
        $no++
        $item = New-Object System.Windows.Forms.ListViewItem([string]$no)
        [void]$item.SubItems.Add((ConvertTo-LocalTimeText ([string]$r.TimeIso)))
        [void]$item.SubItems.Add([string]$r.Category)
        [void]$item.SubItems.Add([string]$r.Direction)
        $amt = [double]$r.Amount
        $sign = ""
        if ([string]$r.Direction -eq "KELUAR") { $sign = "-" }
        [void]$item.SubItems.Add(($sign + "Rp " + (Format-Rupiah $amt)))
        $detProp = $r.PSObject.Properties['Detail']
        $det = ""
        if ($null -ne $detProp) { $det = [string]$detProp.Value }
        [void]$item.SubItems.Add($det)
        if ([string]$r.Direction -eq "MASUK") { $item.ForeColor = [System.Drawing.Color]::FromArgb(0, 200, 100) }
        else { $item.ForeColor = [System.Drawing.Color]::FromArgb(255, 120, 120) }
        [void]$lvLedger.Items.Add($item)
    }
    $lvLedger.EndUpdate()

    $script:LastRefresh = [DateTime]::Now
    $lblStamp.Text = "Diperbarui 0 detik lalu"
}

# --- Event ---
$btnRefresh.Add_Click({ Update-LedgerData })
$cboDirection.Add_SelectedIndexChanged({ Update-LedgerData })
$cboLimit.Add_SelectedIndexChanged({ Update-LedgerData })
$btnBack.Add_Click({ $form.Close() })

# Timer 1 detik: HANYA update label pewaktu (murah, tidak menyentuh DB/tabel)
$timer1s = New-Object System.Windows.Forms.Timer
$timer1s.Interval = 1000
$timer1s.Add_Tick({
    $elapsed = [int]([DateTime]::Now - $script:LastRefresh).TotalSeconds
    if ($elapsed -lt 0) { $elapsed = 0 }
    $lblStamp.Text = ("Diperbarui {0} detik lalu" -f $elapsed)
    if ($chkAuto.Checked -and $elapsed -ge 30) { Update-LedgerData }
})
$timer1s.Start()

$form.Add_FormClosed({
    try { $timer1s.Stop() } catch {}
    try { Close-GameDb } catch {}
    try { $script:InstLock.Dispose() } catch {}
    # Mode bergantian: Dashboard dibuka LAGI otomatis (profil sama).
    # Mode background: Dashboard yang tersembunyi unhide sendiri via polling Data\finansial.pid.
    if ($ProfileName -ne "" -and $Mode -eq "switch") {
        try {
            Start-Process -FilePath "powershell" -WorkingDirectory $root -WindowStyle Hidden -ArgumentList @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", (Join-Path $root "Core\DashboardGUI.ps1"), "-ProfileName", $ProfileName) | Out-Null
        } catch { }
    }
})

# Muat pertama
Update-LedgerData

[void]$form.ShowDialog()
