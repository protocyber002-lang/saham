# ReloadGUI.ps1 - Restart Center ClickTycoonIdle (1 klik reload semua instance)
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$Global:RootPath = Split-Path -Parent $PSScriptRoot
$Global:ReloadLogPath = Join-Path $Global:RootPath "Data\reload.log"
$Global:MeLockPath = Join-Path $Global:RootPath "Data\market_engine.lock"

$script:Components = @(
    @{ Key = "MarketEngine"; Title = "Market Engine";    Script = "Core\MarketEngine.ps1" }
    @{ Key = "Server";       Title = "Server (Web API)"; Script = "Core\Server.ps1" }
    @{ Key = "ServerGUI";    Title = "Server Monitor";   Script = "Core\ServerGUI.ps1" }
    @{ Key = "AdminGUI";     Title = "Admin GUI";        Script = "Core\AdminGUI.ps1" }
    @{ Key = "DashboardGUI"; Title = "Dashboard GUI";    Script = "Core\DashboardGUI.ps1" }
    @{ Key = "TUI";          Title = "TUI (Start-Game)"; Script = "Start-Game.ps1" }
)

$script:StatusLabels = @{}

function Write-ReloadLog([string]$msg) {
    $line = "[{0}] {1}" -f [DateTime]::Now.ToString("yyyy-MM-dd HH:mm:ss"), $msg
    try { [System.IO.File]::AppendAllText($Global:ReloadLogPath, $line + [Environment]::NewLine, [System.Text.Encoding]::UTF8) } catch {}
    Write-Host $line
    try {
        if ($null -ne $txtLog) {
            $txtLog.AppendText($line + [Environment]::NewLine)
            $txtLog.SelectionStart = $txtLog.TextLength
            $txtLog.ScrollToCaret()
        }
    } catch {}
}

function Get-InstancesFor([string]$key, [string]$scriptRel) {
    $pattern = "*" + $scriptRel
    $found = @()
    try {
        $procs = Get-CimInstance Win32_Process -Filter "Name='powershell.exe' OR Name='pwsh.exe'" -ErrorAction Stop
        foreach ($p in $procs) {
            if ($p.ProcessId -eq $PID) { continue }
            if ($p.CommandLine -and $p.CommandLine -like $pattern) { $found += $p }
        }
    } catch {}
    if ($key -eq "MarketEngine" -and (Test-Path $Global:MeLockPath)) {
        try {
            $raw = [System.IO.File]::ReadAllText($Global:MeLockPath, [System.Text.Encoding]::UTF8).Trim()
            $lockPid = 0
            if ([int]::TryParse(($raw -split '\|')[0], [ref]$lockPid) -and $lockPid -gt 0 -and $lockPid -ne $PID) {
                $dup = $false
                foreach ($p in $found) { if ($p.ProcessId -eq $lockPid) { $dup = $true; break } }
                if (-not $dup) {
                    $alive = Get-Process -Id $lockPid -ErrorAction SilentlyContinue
                    if ($null -ne $alive) {
                        $stub = New-Object PSObject -Property @{ ProcessId = $lockPid }
                        $found += $stub
                    }
                }
            }
        } catch {}
    }
    return ,$found
}

function Start-ComponentScript([string]$scriptRel, [string[]]$extraArgs = @()) {
    $full = Join-Path $Global:RootPath $scriptRel
    $procArgs = @("-ExecutionPolicy", "Bypass", "-File", $full) + $extraArgs
    Start-Process -FilePath "powershell" -ArgumentList $procArgs -WorkingDirectory $Global:RootPath | Out-Null
}

function Stop-Instances([string]$key, [string]$scriptRel) {
    $instances = @(Get-InstancesFor $key $scriptRel)
    foreach ($p in $instances) {
        Write-ReloadLog ("STOP {0} PID {1}" -f $key, $p.ProcessId)
        try { Stop-Process -Id $p.ProcessId -Force -ErrorAction Stop } catch { Write-ReloadLog ("Gagal stop PID {0}: {1}" -f $p.ProcessId, $_.Exception.Message) }
    }
}

function Start-DashboardInstances {
    $c = $script:Components[4]
    $sel = @($clbProfiles.CheckedItems)
    if ($sel.Count -eq 0) {
        Start-ComponentScript $c.Script
        Write-ReloadLog ("START {0} (tanpa -ProfileName: pilih profil manual di jendela login)" -f $c.Key)
    } else {
        foreach ($name in $sel) {
            Start-ComponentScript $c.Script @("-ProfileName", [string]$name)
            Write-ReloadLog ("START {0} -Profile {1}" -f $c.Key, $name)
        }
    }
}

function Update-Status {
    foreach ($c in $script:Components) {
        $instances = @(Get-InstancesFor $c.Key $c.Script)
        $lbl = $script:StatusLabels[$c.Key]
        if ($instances.Count -gt 0) {
            $pids = ($instances | ForEach-Object { $_.ProcessId }) -join ", "
            $lbl.Text = ("{0}: JALAN ({1})" -f $c.Title, $pids)
            $lbl.ForeColor = [System.Drawing.Color]::FromArgb(0, 200, 100)
        } else {
            $lbl.Text = ("{0}: MATI" -f $c.Title)
            $lbl.ForeColor = [System.Drawing.Color]::FromArgb(255, 60, 60)
        }
    }
}

$form = New-Object System.Windows.Forms.Form
$form.Text = "ClickTycoonIdle - Restart Center"
$form.Size = New-Object System.Drawing.Size(520, 650)
$form.StartPosition = "CenterScreen"
$form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedSingle
$form.MaximizeBox = $false
$form.BackColor = [System.Drawing.Color]::FromArgb(24, 24, 28)
$form.ForeColor = [System.Drawing.Color]::FromArgb(220, 220, 225)

$lblTitle = New-Object System.Windows.Forms.Label
$lblTitle.Text = "Restart Center"
$lblTitle.Font = New-Object System.Drawing.Font("Segoe UI", 14, [System.Drawing.FontStyle]::Bold)
$lblTitle.ForeColor = [System.Drawing.Color]::FromArgb(0, 150, 255)
$lblTitle.Location = New-Object System.Drawing.Point(15, 10)
$lblTitle.AutoSize = $true
$form.Controls.Add($lblTitle)

$lblHint = New-Object System.Windows.Forms.Label
$lblHint.Text = "Deteksi instance yang berjalan, tutup paksa, lalu jalankan ulang."
$lblHint.Font = New-Object System.Drawing.Font("Segoe UI", 9)
$lblHint.ForeColor = [System.Drawing.Color]::Gray
$lblHint.Location = New-Object System.Drawing.Point(15, 42)
$lblHint.AutoSize = $true
$form.Controls.Add($lblHint)

$y = 75
foreach ($c in $script:Components) {
    $lbl = New-Object System.Windows.Forms.Label
    $lbl.Text = ("{0}: ..." -f $c.Title)
    $lbl.Font = New-Object System.Drawing.Font("Consolas", 10)
    $lbl.Location = New-Object System.Drawing.Point(15, $y)
    $lbl.Size = New-Object System.Drawing.Size(330, 22)
    $form.Controls.Add($lbl)
    $script:StatusLabels[$c.Key] = $lbl

    $btn = New-Object System.Windows.Forms.Button
    $btn.Text = "Restart"
    $btnY = $y - 3
    $btn.Location = New-Object System.Drawing.Point(355, $btnY)
    $btn.Size = New-Object System.Drawing.Size(120, 28)
    $btn.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btn.BackColor = [System.Drawing.Color]::FromArgb(36, 36, 42)
    $btn.ForeColor = [System.Drawing.Color]::White
    $btn.Add_Click({
        $c2 = $c
        $instances = @(Get-InstancesFor $c2.Key $c2.Script)
        foreach ($p in $instances) {
            Write-ReloadLog ("STOP {0} PID {1}" -f $c2.Key, $p.ProcessId)
            try { Stop-Process -Id $p.ProcessId -Force -ErrorAction Stop } catch { Write-ReloadLog ("Gagal stop PID {0}: {1}" -f $p.ProcessId, $_.Exception.Message) }
        }
        Start-Sleep -Seconds 2
        if ($c2.Key -eq "DashboardGUI") {
            Start-DashboardInstances
        } else {
            Start-ComponentScript $c2.Script
            Write-ReloadLog ("START {0}" -f $c2.Key)
        }
        Update-Status
    }.GetNewClosure())
    $form.Controls.Add($btn)

    $y += 34
}

$lblProf = New-Object System.Windows.Forms.Label
$lblProf.Text = "Profil DashboardGUI saat restart (centang = auto-login):"
$lblProf.Font = New-Object System.Drawing.Font("Segoe UI", 9)
$lblProf.AutoSize = $true
$profLabelY = $y + 4
$lblProf.Location = New-Object System.Drawing.Point(15, $profLabelY)
$form.Controls.Add($lblProf)
$y += 28

$clbProfiles = New-Object System.Windows.Forms.CheckedListBox
$clbProfiles.Location = New-Object System.Drawing.Point(15, $y)
$clbProfiles.Size = New-Object System.Drawing.Size(220, 95)
$clbProfiles.CheckOnClick = $true
$clbProfiles.BackColor = [System.Drawing.Color]::FromArgb(36, 36, 42)
$clbProfiles.ForeColor = [System.Drawing.Color]::FromArgb(220, 220, 225)
$profDir = Join-Path $Global:RootPath "Data\profiles"
if (Test-Path $profDir) {
    Get-ChildItem -Path $profDir -Filter "*.json" | Sort-Object Name | ForEach-Object { $clbProfiles.Items.Add($_.BaseName) | Out-Null }
}
$form.Controls.Add($clbProfiles)

$btnRestartAll = New-Object System.Windows.Forms.Button
$btnRestartAll.Text = "RESTART SEMUA"
$btnRestartAll.Location = New-Object System.Drawing.Point(255, $y)
$btnRestartAll.Size = New-Object System.Drawing.Size(220, 40)
$btnRestartAll.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnRestartAll.BackColor = [System.Drawing.Color]::FromArgb(0, 150, 255)
$btnRestartAll.ForeColor = [System.Drawing.Color]::White
$btnRestartAll.Font = New-Object System.Drawing.Font("Segoe UI", 11, [System.Drawing.FontStyle]::Bold)
$btnRestartAll.Add_Click({
    $confirm = [System.Windows.Forms.MessageBox]::Show(
        "Semua instance akan ditutup PAKSA lalu dijalankan ulang.`n`nProgres sejak save terakhir tiap profil bisa hilang beberapa detik.`n`nLanjutkan?",
        "Konfirmasi Restart Semua",
        [System.Windows.Forms.MessageBoxButtons]::YesNo,
        [System.Windows.Forms.MessageBoxIcon]::Warning)
    if ($confirm -ne [System.Windows.Forms.DialogResult]::Yes) { return }
    Write-ReloadLog "=== RESTART SEMUA dimulai ==="
    foreach ($c in $script:Components) {
        Stop-Instances $c.Key $c.Script
    }
    Start-Sleep -Seconds 3
    for ($i = 0; $i -lt 4; $i++) {
        $c = $script:Components[$i]
        Start-ComponentScript $c.Script
        Write-ReloadLog ("START {0}" -f $c.Key)
    }
    Start-DashboardInstances
    $cTui = $script:Components[5]
    Start-ComponentScript $cTui.Script
    Write-ReloadLog ("START {0} (pilih profil di menu)" -f $cTui.Key)
    Write-ReloadLog "=== RESTART SEMUA selesai ==="
    Update-Status
})
$form.Controls.Add($btnRestartAll)
$y += 110

$btnRefresh = New-Object System.Windows.Forms.Button
$btnRefresh.Text = "Refresh Status"
$btnRefresh.Location = New-Object System.Drawing.Point(15, $y)
$btnRefresh.Size = New-Object System.Drawing.Size(120, 30)
$btnRefresh.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnRefresh.BackColor = [System.Drawing.Color]::FromArgb(36, 36, 42)
$btnRefresh.ForeColor = [System.Drawing.Color]::White
$btnRefresh.Add_Click({ Update-Status })
$form.Controls.Add($btnRefresh)

$txtLog = New-Object System.Windows.Forms.RichTextBox
$logY = $y + 38
$txtLog.Location = New-Object System.Drawing.Point(15, $logY)
$txtLog.Size = New-Object System.Drawing.Size(465, 140)
$txtLog.ReadOnly = $true
$txtLog.BackColor = [System.Drawing.Color]::Black
$txtLog.ForeColor = [System.Drawing.Color]::LimeGreen
$txtLog.Font = New-Object System.Drawing.Font("Consolas", 8)
$form.Controls.Add($txtLog)

$form.Add_Shown({
    Update-Status
    if (Test-Path $Global:ReloadLogPath) {
        try {
            Get-Content $Global:ReloadLogPath -Tail 30 -ErrorAction Stop | ForEach-Object { $txtLog.AppendText($_ + [Environment]::NewLine) }
            $txtLog.SelectionStart = $txtLog.TextLength
            $txtLog.ScrollToCaret()
        } catch {}
    }
})

Write-ReloadLog "Restart Center dibuka"
$form.ShowDialog() | Out-Null
