# ReloadGUI.ps1 - Restart Center ClickTycoonIdle (matikan aman 1 klik + restart semua instance)
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

if (-not ([System.Management.Automation.PSTypeName]'Win32.ConsoleCtrl').Type) {
    Add-Type -Namespace Win32 -Name ConsoleCtrl -MemberDefinition @'
    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern bool FreeConsole();
    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern bool AttachConsole(uint dwProcessId);
    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern bool GenerateConsoleCtrlEvent(uint dwCtrlEvent, uint dwProcessGroupId);
    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern bool SetConsoleCtrlHandler(IntPtr handler, bool add);
'@
}

if (-not ([System.Management.Automation.PSTypeName]'Win32.ConsoleWindow').Type) {
    Add-Type -Namespace Win32 -Name ConsoleWindow -MemberDefinition @'
    [DllImport("kernel32.dll")]
    public static extern IntPtr GetConsoleWindow();
    [DllImport("user32.dll")]
    public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
    [DllImport("kernel32.dll")]
    public static extern int GetConsoleProcessList(int[] processList, int processCount);
'@
}
# Pastikan berjalan elevated (setara instance game) - tanpa ini WMI tak bisa membaca
# CommandLine proses yang elevated dan stop/deteksi akan gagal senyap.
if ($env:OS -eq "Windows_NT") {
    $identity = [System.Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object System.Security.Principal.WindowsPrincipal($identity)
    if (-not $principal.IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator)) {
        try {
            Start-Process powershell -Verb RunAs -WindowStyle Hidden -ArgumentList @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", $PSCommandPath) | Out-Null
            exit
        } catch {
            Write-Host "Gagal menjalankan sebagai Administrator: $($_.Exception.Message)" -ForegroundColor Red
            Write-Host "Tutup jendela ini, lalu jalankan ulang dari console Administrator."
            Start-Sleep -Seconds 5
            exit 1
        }
    }
}

try {
    $cw = [Win32.ConsoleWindow]::GetConsoleWindow()
    if ($cw -ne [IntPtr]::Zero) {
        $clBuf = New-Object int[] 16
        $clCount = [Win32.ConsoleWindow]::GetConsoleProcessList($clBuf, 16)
        if ($clCount -le 1) {
            [Win32.ConsoleWindow]::ShowWindow($cw, 0) | Out-Null
        }
    }
} catch {}

# Proteksi ekstra: console milik proses GUI sendiri di-set ABAIKAN Ctrl+C - sinyal
# siar dari proses lain tidak akan pernah menghentikan pipeline GUI (GUI ditutup
# lewat jendela, bukan Ctrl+C).
try { [Win32.ConsoleCtrl]::SetConsoleCtrlHandler([IntPtr]::Zero, $true) | Out-Null } catch {}

# --- SINGLETON: hanya SATU instance Restart Center (hanya TUI Start-Game yang boleh multi-instance) ---
$script:InstLockPath = Join-Path $PSScriptRoot "Data\reloadgui.lock"
$_dataDir = Split-Path -Parent $script:InstLockPath
if (-not (Test-Path $_dataDir)) { try { New-Item -ItemType Directory -Path $_dataDir | Out-Null } catch {} }
try {
    $script:InstLock = [System.IO.File]::Open($script:InstLockPath, [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
    try { [System.IO.File]::WriteAllText($script:InstLockPath, "$PID") } catch {}
} catch {
    $holder = ""
    try { $holder = [System.IO.File]::ReadAllText($script:InstLockPath).Trim() } catch {}
    if ($holder -eq "") { $holder = "tidak diketahui" }
    try { [System.Windows.Forms.MessageBox]::Show("Restart Center sudah berjalan (PID $holder). Hanya satu instance yang diizinkan.", "Sudah Berjalan") | Out-Null } catch { Write-Host "[Restart Center] Sudah berjalan (PID $holder)" }
    exit 1
}

$Global:RootPath = Split-Path -Parent $PSScriptRoot
$Global:ReloadLogPath = Join-Path $Global:RootPath "Data\reload.log"
$Global:MeLockPath = Join-Path $Global:RootPath "Data\market_engine.lock"
$Global:MePidPath = Join-Path $Global:RootPath "Data\market_engine.pid"
$Global:ServerLockPath = Join-Path $Global:RootPath "Data\server.lock"
. (Join-Path $PSScriptRoot "..\Modules\MarketEngineControl.ps1")

# Stempel versi build - tampil di judul jendela & log "Restart Center dibuka".
# Naikkan setiap kali ReloadGUI diubah, supaya jendela basi (dibuka sebelum git pull,
# masih memuat kode lama di memori) mudah dikenali dari log.
$script:RcVersion = "1.8"

$script:Components = @(
    @{ Key = "MarketEngine"; Title = "Market Engine (Web API tergabung)"; Script = "Core\MarketEngine.ps1"; Window = "Hidden" }
    @{ Key = "ServerGUI";    Title = "Server Monitor";   Script = "Core\ServerGUI.ps1";    Window = "Hidden" }
    @{ Key = "AdminGUI";     Title = "Admin GUI";        Script = "Core\AdminGUI.ps1";     Window = "Hidden" }
    @{ Key = "DashboardGUI"; Title = "Dashboard GUI";    Script = "Core\DashboardGUI.ps1"; Window = "Hidden" }
    @{ Key = "TUI";          Title = "TUI (Start-Game)"; Script = "Start-Game.ps1";        Window = "Minimized" }
)

# Server web TERGABUNG dalam proses Market Engine (thread runspace, port 9000) -
# tidak ada lagi proses Server terpisah; Core = 1 proses.
$script:DisplayGroups = @(
    @{ Key = "Core";         Title = "Core (ME + Web API)"; Members = @("MarketEngine") }
    @{ Key = "ServerGUI";    Title = "Server Monitor";     Members = @("ServerGUI") }
    @{ Key = "AdminGUI";     Title = "Admin GUI";          Members = @("AdminGUI") }
    @{ Key = "DashboardGUI"; Title = "Dashboard GUI";      Members = @("DashboardGUI") }
    @{ Key = "TUI";          Title = "TUI (Start-Game)";   Members = @("TUI") }
)
$script:GroupLabels = @{}

$script:WarnedBadWmi = $false
$script:ReloadInstanceStartTimes = @{}

# Peta PID -> nama profil aktif (GUI/TUI) dari lock profil Data\profiles\*.lock.
# Format isi lock (dibuat Lock-GuiProfile/Acquire-ProfileLock): "PID|host|waktu|GUID|GUI|TUI"
# PID divalidasi masih hidup -> lock usil (crash) tidak menghasilkan tag palsu.
function Get-ProfileOwnerMap {
    $map = @{}
    $dir = Join-Path $Global:RootPath "Data\profiles"
    if (-not (Test-Path $dir)) { return $map }
    try {
        $files = @(Get-ChildItem -Path $dir -Filter "*.lock" -ErrorAction Stop)
        foreach ($f in $files) {
            $raw = ""
            try { $raw = [System.IO.File]::ReadAllText($f.FullName, [System.Text.Encoding]::UTF8).Trim() } catch { continue }
            $parts = $raw -split '\|'
            if ($parts.Count -lt 5) { continue }
            $lockPid = 0
            if (-not [int]::TryParse($parts[0], [ref]$lockPid) -or $lockPid -le 0 -or $lockPid -eq $PID) { continue }
            $alive = $false
            try { $alive = ($null -ne (Get-Process -Id $lockPid -ErrorAction SilentlyContinue)) } catch {}
            if (-not $alive) { continue }
            $map[$lockPid] = [System.IO.Path]::GetFileNameWithoutExtension($f.Name)
        }
    } catch {}
    return $map
}

# Tag profil utk satu entri instance: utamakan peta lock profil, fallback properti
# Profile (diekstrak dari judul jendela di kanal B). Return "" bila tidak ada profil.
function Get-InstProfileTag([hashtable]$map, $inst) {
    $iPid = 0
    try { $iPid = [int]$inst.ProcessId } catch { $iPid = 0 }
    if ($iPid -gt 0 -and $map.ContainsKey($iPid)) { return [string]$map[$iPid] }
    $pp = $inst.PSObject.Properties['Profile']
    if ($null -ne $pp -and ([string]$pp.Value) -ne "") { return [string]$pp.Value }
    return ""
}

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

function Test-ReloadProcessTarget {
    param([int]$ProcessId, [string]$ScriptRel, [long]$StartTimeTicks)

    if ($ProcessId -le 0 -or $ProcessId -eq $PID -or $StartTimeTicks -le 0) { return $false }
    $process = Get-Process -Id $ProcessId -ErrorAction SilentlyContinue
    if ($null -eq $process) { return $false }
    if ($process.ProcessName -ne "powershell" -and $process.ProcessName -ne "pwsh") { return $false }
    try {
        if ($process.StartTime.Ticks -ne $StartTimeTicks) { return $false }
    } catch { return $false }
    if ([string]::IsNullOrWhiteSpace($ScriptRel)) { return $false }
    $commandLine = ""
    try {
        $owner = Get-CimInstance Win32_Process -Filter "ProcessId = $ProcessId" -ErrorAction Stop
        if ($null -ne $owner) { $commandLine = [string]$owner.CommandLine }
    } catch { return $false }
    if ([string]::IsNullOrWhiteSpace($commandLine)) { return $false }
    return ($commandLine -like ("*" + $ScriptRel))
}

function Get-InstancesFor([string]$key, [string]$scriptRel, [object[]]$procs = $null) {
    $pattern = "*" + $scriptRel
    $found = @()
    # Kanal A: WMI/CIM via CommandLine. Di beberapa kondisi WMI tidak sehat dan
    # mengembalikan entri dengan CommandLine tapi ProcessId null - entri itu dibuang.
    # $procs boleh diisi penelepon (satu query WMI untuk semua komponen, hemat waktu).
    if ($null -eq $procs) {
        try {
            $procs = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe' OR Name='pwsh.exe'" -ErrorAction Stop)
        } catch { $procs = @() }
    }
    try {
        foreach ($p in $procs) {
            if ($null -eq $p.ProcessId -or [int]$p.ProcessId -le 0) {
                if (-not $script:WarnedBadWmi) {
                    Write-ReloadLog "PERINGATAN: WMI mengembalikan entri proses tanpa PID (deteksi WMI tidak sehat) - beralih ke kanal alternatif: judul jendela / lock file"
                    $script:WarnedBadWmi = $true
                }
                continue
            }
            if ($p.ProcessId -eq $PID) { continue }
            if ($p.CommandLine -and $p.CommandLine -like $pattern) { $found += $p }
        }
    } catch {}
    # Kanal B: judul jendela via Get-Process (tidak tergantung WMI) untuk komponen berjendela
    $titlePats = @()
    if ($key -eq "DashboardGUI") { $titlePats = @("*- Dashboard (*", "Pilih Profil - ClickTycoonIdle*") }
    elseif ($key -eq "AdminGUI") { $titlePats = @("Admin ClickTycoonIdle*") }
    elseif ($key -eq "ServerGUI") { $titlePats = @("*Server Monitor") }
    elseif ($key -eq "TUI") { $titlePats = @("ClickTycoonIdle - TUI*") }
    if ($titlePats.Count -gt 0) {
        try {
            $gps = Get-Process -Name powershell, pwsh -ErrorAction SilentlyContinue
            foreach ($gp in $gps) {
                if ($null -eq $gp.Id -or $gp.Id -eq $PID) { continue }
                if ([string]::IsNullOrEmpty($gp.MainWindowTitle)) { continue }
                foreach ($tp in $titlePats) {
                    if ($gp.MainWindowTitle -like $tp) {
                        $dup = $false
                        foreach ($p in $found) { if ([int]$p.ProcessId -eq $gp.Id) { $dup = $true; break } }
                        if (-not $dup) {
                            # Ekstrak nama profil dari judul, mis. "... - Dashboard (ayah3)", "... - TUI (ayah2)"
                            $profName = ""
                            try { if ($gp.MainWindowTitle -match '\(([^)]+)\)\s*$') { $profName = $Matches[1] } } catch {}
                            $found += (New-Object PSObject -Property @{ ProcessId = $gp.Id; Profile = $profName })
                        }
                        break
                    }
                }
            }
        } catch {}
    }
    # Kanal C: lock file berisi PID (MarketEngine, Server)
    $lockPath = $null
    if ($key -eq "MarketEngine") { $lockPath = $Global:MeLockPath }
    elseif ($key -eq "Server") { $lockPath = $Global:ServerLockPath }
    if ($null -ne $lockPath -and (Test-Path $lockPath)) {
        $raw = ""
        $lockHeld = $false
        try { $raw = [System.IO.File]::ReadAllText($lockPath, [System.Text.Encoding]::UTF8).Trim() } catch { $lockHeld = $true }
        if ($lockHeld) {
            # File lock TIDAK bisa dibaca = sedang dipegang eksklusif (FileShare.None)
            # oleh proses HIDUP - komponen pasti jalan walau PID tidak terbaca
            # (kasus: ME lama dengan bug lock kosong). Tandai dengan PID -1.
            $dupHeld = $false
            foreach ($p in $found) { if ([int]$p.ProcessId -eq -1) { $dupHeld = $true; break } }
            if (-not $dupHeld) { $found += (New-Object PSObject -Property @{ ProcessId = -1 }) }
        } else {
            $lockIdentity = Read-MarketEngineControlIdentity -Path $lockPath
            if ($null -ne $lockIdentity) {
                $lockParts = $lockIdentity -split '\|'
                $lockPid = 0
                $lockTicks = 0L
                if ([int]::TryParse($lockParts[0], [ref]$lockPid) -and
                    [long]::TryParse($lockParts[1], [ref]$lockTicks) -and
                    $lockPid -gt 0 -and $lockPid -ne $PID) {
                    if (Test-ReloadProcessTarget -ProcessId $lockPid -ScriptRel $scriptRel -StartTimeTicks $lockTicks) {
                        $dup = $false
                        foreach ($p in $found) { if ([int]$p.ProcessId -eq $lockPid) { $dup = $true; break } }
                        if (-not $dup) {
                            $found += (New-Object PSObject -Property @{ ProcessId = $lockPid; Profile = ""; StartTimeTicks = $lockTicks })
                        }
                    } else {
                        Write-ReloadLog ("DIAG {0}: identitas lock file tidak cocok; entri diabaikan" -f $key)
                    }
                }
            } elseif ($raw.Length -gt 0) {
                Write-ReloadLog ("DIAG {0}: lock file PID-only diabaikan untuk target stop; gunakan sidecar/WMI" -f $key)
            }
        }
    }
    # Kanal C2: sidecar PID (Data\market_engine.pid) - file BIASA yang selalu
    # bisa dibaca, ditulis ME saat lock didapat (format PID|StartTimeTicks).
    # Lock file (FileShare.None) tidak bisa dibaca selama ME hidup, jadi kasus
    # "HIDUP (lock terkunci) tapi PID tidak terbaca" kini teratasi tanpa WMI.
    # StartTimeTicks divalidasi supaya PID yang sudah didaur-ulang Windows
    # untuk proses lain tidak menjadi sasaran Stop yang salah.
    if ($key -eq "MarketEngine" -and (Test-Path $Global:MePidPath)) {
        $pidRaw = ""
        try { $pidRaw = [System.IO.File]::ReadAllText($Global:MePidPath, [System.Text.Encoding]::UTF8).Trim() } catch { $pidRaw = "" }
        $pidParts = $pidRaw -split '\|'
        $sidePid = 0
        if ([int]::TryParse($pidParts[0], [ref]$sidePid) -and $sidePid -gt 0 -and $sidePid -ne $PID) {
            $dup = $false
            foreach ($p in $found) { if ([int]$p.ProcessId -eq $sidePid) { $dup = $true; break } }
            if (-not $dup) {
                $alive = Get-Process -Id $sidePid -ErrorAction SilentlyContinue
                if ($null -ne $alive -and ($alive.ProcessName -eq "powershell" -or $alive.ProcessName -eq "pwsh")) {
                    $matchOk = $false
                    if ($pidParts.Count -ge 2) {
                        $stTicks = 0L
                        if ([long]::TryParse($pidParts[1], [ref]$stTicks)) {
                            try { $matchOk = ($alive.StartTime.Ticks -eq $stTicks) } catch { $matchOk = $false }
                        }
                    }
                    if ($matchOk) {
                        $found += (New-Object PSObject -Property @{ ProcessId = $sidePid; Profile = "" })
                    } else {
                        Write-ReloadLog ("DIAG: market_engine.pid berisi PID " + $sidePid + " tapi StartTime tidak cocok (PID daur-ulang?) - diabaikan")
                    }
                }
            }
        }
    }
    # Kanal D: pemilik port 9000 via Get-NetTCPConnection (TIDAK tergantung WMI).
    # Sejak PR #140 server web (port 9000) hidup di dalam proses MarketEngine -
    # siapa pun yang mendengarkan port 9000 itulah proses Core (ME, atau
    # Server.ps1 standalone yang memakai port sama). Ini menyelamatkan deteksi
    # saat WMI tidak sehat sehingga ME tetap bisa di-Matikan/Restart dengan PID nyata.
    if ($key -eq "MarketEngine") {
        try {
            $conns = @(Get-NetTCPConnection -LocalPort 9000 -State Listen -ErrorAction Stop)
            foreach ($cn in $conns) {
                $ownPid = 0
                try { $ownPid = [int]$cn.OwningProcess } catch { $ownPid = 0 }
                if ($ownPid -le 0 -or $ownPid -eq $PID) { continue }
                $dup = $false
                foreach ($p in $found) { if ([int]$p.ProcessId -eq $ownPid) { $dup = $true; break } }
                if ($dup) { continue }
                $ownerProcess = $null
                try { $ownerProcess = Get-CimInstance Win32_Process -Filter "ProcessId = $ownPid" -ErrorAction Stop } catch { }
                if ($null -eq $ownerProcess -or [string]::IsNullOrWhiteSpace([string]$ownerProcess.CommandLine)) { continue }
                if ($ownerProcess.CommandLine -notlike $pattern) { continue }
                $alive = Get-Process -Id $ownPid -ErrorAction SilentlyContinue
                if ($null -ne $alive -and ($alive.ProcessName -eq "powershell" -or $alive.ProcessName -eq "pwsh")) {
                    $found += (New-Object PSObject -Property @{ ProcessId = $ownPid; Profile = "" })
                }
            }
        } catch {}
    }
    # HARDENING: buang entri null/tanpa PID dari hasil deteksi. Tanpa ini, satu elemen
    # $null di array membuat Update-Status menampilkan JALAN (PID?) padahal handler
    # Matikan/MATIKAN SEMUA melewatinya - status layar vs aksi jadi kontradiktif.
    $valid = New-Object System.Collections.Generic.List[object]
    foreach ($p in $found) {
        if ($null -eq $p) {
            Write-ReloadLog ("DIAG {0}: entri null dibuang dari hasil deteksi" -f $key)
            continue
        }
        $vPid = 0
        try { $vPid = [int]$p.ProcessId } catch { $vPid = 0 }
        if ($vPid -eq 0) {
            Write-ReloadLog ("DIAG {0}: entri tanpa PID valid dibuang (tipe: {1})" -f $key, $p.GetType().Name)
            continue
        }
        $valid.Add($p)
    }
    $script:ReloadInstanceStartTimes = @{}
    foreach ($p in $valid) {
        $registerPid = 0
        try { $registerPid = [int]$p.ProcessId } catch { }
        if ($registerPid -le 0) { continue }
        try { $script:ReloadInstanceStartTimes[$registerPid] = (Get-Process -Id $registerPid -ErrorAction Stop).StartTime.Ticks } catch { }
    }
    # Bila sudah ada entri dengan PID nyata (> 0), entri "lock terkunci" (PID -1)
    # redundan - buang supaya handler tidak menulis SKIP noise padahal PID sebenarnya ada.
    $hasReal = $false
    foreach ($p in $valid) { if ([int]$p.ProcessId -gt 0) { $hasReal = $true; break } }
    if ($hasReal) {
        $out = New-Object System.Collections.Generic.List[object]
        foreach ($p in $valid) { if ([int]$p.ProcessId -ne -1) { $out.Add($p) } }
        return $out.ToArray()
    }
    return $valid.ToArray()
}

function Start-ComponentScript([string]$scriptRel, [string[]]$extraArgs = @(), [string]$windowMode = "Normal") {
    if ([string]::IsNullOrEmpty($scriptRel)) { Write-ReloadLog "START dilewati: nama script kosong"; return }
    $full = Join-Path $Global:RootPath $scriptRel
    $procArgs = @("-ExecutionPolicy", "Bypass", "-File", $full) + $extraArgs
    if ($windowMode -eq "Hidden") { $procArgs = @("-WindowStyle", "Hidden") + $procArgs }
    elseif ($windowMode -eq "Minimized") { $procArgs = @("-WindowStyle", "Minimized") + $procArgs }
    Start-Process -FilePath "powershell" -ArgumentList $procArgs -WorkingDirectory $Global:RootPath | Out-Null
}

function Stop-InstancesForce([string]$key, [string]$scriptRel) {
    $instances = @(Get-InstancesFor $key $scriptRel)
    $targetPids = @()
    $failed = $false
    foreach ($p in $instances) {
        if ($null -eq $p -or $null -eq $p.ProcessId -or [int]$p.ProcessId -le 0) {
            $failed = $true
            if ($null -ne $p -and [int]$p.ProcessId -eq -1) {
                Write-ReloadLog ("SKIP {0}: komponen HIDUP (lock terkunci) tapi PID tidak terbaca - matikan manual via Task Manager bila perlu" -f $key)
            } else {
                Write-ReloadLog ("SKIP {0}: entri proses tanpa PID valid (tipe entri: {1})" -f $key, $(if ($null -ne $p) { $p.GetType().Name } else { "null" }))
            }
            continue
        }
        $targetPid = [int]$p.ProcessId
        $expectedTicks = 0L
        if ($script:ReloadInstanceStartTimes.ContainsKey($targetPid)) {
            $expectedTicks = [long]$script:ReloadInstanceStartTimes[$targetPid]
        }
        $identityOk = ($expectedTicks -gt 0 -and (Test-ReloadProcessTarget -ProcessId $targetPid -ScriptRel $scriptRel -StartTimeTicks $expectedTicks))
        if ($key -eq "MarketEngine") {
            $sidecarIdentity = Read-MarketEngineControlIdentity -Path $Global:MePidPath
            $expectedIdentity = ConvertTo-MarketEngineInstanceIdentity -ProcessId $targetPid -StartTimeTicks $expectedTicks
            if ($null -eq $sidecarIdentity -or $null -eq $expectedIdentity -or $sidecarIdentity -cne $expectedIdentity) { $identityOk = $false }
        }
        if (-not $identityOk) {
            Write-ReloadLog ("SKIP {0} PID {1}: identitas proses/sidecar tidak cocok; force-stop dibatalkan" -f $key, $targetPid)
            $failed = $true
            continue
        }
        $targetPids += $targetPid
        Write-ReloadLog ("STOP (paksa) {0} PID {1}" -f $key, $targetPid)
        try { Stop-Process -Id $targetPid -Force -ErrorAction Stop } catch {
            Write-ReloadLog ("Gagal stop PID {0}: {1}" -f $targetPid, $_.Exception.Message)
            $failed = $true
        }
    }
    $deadline = [DateTime]::UtcNow.AddSeconds(5)
    while ($targetPids.Count -gt 0 -and [DateTime]::UtcNow -lt $deadline) {
        $remaining = @()
        foreach ($targetPid in $targetPids) {
            $gp = Get-Process -Id $targetPid -ErrorAction SilentlyContinue
            if ($null -eq $gp) { continue }
            $expectedTicks = 0L
            if ($script:ReloadInstanceStartTimes.ContainsKey($targetPid)) {
                $expectedTicks = [long]$script:ReloadInstanceStartTimes[$targetPid]
            }
            if ($expectedTicks -le 0) { $remaining += $targetPid; continue }
            try {
                if ($gp.StartTime.Ticks -ne $expectedTicks) { $failed = $true; continue }
            } catch { $remaining += $targetPid; continue }
            $remaining += $targetPid
        }
        $targetPids = $remaining
        if ($targetPids.Count -gt 0) { Start-Sleep -Milliseconds 100 }
    }
    if ($targetPids.Count -gt 0) { $failed = $true }
    return (-not $failed)
}

function Invoke-GracefulConsoleStop([int]$targetPid) {
    # Kirim Ctrl+C ke target lewat PROSES PEMBANTU sekali-pakai (hidden, disposable).
    # GenerateConsoleCtrlEvent(0,0) menyiarkan ke SEMUA proses yang menempel di konsol
    # target - termasuk proses pengirim. Bila dikirim langsung dari proses GUI ini,
    # pipeline PowerShell milik GUI ikut terhenti ("The pipeline has been stopped"
    # -> dialog exception WinForms). Proses pembantu justru boleh terhenti, jadi GUI aman.
    try {
        $helper = @'
Add-Type -Namespace W -Name C -MemberDefinition "[DllImport(""kernel32.dll"")] public static extern bool FreeConsole(); [DllImport(""kernel32.dll"")] public static extern bool AttachConsole(uint p); [DllImport(""kernel32.dll"")] public static extern bool GenerateConsoleCtrlEvent(uint e, uint g); [DllImport(""kernel32.dll"")] public static extern bool SetConsoleCtrlHandler(IntPtr h, bool a);" -ErrorAction SilentlyContinue
[W.C]::FreeConsole() | Out-Null
if ([W.C]::AttachConsole([uint32]__TARGETPID__)) {
    [W.C]::SetConsoleCtrlHandler([IntPtr]::Zero, $true) | Out-Null
    [W.C]::GenerateConsoleCtrlEvent(0, 0) | Out-Null
    Start-Sleep -Milliseconds 300
}
'@
        $helper = $helper.Replace("__TARGETPID__", [string]$targetPid)
        $enc = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($helper))
        $hp = Start-Process -FilePath "powershell" -ArgumentList @("-NoProfile", "-ExecutionPolicy", "Bypass", "-EncodedCommand", $enc) -WindowStyle Hidden -PassThru -ErrorAction Stop
        try { $null = $hp.WaitForExit(5000) } catch {}
        return $true
    } catch {}
    # TIDAK ada fallback broadcast dari proses ini: GenerateConsoleCtrlEvent menyiarkan
    # ke semua proses di konsol target termasuk pengirim, dan pipeline PowerShell GUI
    # tidak bisa dilindungi setia (sumber alert "The pipeline has been stopped").
    # Bila proses pembantu gagal dibuat, anggap gagal -> pemanggil melapor utk tutup manual.
    return $false
}

function Send-MarketEngineStopRequest([int]$targetPid, [object]$process) {
    try {
        $startTicks = $process.StartTime.Ticks
        $identity = ConvertTo-MarketEngineInstanceIdentity -ProcessId $targetPid -StartTimeTicks $startTicks
        $sidecarIdentity = Read-MarketEngineControlIdentity -Path $Global:MePidPath
        if ($null -eq $identity -or $null -eq $sidecarIdentity -or $sidecarIdentity -cne $identity) {
            Write-ReloadLog ("MarketEngine PID {0}: identitas sidecar tidak cocok; stop request dilewati" -f $targetPid)
            return $false
        }
        $stopPath = Get-MarketEngineStopRequestPath -DataDirectory (Join-Path $Global:RootPath "Data") -ProcessId $targetPid -StartTimeTicks $startTicks
        if ($null -eq $stopPath) {
            Write-ReloadLog ("MarketEngine PID {0}: path stop request tidak valid" -f $targetPid)
            return $false
        }
        $written = Write-MarketEngineControlFile -Path $stopPath -ProcessId $targetPid -StartTimeTicks $startTicks
        if (-not $written) {
            Write-ReloadLog ("MarketEngine PID {0}: stop request gagal ditulis; fallback console/jendela digunakan" -f $targetPid)
            return $false
        }
        Write-ReloadLog ("STOP (aman) MarketEngine PID {0} via stop request beridentitas" -f $targetPid)
        return $true
    } catch {
        Write-ReloadLog ("MarketEngine PID {0}: stop request gagal: {1}" -f $targetPid, $_.Exception.Message)
        return $false
    }
}

function Send-GracefulStop([string]$key, [object]$inst) {
    $targetPid = [int]$inst.ProcessId
    $gp = Get-Process -Id $targetPid -ErrorAction SilentlyContinue
    if ($null -eq $gp) {
        Write-ReloadLog ("{0} PID {1} sudah berhenti" -f $key, $targetPid)
        return
    }
    $expectedTicks = 0L
    if ($script:ReloadInstanceStartTimes.ContainsKey($targetPid)) {
        $expectedTicks = [long]$script:ReloadInstanceStartTimes[$targetPid]
    }
    if ($expectedTicks -gt 0) {
        try {
            if ($gp.StartTime.Ticks -ne $expectedTicks) {
                Write-ReloadLog ("{0} PID {1}: StartTime berubah; aksi dilewati" -f $key, $targetPid)
                return
            }
        } catch {
            Write-ReloadLog ("{0} PID {1}: StartTime tidak dapat divalidasi; aksi dilewati" -f $key, $targetPid)
            return
        }
    }
    if ($key -eq "TUI") {
        # TUI punya cleanup try/finally di Start-Engine (auto-save + lepas kunci profil);
        # sinyal Ctrl+C menghentikan script dan finally tetap dijalankan PowerShell.
        $ok = Invoke-GracefulConsoleStop $targetPid
        if ($ok) {
            Write-ReloadLog ("CTRL+C (aman) dikirim ke TUI PID {0} (auto-save jalan via finally)" -f $targetPid)
        } else {
            Write-ReloadLog ("TUI PID {0}: tidak bisa dikirim sinyal aman. Tekan Q di jendelanya." -f $targetPid)
        }
        try {
            Start-Sleep -Milliseconds 800
            $gp2 = Get-Process -Id $targetPid -ErrorAction SilentlyContinue
            if ($null -ne $gp2 -and $gp2.MainWindowHandle -ne [IntPtr]::Zero) {
                $null = $gp2.CloseMainWindow()
                Write-ReloadLog ("CLOSE (aman) TUI PID {0} via jendela" -f $targetPid)
            }
        } catch {}
        return
    }
    if ($key -eq "MarketEngine") {
        $stopSent = Send-MarketEngineStopRequest -targetPid $targetPid -process $gp
        if ($stopSent) { return }
        Write-ReloadLog ("MarketEngine PID {0}: stop request tidak tervalidasi; fallback jendela/console dilewati" -f $targetPid)
        return
    }
    if ($gp.MainWindowHandle -ne [IntPtr]::Zero) {
        try {
            $null = $gp.CloseMainWindow()
            Write-ReloadLog ("CLOSE (aman) {0} PID {1} via jendela" -f $key, $targetPid)
            return
        } catch {}
    }
    $ok = Invoke-GracefulConsoleStop $targetPid
    if ($ok) {
        Write-ReloadLog ("CTRL+C (aman) dikirim ke {0} PID {1}" -f $key, $targetPid)
    } else {
        Write-ReloadLog ("{0} PID {1}: tidak bisa dikirim sinyal aman (tutup manual / paksa)" -f $key, $targetPid)
    }
}

function Wait-InstancesExit([int[]]$pids, [int]$timeoutSec) {
    $remaining = @()
    for ($i = 0; $i -lt $timeoutSec; $i++) {
        Start-Sleep -Seconds 1
        $remaining = @()
        foreach ($tp in $pids) {
            $gp = Get-Process -Id $tp -ErrorAction SilentlyContinue
            if ($null -eq $gp) { continue }
            $expectedTicks = 0L
            if ($script:ReloadInstanceStartTimes.ContainsKey($tp)) {
                $expectedTicks = [long]$script:ReloadInstanceStartTimes[$tp]
            }
            if ($expectedTicks -gt 0) {
                try {
                    if ($gp.StartTime.Ticks -ne $expectedTicks) {
                        Write-ReloadLog ("PID {0}: identity berubah; instance lama sudah berhenti" -f $tp)
                        continue
                    }
                } catch { $remaining += $tp; continue }
            }
            $remaining += $tp
        }
        if ($remaining.Count -eq 0) { break }
    }
    return $remaining
}

function Start-DashboardInstances {
    # Cari berdasarkan KEY (bukan indeks) - urutan Components berubah saat "Server"
    # digabung ke MarketEngine (PR #140) sehingga indeks lama [4] menunjuk TUI.
    $c = $null
    foreach ($cc in $script:Components) { if ($cc.Key -eq "DashboardGUI") { $c = $cc; break } }
    if ($null -eq $c) { Write-ReloadLog "START DashboardGUI dilewati: definisi komponen tidak ditemukan"; return }
    $sel = @($clbProfiles.CheckedItems)
    if ($sel.Count -eq 0) {
        Start-ComponentScript $c.Script @() "Hidden"
        Write-ReloadLog ("START {0} (tanpa -ProfileName: pilih profil manual di jendela login)" -f $c.Key)
    } else {
        foreach ($name in $sel) {
            Start-ComponentScript $c.Script @("-ProfileName", [string]$name) "Hidden"
            Write-ReloadLog ("START {0} -ProfileName {1}" -f $c.Key, $name)
        }
    }
}

function Update-Status {
    # Satu query WMI dipakai bersama untuk semua komponen (hemat waktu saat WMI lambat)
    $sharedProcs = $null
    try { $sharedProcs = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe' OR Name='pwsh.exe'" -ErrorAction Stop) } catch { $sharedProcs = @() }
    $instBy = @{}
    foreach ($c in $script:Components) {
        $instBy[$c.Key] = @(Get-InstancesFor $c.Key $c.Script $sharedProcs)
    }
    $profMap = Get-ProfileOwnerMap
    foreach ($g in $script:DisplayGroups) {
        $lbl = $script:GroupLabels[$g.Key]
        # Semantik status per anggota:
        #   JALAN      = ada entri dengan PID valid (> 0) dan proses terdeteksi
        #   JALAN?     = hanya entri lock terkunci (PID -1) - proses kemungkinan hidup,
        #                tapi PID tidak terbaca -> TIDAK boleh hijau (menyesatkan)
        #   MATI       = tidak ada entri sama sekali
        $jalanMembers = 0
        $lockMembers = 0
        $alivePids = @()
        $profTags = @()
        foreach ($mKey in $g.Members) {
            $hasPid = $false
            $hasLock = $false
            foreach ($p in $instBy[$mKey]) {
                $vPid = 0
                try { $vPid = [int]$p.ProcessId } catch { $vPid = 0 }
                if ($vPid -gt 0) { $hasPid = $true; $alivePids += $vPid }
                elseif ($vPid -eq -1) { $hasLock = $true }
                $tag = Get-InstProfileTag $profMap $p
                if ($tag -ne "" -and $profTags -notcontains $tag) { $profTags += $tag }
            }
            if ($hasPid) { $jalanMembers++ } elseif ($hasLock) { $lockMembers++ }
        }
        $profSuffix = ""
        if ($profTags.Count -gt 0) { $profSuffix = " [" + ($profTags -join ", ") + "]" }
        if ($jalanMembers -eq 0 -and $lockMembers -eq 0) {
            $lbl.Text = ("{0}: MATI" -f $g.Title)
            $lbl.ForeColor = [System.Drawing.Color]::FromArgb(255, 60, 60)
        } elseif ($jalanMembers -eq $g.Members.Count) {
            $lbl.Text = ("{0}: JALAN ({1}){2}" -f $g.Title, ($alivePids -join ", "), $profSuffix)
            $lbl.ForeColor = [System.Drawing.Color]::FromArgb(0, 200, 100)
        } elseif ($jalanMembers -gt 0) {
            # Rinci per anggota: mana yang hidup (PID valid), mana lock terkunci, mana mati
            $detail = @()
            foreach ($mKey in $g.Members) {
                $mPids = @()
                $mLock = $false
                $mTags = @()
                foreach ($p in $instBy[$mKey]) {
                    $vPid = 0
                    try { $vPid = [int]$p.ProcessId } catch { $vPid = 0 }
                    if ($vPid -gt 0) { $mPids += $vPid }
                    elseif ($vPid -eq -1) { $mLock = $true }
                    $tag = Get-InstProfileTag $profMap $p
                    if ($tag -ne "" -and $mTags -notcontains $tag) { $mTags += $tag }
                }
                $mSuffix = ""
                if ($mTags.Count -gt 0) { $mSuffix = " [" + ($mTags -join ", ") + "]" }
                if ($mPids.Count -gt 0) { $detail += ("{0} JALAN ({1}){2}" -f $mKey, ($mPids -join ","), $mSuffix) }
                elseif ($mLock) { $detail += ("{0} JALAN? (lock){1}" -f $mKey, $mSuffix) }
                else { $detail += ("{0} MATI" -f $mKey) }
            }
            $prevPartial = $lbl.Text -like "*SEBAGIAN JALAN*"
            $lbl.Text = ("{0}: SEBAGIAN JALAN ({1}) [{2}]" -f $g.Title, ($alivePids -join ", "), ($detail -join " | "))
            $lbl.ForeColor = [System.Drawing.Color]::FromArgb(255, 180, 0)
            if (-not $prevPartial) {
                Write-ReloadLog ("DIAG: {0} SEBAGIAN - {1}" -f $g.Key, ($detail -join " | "))
            }
        } else {
            # Tidak ada PID valid, tapi lock file terkunci - proses kemungkinan hidup.
            # Oranye + saran aksi, BUKAN hijau "JALAN (PID?)" yang kontradiktif dgn aksi.
            $prevLock = $lbl.Text -like "*PID terkunci*"
            $lbl.Text = ("{0}: JALAN? (PID terkunci - lock terkunci){1}" -f $g.Title, $profSuffix)
            $lbl.ForeColor = [System.Drawing.Color]::FromArgb(255, 180, 0)
            if (-not $prevLock) {
                Write-ReloadLog ("DIAG: {0} diduga hidup via lock file terkunci tapi PID tidak terbaca - matikan manual via Task Manager bila perlu" -f $g.Key)
            }
        }
    }
}

# Refresh status tertunda DUA TAHAP: komponen yang baru di-start butuh beberapa detik
# sebelum terdeteksi (WMI lambat / form GUI belum selesai load). Refresh +5 dtk dan
# +10 dtk agar STATUS HIDUP di layar selalu sinkron dengan KONDISI BERJALAN sebenarnya.
$script:RefreshTicksLeft = 0
$script:StatusRefreshTimer = New-Object System.Windows.Forms.Timer
$script:StatusRefreshTimer.Interval = 5000
$script:StatusRefreshTimer.Add_Tick({
    try {
        Update-Status
        $script:RefreshTicksLeft--
        if ($script:RefreshTicksLeft -le 0) { $script:StatusRefreshTimer.Stop() }
    } catch {}
})
function Schedule-StatusRefresh {
    try {
        $script:RefreshTicksLeft = 2
        $script:StatusRefreshTimer.Stop()
        $script:StatusRefreshTimer.Start()
    } catch {}
}

$form = New-Object System.Windows.Forms.Form
$form.Text = "ClickTycoonIdle - Restart Center (v$script:RcVersion)"
$form.Size = New-Object System.Drawing.Size(560, 690)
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
$lblHint.Text = "Matikan aman = stop request untuk Core hidden; Ctrl+C / tutup jendela untuk komponen lain (cleanup jalan). Restart = tutup paksa lalu jalan ulang.`nTombol Matikan per grup = sinyal aman hanya ke instance grup itu (tidak di-restart)."
$lblHint.Font = New-Object System.Drawing.Font("Segoe UI", 9)
$lblHint.ForeColor = [System.Drawing.Color]::Gray
$lblHint.Location = New-Object System.Drawing.Point(15, 42)
$lblHint.AutoSize = $true
$form.Controls.Add($lblHint)

$y = 75
foreach ($g in $script:DisplayGroups) {
    $lbl = New-Object System.Windows.Forms.Label
    $lbl.Text = ("{0}: ..." -f $g.Title)
    $lbl.Font = New-Object System.Drawing.Font("Consolas", 10)
    $lbl.Location = New-Object System.Drawing.Point(15, $y)
    $lbl.Size = New-Object System.Drawing.Size(295, 22)
    $form.Controls.Add($lbl)
    $script:GroupLabels[$g.Key] = $lbl

    $btnY = $y - 3

    $btnStop = New-Object System.Windows.Forms.Button
    $btnStop.Text = "Matikan"
    $btnStop.Location = New-Object System.Drawing.Point(312, $btnY)
    $btnStop.Size = New-Object System.Drawing.Size(100, 28)
    $btnStop.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnStop.BackColor = [System.Drawing.Color]::FromArgb(170, 60, 20)
    $btnStop.ForeColor = [System.Drawing.Color]::White
    $btnStop.Add_Click({
        try {
        $confirm = [System.Windows.Forms.MessageBox]::Show(("Matikan (aman) semua instance " + $g.Title + "?`nSinyal aman dikirim (cleanup jalan) - TIDAK di-restart."), ("Matikan " + $g.Title), [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
        if ($confirm -ne [System.Windows.Forms.DialogResult]::Yes) { return }
        Write-ReloadLog ("=== MATIKAN GRUP: " + $g.Title + " ===")
        $targets = @()
        $lockSkipped = 0
        foreach ($mKey in $g.Members) {
            $c2 = $null
            foreach ($cc in $script:Components) { if ($cc.Key -eq $mKey) { $c2 = $cc; break } }
            if ($null -eq $c2) { continue }
            $instances = @(Get-InstancesFor $c2.Key $c2.Script)
            foreach ($p in $instances) {
                if ($null -eq $p -or $null -eq $p.ProcessId -or [int]$p.ProcessId -le 0) {
                    if ($null -ne $p -and [int]$p.ProcessId -eq -1) {
                        Write-ReloadLog ("SKIP {0}: komponen diduga HIDUP (lock file terkunci) tapi PID tidak terbaca - tutup manual via Task Manager, atau pakai Restart (paksa)" -f $c2.Key)
                        $lockSkipped++
                    } else {
                        Write-ReloadLog ("SKIP {0}: entri proses tanpa PID valid (tipe entri: {1})" -f $c2.Key, $(if ($null -ne $p) { $p.GetType().Name } else { "null" }))
                    }
                    continue
                }
                Send-GracefulStop $c2.Key $p
                $targets += [int]$p.ProcessId
            }
        }
        if ($targets.Count -eq 0) {
            if ($lockSkipped -gt 0) {
                Write-ReloadLog ("Grup {0}: tidak ada PID valid untuk dihentikan ({1} komponen diduga hidup via lock tanpa PID) - tutup manual via Task Manager, atau pakai Restart (paksa)." -f $g.Title, $lockSkipped)
            } else {
                Write-ReloadLog ("Tidak ada instance grup " + $g.Title + " yang berjalan.")
            }
        } else {
            $uniqueTargets = @($targets | Sort-Object -Unique)
            $survivors = @(Wait-InstancesExit $uniqueTargets 15)
            if ($survivors.Count -eq 0) {
                Write-ReloadLog ("Grup " + $g.Title + " berhenti dengan aman.")
            } else {
                Write-ReloadLog ("Grup {0}: MASIH JALAN (tidak dipaksa): PID {1} - coba Restart (paksa) atau tutup manual." -f $g.Title, ($survivors -join ", "))
            }
        }
        Update-Status
        Schedule-StatusRefresh
        } catch { Write-ReloadLog ("ERROR matikan grup: " + $_.Exception.Message + " | " + $_.InvocationInfo.PositionMessage) }
    }.GetNewClosure())
    $form.Controls.Add($btnStop)

    $btn = New-Object System.Windows.Forms.Button
    $btn.Text = "Restart (paksa)"
    $btn.Location = New-Object System.Drawing.Point(416, $btnY)
    $btn.Size = New-Object System.Drawing.Size(125, 28)
    $btn.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btn.BackColor = [System.Drawing.Color]::FromArgb(36, 36, 42)
    $btn.ForeColor = [System.Drawing.Color]::White
    $btn.Add_Click({
        try {
        # Stop paksa semua anggota grup
        $allStopped = $true
        foreach ($mKey in $g.Members) {
            $c2 = $null
            foreach ($cc in $script:Components) { if ($cc.Key -eq $mKey) { $c2 = $cc; break } }
            if ($null -eq $c2) { continue }
            if (-not (Stop-InstancesForce $c2.Key $c2.Script)) { $allStopped = $false }
        }
        if (-not $allStopped) {
            Write-ReloadLog "RESTART grup dibatalkan: masih ada instance atau identitas tidak valid."
            return
        }
        Start-Sleep -Seconds 2
        # Start ulang semua anggota grup secara berurutan
        foreach ($mKey in $g.Members) {
            $c2 = $null
            foreach ($cc in $script:Components) { if ($cc.Key -eq $mKey) { $c2 = $cc; break } }
            if ($null -eq $c2) { continue }
            if ($c2.Key -eq "DashboardGUI") {
                Start-DashboardInstances
            } else {
                Start-ComponentScript $c2.Script @() $c2.Window
                Write-ReloadLog ("START {0} ({1})" -f $c2.Key, $c2.Window)
            }
        }
        Update-Status
        Schedule-StatusRefresh
        } catch { Write-ReloadLog ("ERROR restart grup: " + $_.Exception.Message + " | " + $_.InvocationInfo.PositionMessage) }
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
$clbProfiles.Size = New-Object System.Drawing.Size(240, 105)
$clbProfiles.CheckOnClick = $true
$clbProfiles.BackColor = [System.Drawing.Color]::FromArgb(36, 36, 42)
$clbProfiles.ForeColor = [System.Drawing.Color]::FromArgb(220, 220, 225)
$profDir = Join-Path $Global:RootPath "Data\profiles"
if (Test-Path $profDir) {
    Get-ChildItem -Path $profDir -Filter "*.json" | Sort-Object Name | ForEach-Object { $clbProfiles.Items.Add($_.BaseName) | Out-Null }
}
$form.Controls.Add($clbProfiles)

$btnKillAll = New-Object System.Windows.Forms.Button
$btnKillAll.Text = "MATIKAN SEMUA (aman)"
$btnKillAll.Location = New-Object System.Drawing.Point(270, $y)
$btnKillAll.Size = New-Object System.Drawing.Size(260, 40)
$btnKillAll.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnKillAll.BackColor = [System.Drawing.Color]::FromArgb(170, 60, 20)
$btnKillAll.ForeColor = [System.Drawing.Color]::White
$btnKillAll.Font = New-Object System.Drawing.Font("Segoe UI", 10, [System.Drawing.FontStyle]::Bold)
$btnKillAll.Add_Click({
    try {
    $confirm = [System.Windows.Forms.MessageBox]::Show(
        "Sinyal aman akan dikirim ke semua instance:`n- GUI ditutup via jendela (kunci profil dilepas)`n- Core hidden dikirim stop request; konsol lain dikirim Ctrl+C (cleanup jalan)`n- TUI dikirim Ctrl+C lalu jendelanya ditutup (auto-save jalan)`n`nTidak ada yang dipaksa mati. Lanjutkan?",
        "Matikan Semua (aman)",
        [System.Windows.Forms.MessageBoxButtons]::YesNo,
        [System.Windows.Forms.MessageBoxIcon]::Question)
    if ($confirm -ne [System.Windows.Forms.DialogResult]::Yes) { return }
    Write-ReloadLog "=== MATIKAN SEMUA (aman) dimulai ==="
    $targets = @()
    $skipCount = 0
    foreach ($c in $script:Components) {
        $instances = @(Get-InstancesFor $c.Key $c.Script)
        foreach ($p in $instances) {
            if ($null -eq $p -or $null -eq $p.ProcessId -or [int]$p.ProcessId -le 0) {
                if ($null -ne $p -and [int]$p.ProcessId -eq -1) {
                    Write-ReloadLog ("SKIP {0}: komponen diduga HIDUP (lock file terkunci) tapi PID tidak terbaca - tutup manual via Task Manager, atau pakai Restart (paksa)" -f $c.Key)
                } else {
                    Write-ReloadLog ("SKIP {0}: entri proses tanpa PID valid (tipe entri: {1})" -f $c.Key, $(if ($null -ne $p) { $p.GetType().Name } else { "null" }))
                }
                $skipCount++
                continue
            }
            Send-GracefulStop $c.Key $p
            $targets += [int]$p.ProcessId
        }
    }
    if ($targets.Count -eq 0) {
        if ($skipCount -gt 0) {
            Write-ReloadLog ("Tidak ada PID valid yang bisa dihentikan ({0} entri dilewati: komponen terdeteksi hidup via lock tanpa PID, atau entri tidak valid). Tutup manual via Task Manager / jendela yang tersisa, atau pakai Restart (paksa)." -f $skipCount)
        } else {
            Write-ReloadLog "Tidak ada instance yang berjalan."
            try {
                $psProcs = @(Get-Process -Name powershell, pwsh -ErrorAction SilentlyContinue | Where-Object { $_.Id -ne $PID })
                if ($psProcs.Count -gt 0) {
                    Write-ReloadLog ("DIAG: proses powershell lain terlihat: " + (($psProcs | ForEach-Object { "$($_.Id)[$($_.MainWindowTitle)]" }) -join " | "))
                }
            } catch {}
        }
        Update-Status
        Schedule-StatusRefresh
        return
    }
    $uniqueTargets = @($targets | Sort-Object -Unique)
    $survivors = @(Wait-InstancesExit $uniqueTargets 15)
    if ($survivors.Count -eq 0) {
        Write-ReloadLog "Semua instance berhenti dengan aman."
    } else {
        Write-ReloadLog ("MASIH JALAN (tidak dipaksa): PID {0}. Kemungkinan console -NoExit tersisa (script sudah berhenti) atau TUI yang belum memproses sinyal - di TUI cukup tekan Q. Tutup manual, atau pakai Restart (paksa)." -f ($survivors -join ", "))
    }
    Write-ReloadLog "=== MATIKAN SEMUA (aman) selesai ==="
    Update-Status
    Schedule-StatusRefresh
    } catch { Write-ReloadLog ("ERROR MATIKAN SEMUA: " + $_.Exception.Message + " | " + $_.InvocationInfo.PositionMessage) }
})
$form.Controls.Add($btnKillAll)

$btnRestartAll = New-Object System.Windows.Forms.Button
$restartAllY = $y + 46
$btnRestartAll.Location = New-Object System.Drawing.Point(270, $restartAllY)
$btnRestartAll.Size = New-Object System.Drawing.Size(260, 40)
$btnRestartAll.Text = "RESTART SEMUA (paksa)"
$btnRestartAll.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnRestartAll.BackColor = [System.Drawing.Color]::FromArgb(0, 150, 255)
$btnRestartAll.ForeColor = [System.Drawing.Color]::White
$btnRestartAll.Font = New-Object System.Drawing.Font("Segoe UI", 10, [System.Drawing.FontStyle]::Bold)
$btnRestartAll.Add_Click({
    try {
    $confirm = [System.Windows.Forms.MessageBox]::Show(
        "Semua instance akan ditutup PAKSA lalu dijalankan ulang.`n`nProgres sejak save terakhir tiap profil bisa hilang beberapa detik.`n`nLanjutkan?",
        "Konfirmasi Restart Semua",
        [System.Windows.Forms.MessageBoxButtons]::YesNo,
        [System.Windows.Forms.MessageBoxIcon]::Warning)
    if ($confirm -ne [System.Windows.Forms.DialogResult]::Yes) { return }
    Write-ReloadLog "=== RESTART SEMUA (paksa) dimulai ==="
    $allStopped = $true
    foreach ($c in $script:Components) {
        if (-not (Stop-InstancesForce $c.Key $c.Script)) { $allStopped = $false }
    }
    if (-not $allStopped) {
        Write-ReloadLog "RESTART SEMUA dibatalkan: masih ada instance atau identitas tidak valid."
        return
    }
    Start-Sleep -Seconds 3
    # Cari berdasarkan KEY (bukan indeks): "Server" dihapus di PR #140 sehingga
    # indeks lama [4]/[5] bergeser - [5] kini $null dan melempar error saat start.
    foreach ($c in $script:Components) {
        if ($c.Key -eq "DashboardGUI" -or $c.Key -eq "TUI") { continue }
        Start-ComponentScript $c.Script @() $c.Window
        Write-ReloadLog ("START {0} ({1})" -f $c.Key, $c.Window)
    }
    Start-DashboardInstances
    $cTui = $null
    foreach ($c in $script:Components) { if ($c.Key -eq "TUI") { $cTui = $c; break } }
    if ($null -ne $cTui) {
        Start-ComponentScript $cTui.Script @() $cTui.Window
        Write-ReloadLog ("START {0} (minimized - pilih profil di menu)" -f $cTui.Key)
    }
    Write-ReloadLog "=== RESTART SEMUA (paksa) selesai ==="
    Update-Status
    Schedule-StatusRefresh
    } catch { Write-ReloadLog ("ERROR RESTART SEMUA: " + $_.Exception.Message + " | " + $_.InvocationInfo.PositionMessage) }
})
$form.Controls.Add($btnRestartAll)
$y += 137

$btnRefresh = New-Object System.Windows.Forms.Button
$btnRefresh.Text = "Refresh Status"
$btnRefresh.Location = New-Object System.Drawing.Point(15, $y)
$btnRefresh.Size = New-Object System.Drawing.Size(130, 30)
$btnRefresh.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnRefresh.BackColor = [System.Drawing.Color]::FromArgb(36, 36, 42)
$btnRefresh.ForeColor = [System.Drawing.Color]::White
$btnRefresh.Add_Click({ Update-Status; Schedule-StatusRefresh })
$form.Controls.Add($btnRefresh)

$logY = $y + 38
$txtLog = New-Object System.Windows.Forms.RichTextBox
$txtLog.Location = New-Object System.Drawing.Point(15, $logY)
$txtLog.Size = New-Object System.Drawing.Size(515, 160)
$txtLog.ReadOnly = $true
$txtLog.BackColor = [System.Drawing.Color]::Black
$txtLog.ForeColor = [System.Drawing.Color]::LimeGreen
$txtLog.Font = New-Object System.Drawing.Font("Consolas", 8)
$form.Controls.Add($txtLog)

$form.Add_Shown({
    Update-Status
    Schedule-StatusRefresh
    if (Test-Path $Global:ReloadLogPath) {
        try {
            Get-Content $Global:ReloadLogPath -Tail 30 -ErrorAction Stop | ForEach-Object { $txtLog.AppendText($_ + [Environment]::NewLine) }
            $txtLog.SelectionStart = $txtLog.TextLength
            $txtLog.ScrollToCaret()
        } catch {}
    }
})

Write-ReloadLog ("Restart Center dibuka (v" + $script:RcVersion + ")")
$form.ShowDialog() | Out-Null
