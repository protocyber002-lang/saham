# LedgerGUI.ps1 - Buku Besar & Neraca (GUI TERPISAH, proses sendiri)
# Tujuan: menampilkan tabel ledger SQLite (uang masuk/keluar) TANPA menambah beban DashboardGUI.
#   - Membaca Data\game.db lewat Modules\Db.ps1 + Modules\DataStore.ps1 (API sama dgn game).
#   - WAL + busy_timeout -> membaca paralel dgn game/ME aman (read-only perilaku).
#   - Reload MANUAL (tombol Refresh) + opsi auto 30 dtk; label "Diperbarui N detik lalu" murah (1 dtk, hanya teks).
#   - Waktu ditampilkan dalam waktu LOKAL host (host user = WIB / UTC+7).
# Meja uji: buka langsung via Start-LedgerGUI.vbs atau
#   powershell -NoProfile -ExecutionPolicy Bypass -File Core\LedgerGUI.ps1

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$root = Split-Path -Parent $PSScriptRoot
. (Join-Path $root "Modules\Db.ps1")
. (Join-Path $root "Modules\DataStore.ps1")

# --- SINGLETON: hanya SATU instance Buku Besar (hanya TUI Start-Game yang boleh multi-instance) ---
$script:InstLockPath = Join-Path $root "Data\ledgergui.lock"
$_dataDir = Split-Path -Parent $script:InstLockPath
if (-not (Test-Path $_dataDir)) { try { New-Item -ItemType Directory -Path $_dataDir | Out-Null } catch {} }
try {
    $script:InstLock = [System.IO.File]::Open($script:InstLockPath, [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
    try { [System.IO.File]::WriteAllText($script:InstLockPath, "$PID") } catch {}
} catch {
    $holder = ""
    try { $holder = [System.IO.File]::ReadAllText($script:InstLockPath).Trim() } catch {}
    if ($holder -eq "") { $holder = "tidak diketahui" }
    try { [System.Windows.Forms.MessageBox]::Show("Buku Besar sudah berjalan (PID $holder). Hanya satu instance yang diizinkan.", "Sudah Berjalan") | Out-Null } catch { Write-Host "[Ledger] Sudah berjalan (PID $holder)" }
    exit 1
}

# --- Helper format ---
function Format-Rupiah([double]$v) {
    # Ribuan titik, independen culture (PS 5.1 aman)
    $n = [long][Math]::Round($v, 0)
    $s = [Math]::Abs($n).ToString("#,##0", [System.Globalization.CultureInfo]::InvariantCulture).Replace(",", ".")
    if ($n -lt 0) { return ("-" + $s) }
    return $s
}

function ConvertTo-LocalTimeText([string]$iso) {
    # TimeIso disimpan UTC (Add-LedgerEntry) -> tampilkan waktu lokal host (WIB)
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
$form.Text = "ClickTycoonIdle - Buku Besar (Ledger)"
$form.Size = New-Object System.Drawing.Size(940, 680)
$form.MinimumSize = New-Object System.Drawing.Size(760, 520)
$form.StartPosition = "CenterScreen"
$form.BackColor = [System.Drawing.Color]::FromArgb(20, 20, 20)
$form.ForeColor = [System.Drawing.Color]::White

# --- Panel atas: kontrol ---
$top = New-Object System.Windows.Forms.Panel
$top.Dock = [System.Windows.Forms.DockStyle]::Top
$top.Height = 96
$top.BackColor = [System.Drawing.Color]::FromArgb(26, 26, 26)
$form.Controls.Add($top)

$lblTitle = New-Object System.Windows.Forms.Label
$lblTitle.Text = "Buku Besar - semua arus uang (MASUK / KELUAR) dari tabel ledger SQLite"
$lblTitle.Location = New-Object System.Drawing.Point(12, 8)
$lblTitle.AutoSize = $true
$lblTitle.ForeColor = [System.Drawing.Color]::FromArgb(120, 190, 255)
$top.Controls.Add($lblTitle)

$btnRefresh = New-Object System.Windows.Forms.Button
$btnRefresh.Text = "Refresh"
$btnX = 780
$btnRefresh.Location = New-Object System.Drawing.Point($btnX, 30)
$btnRefresh.Size = New-Object System.Drawing.Size(120, 30)
$btnRefresh.BackColor = [System.Drawing.Color]::FromArgb(0, 110, 60)
$btnRefresh.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnRefresh.ForeColor = [System.Drawing.Color]::White
$top.Controls.Add($btnRefresh)

$lblDirection = New-Object System.Windows.Forms.Label
$lblDirection.Text = "Arah:"
$lblDirection.Location = New-Object System.Drawing.Point(12, 44)
$lblDirection.AutoSize = $true
$top.Controls.Add($lblDirection)

$cboDirection = New-Object System.Windows.Forms.ComboBox
$cboDirection.DropDownStyle = [System.Windows.Forms.ComboBoxStyle]::DropDownList
[void]$cboDirection.Items.Add("Semua")
[void]$cboDirection.Items.Add("MASUK")
[void]$cboDirection.Items.Add("KELUAR")
$cboDirection.SelectedIndex = 0
$cboDirection.Location = New-Object System.Drawing.Point(56, 41)
$cboDirection.Size = New-Object System.Drawing.Size(100, 24)
$top.Controls.Add($cboDirection)

$lblLimit = New-Object System.Windows.Forms.Label
$lblLimit.Text = "Baris:"
$lblLimit.Location = New-Object System.Drawing.Point(170, 44)
$lblLimit.AutoSize = $true
$top.Controls.Add($lblLimit)

$cboLimit = New-Object System.Windows.Forms.ComboBox
$cboLimit.DropDownStyle = [System.Windows.Forms.ComboBoxStyle]::DropDownList
foreach ($n in @(100, 500, 1000, 5000)) { [void]$cboLimit.Items.Add([string]$n) }
$cboLimit.SelectedIndex = 1   # default 500
$cboLimit.Location = New-Object System.Drawing.Point(214, 41)
$cboLimit.Size = New-Object System.Drawing.Size(80, 24)
$top.Controls.Add($cboLimit)

$chkAuto = New-Object System.Windows.Forms.CheckBox
$chkAuto.Text = "Auto 30 dtk"
$chkAuto.Location = New-Object System.Drawing.Point(310, 43)
$chkAuto.AutoSize = $true
$top.Controls.Add($chkAuto)

$lblStamp = New-Object System.Windows.Forms.Label
$lblStamp.Text = "Diperbarui -"
$lblStamp.Location = New-Object System.Drawing.Point(430, 44)
$lblStamp.AutoSize = $true
$lblStamp.ForeColor = [System.Drawing.Color]::Gray
$top.Controls.Add($lblStamp)

$lblTotals = New-Object System.Windows.Forms.Label
$lblTotals.Text = "Masuk: Rp -   |   Keluar: Rp -   |   Netto: Rp -"
$lblTotals.Location = New-Object System.Drawing.Point(12, 70)
$lblTotals.AutoSize = $true
$lblTotals.Font = New-Object System.Drawing.Font("Consolas", 10, [System.Drawing.FontStyle]::Bold)
$top.Controls.Add($lblTotals)

# --- Split: atas = neraca (ringkasan), bawah = buku besar (transaksi) ---
$split = New-Object System.Windows.Forms.SplitContainer
$split.Dock = [System.Windows.Forms.DockStyle]::Fill
$split.Orientation = [System.Windows.Forms.Orientation]::Horizontal
$split.SplitterDistance = 200
$form.Controls.Add($split)

# --- NERACA (ringkasan per kategori) ---
$lblSum = New-Object System.Windows.Forms.Label
$lblSum.Text = "NERACA (ringkasan per kategori - dari seluruh data, tidak terpengaruh filter)"
$lblSum.Dock = [System.Windows.Forms.DockStyle]::Top
$lblSum.Height = 22
$lblSum.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
$lblSum.Padding = New-Object System.Windows.Forms.Padding(8, 0, 0, 0)
$lblSum.BackColor = [System.Drawing.Color]::FromArgb(34, 34, 34)
$split.Panel1.Controls.Add($lblSum)

$lvSummary = New-Object System.Windows.Forms.ListView
$lvSummary.View = [System.Windows.Forms.View]::Details
$lvSummary.FullRowSelect = $true
$lvSummary.HideSelection = $true
$lvSummary.Dock = [System.Windows.Forms.DockStyle]::Fill
$lvSummary.BackColor = [System.Drawing.Color]::FromArgb(24, 24, 24)
$lvSummary.ForeColor = [System.Drawing.Color]::White
$lvSummary.Font = New-Object System.Drawing.Font("Consolas", 9)
foreach ($h in @("No", "Kategori", "Arah", "Jumlah Transaksi", "Total (Rp)")) {
    $col = $lvSummary.Columns.Add($h, 150)
    if ($h -eq "Jumlah Transaksi") { $col.Width = 140 }
    if ($h -eq "Total (Rp)") { $col.Width = 180 }
}
$split.Panel1.Controls.Add($lvSummary)
$split.Panel1.Controls.SetChildIndex($lvSummary, 1)

# --- BUKU BESAR (transaksi terakhir) ---
$lblLed = New-Object System.Windows.Forms.Label
$lblLed.Text = "BUKU BESAR (transaksi terbaru, waktu lokal host)"
$lblLed.Dock = [System.Windows.Forms.DockStyle]::Top
$lblLed.Height = 22
$lblLed.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
$lblLed.Padding = New-Object System.Windows.Forms.Padding(8, 0, 0, 0)
$lblLed.BackColor = [System.Drawing.Color]::FromArgb(34, 34, 34)
$split.Panel2.Controls.Add($lblLed)

$lvLedger = New-Object System.Windows.Forms.ListView
$lvLedger.View = [System.Windows.Forms.View]::Details
$lvLedger.FullRowSelect = $true
$lvLedger.HideSelection = $true
$lvLedger.Dock = [System.Windows.Forms.DockStyle]::Fill
$lvLedger.BackColor = [System.Drawing.Color]::FromArgb(24, 24, 24)
$lvLedger.ForeColor = [System.Drawing.Color]::White
$lvLedger.Font = New-Object System.Drawing.Font("Consolas", 9)
$colNo = $lvLedger.Columns.Add("No", 55)
[void]$lvLedger.Columns.Add("Waktu", 150)
[void]$lvLedger.Columns.Add("Kategori", 170)
[void]$lvLedger.Columns.Add("Arah", 80)
[void]$lvLedger.Columns.Add("Jumlah (Rp)", 140)
[void]$lvLedger.Columns.Add("Detail", 300)
$split.Panel2.Controls.Add($lvLedger)
$split.Panel2.Controls.SetChildIndex($lvLedger, 1)

$lblDbWarn = New-Object System.Windows.Forms.Label
$lblDbWarn.Text = ""
$lblDbWarn.Dock = [System.Windows.Forms.DockStyle]::Bottom
$lblDbWarn.Height = 22
$lblDbWarn.ForeColor = [System.Drawing.Color]::FromArgb(255, 170, 60)
$split.Panel2.Controls.Add($lblDbWarn)

# --- Muat data ---
function Update-LedgerData {
    $dirSel = ""
    if ($cboDirection.SelectedIndex -ge 1) { $dirSel = [string]$cboDirection.SelectedItem }
    $limitSel = 500
    try { $limitSel = [int]([string]$cboLimit.SelectedItem) } catch { $limitSel = 500 }

    $rows = @(Get-LedgerRecent -Limit $limitSel -Direction $dirSel)
    $sum = @(Get-LedgerSummary)

    # Total keseluruhan (dari seluruh data, bukan hanya yang tampil)
    $totIn = 0.0; $totOut = 0.0
    foreach ($s in $sum) {
        if ([string]$s.Direction -eq "MASUK") { $totIn += [double]$s.Total }
        else { $totOut += [double]$s.Total }
    }
    $lblTotals.Text = ("Masuk: Rp {0}   |   Keluar: Rp {1}   |   Netto: Rp {2}" -f (Format-Rupiah $totIn), (Format-Rupiah $totOut), (Format-Rupiah ($totIn - $totOut)))
    $lblTotals.ForeColor = if (($totIn - $totOut) -ge 0) { [System.Drawing.Color]::FromArgb(0, 200, 100) } else { [System.Drawing.Color]::FromArgb(255, 90, 90) }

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
    $sno = 0
    foreach ($s in $sum) {
        $sno++
        $item = New-Object System.Windows.Forms.ListViewItem([string]$sno)
        [void]$item.SubItems.Add([string]$s.Category)
        $subDir = $item.SubItems.Add([string]$s.Direction)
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
})

# Muat pertama
Update-LedgerData

[void]$form.ShowDialog()
