# Server.ps1 - API Gateway (Port 9000)
function Write-Log {
    param([string]$Tag, [string]$Message, [string]$Level = "INFO", [string]$Color = "")
    $ts = [DateTime]::Now.ToString("yyyy-MM-dd HH:mm:ss")
    $color = $Color
    if (-not $color) {
        $color = "Gray"
        if ($Level -eq "WARN") { $color = "Yellow" }
        elseif ($Level -eq "ERROR") { $color = "Red" }
        elseif ($Level -eq "OK") { $color = "Green" }
    }
    $prefix = "[{0}] [{1}]" -f $ts, $Tag
    if ($Level -ne "INFO") { $prefix = "$prefix[$Level]" }
    # Log juga ke file (server web bisa berjalan sebagai thread di proses ME -
    # output konsol thread tidak terlihat bila ME berjalan tanpa jendela).
    # Rotasi sederhana: file > 2 MB dikosongkan.
    try {
        $logRoot = Split-Path -Parent $PSScriptRoot
        if ($logRoot) {
            $slog = Join-Path $logRoot "Data\server.log"
            if ((Test-Path $slog) -and ((Get-Item $slog -ErrorAction Stop).Length -gt 2MB)) { Set-Content -Path $slog -Value "" -Encoding UTF8 }
            [System.IO.File]::AppendAllText($slog, "$prefix $Message`r`n")
        }
    } catch {}
    Write-Host ($prefix + " " + $Message) -ForegroundColor $color
}

$root = Split-Path -Parent $PSScriptRoot
$port = 9000
$script:ServerControlLoaded = $false
try {
    . (Join-Path $root "Modules\MarketEngineControl.ps1")
    $script:ServerControlLoaded = $true
} catch {
    Write-Log -Tag "SERVER" -Level "WARN" -Message ("Modul kontrol shutdown tidak dimuat: " + $_.Exception.Message)
}
$script:ServerStartTimeTicks = 0L
if ($script:ServerControlLoaded) {
    try {
        $serverSidecarIdentity = Read-MarketEngineControlIdentity -Path (Join-Path $root "Data\market_engine.pid")
        if ($null -ne $serverSidecarIdentity) {
            $serverSidecarParts = $serverSidecarIdentity -split '\|'
            $serverSidecarPid = 0
            $serverSidecarTicks = 0L
            if ([int]::TryParse($serverSidecarParts[0], [ref]$serverSidecarPid) -and
                [long]::TryParse($serverSidecarParts[1], [ref]$serverSidecarTicks) -and
                $serverSidecarPid -eq $PID) {
                $script:ServerStartTimeTicks = $serverSidecarTicks
            }
        }
    } catch {}
}
if ($script:ServerStartTimeTicks -le 0) {
    try { $script:ServerStartTimeTicks = (Get-Process -Id $PID).StartTime.Ticks } catch {}
}
$script:ServerStopPath = $null
if ($script:ServerControlLoaded) {
    $script:ServerStopPath = Get-MarketEngineStopRequestPath -DataDirectory (Join-Path $root "Data") -ProcessId $PID -StartTimeTicks $script:ServerStartTimeTicks
}
function Test-ServerGracefulStopRequested {
    if (-not $script:ServerControlLoaded -or $null -eq $script:ServerStopPath) { return $false }
    return Test-MarketEngineStopRequested -Path $script:ServerStopPath -ProcessId $PID -StartTimeTicks $script:ServerStartTimeTicks
}
$listener = $null
try {
    $listener = New-Object System.Net.HttpListener
    $listener.Prefixes.Add("http://+:$port/")
    $listener.Start()
} catch {
    # Sejak PR #140 server web TERGABUNG di dalam proses MarketEngine (thread
    # runspace). Port 9000 terpakai hampir selalu berarti ME sedang berjalan -
    # Server.ps1 tidak perlu (dan tidak seharusnya) dijalankan terpisah lagi.
    $hint = "Gagal membuka port 9000. Kemungkinan Market Engine (server web tergabung) sedang berjalan - cukup jalankan ME (Core\MarketEngine.ps1) atau Restart Center; Server.ps1 tidak perlu dijalankan terpisah lagi."
    $meLock = Join-Path $root "Data\market_engine.lock"
    if (Test-Path $meLock) {
        $mePid = 0
        $raw = ""
        try { $raw = [System.IO.File]::ReadAllText($meLock, [System.Text.Encoding]::UTF8).Trim() } catch {}
        if ($raw -and [int]::TryParse(($raw -split '\|')[0], [ref]$mePid) -and $mePid -gt 0) {
            $alive = $null
            try { $alive = Get-Process -Id $mePid -ErrorAction SilentlyContinue } catch {}
            if ($null -ne $alive) {
                $hint = "Gagal membuka port 9000: sudah dipakai Market Engine (server web tergabung, PID $mePid). Server.ps1 tidak perlu dijalankan terpisah lagi - cukup jalankan ME atau Restart Center."
            }
        }
    }
    Write-Log -Tag "SERVER" -Level "ERROR" -Message $hint
    return
}

# PID lock untuk deteksi Restart Center (kanal alternatif selain WMI)
try { [System.IO.File]::WriteAllText((Join-Path $root "Data\server.lock"), "$PID") } catch {}

$Global:PairingCode = (Get-Random -Minimum 100000 -Maximum 999999).ToString()
$devicesPath = Join-Path $root "Data\devices.json"
$stocksPath  = Join-Path $root "Data\stocks.json"
$queuePath   = Join-Path $root "Data\queue.json"
$queueLockPath = Join-Path $root "Data\queue.json.lock"
$receiptsPath = Join-Path $root "Data\receipts.json"

function Enter-QueueLock {
    for ($i = 0; $i -lt 60; $i++) {
        try { return [System.IO.File]::Open($queueLockPath, [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None) }
        catch { Start-Sleep -Milliseconds 50 }
    }
    return $null
}
function Exit-QueueLock($fs) { if ($fs) { try { $fs.Close() } catch {} } }
$webRoot     = Join-Path $root "web"
. (Join-Path $root "Modules\Storage.ps1")
# Fase 4: /api/history baca candle dari SQLite (stock_history) dulu.
try {
    . (Join-Path $root "Modules\Db.ps1")
    . (Join-Path $root "Modules\DataStore.ps1")
} catch { Write-Host ("[SERVER][WARN] Modul DB gagal dimuat - /api/history fallback JSON: " + $_.Exception.Message) }

if (-not (Test-Path (Join-Path $root "Data"))) { New-Item -ItemType Directory -Path (Join-Path $root "Data") -Force | Out-Null }
$Global:PairingCode | Set-Content (Join-Path $root "Data\pairing.txt") -Encoding UTF8

# Kunci admin untuk melindungi /api/admin/* dari perangkat lain di jaringan
$adminKeyPath = Join-Path $root "Data\admin_key.txt"
$Global:AdminKey = $null
if (Test-Path $adminKeyPath) { $Global:AdminKey = (Get-Content $adminKeyPath -Raw).Trim() }
if ([string]::IsNullOrWhiteSpace($Global:AdminKey) -or $Global:AdminKey.Length -gt 6) {
    $Global:AdminKey = (Get-Random -Minimum 100000 -Maximum 999999).ToString()
    [System.IO.File]::WriteAllText($adminKeyPath, $Global:AdminKey)
    Write-Log -Tag "ADMIN" -Color Magenta -Message "ADMIN KEY BARU (6 digit, mudah diketik di HP; simpan baik-baik): $Global:AdminKey"
}
Write-Log -Tag "ADMIN" -Color Cyan -Message ("Admin Key: {0} (tampil setiap start; juga di Data\admin_key.txt)" -f $Global:AdminKey)

if (-not (Test-Path $devicesPath)) { "{}" | Set-Content $devicesPath -Encoding UTF8 }
if (-not (Test-Path $queuePath)) { "[]" | Set-Content $queuePath -Encoding UTF8 }

Write-Host "=========================================" -ForegroundColor Cyan
Write-Log -Tag "SERVER" -Color Cyan -Message "Berjalan di http://+:$port/"
Write-Log -Tag "PAIRING" -Color Yellow -Message "Kode pairing: $Global:PairingCode"
Write-Log -Tag "SERVER" -Color Cyan -Message "Konfirmasi beli (/api/buy_status + receipts.json) AKTIF"
Write-Log -Tag "SERVER" -Color Cyan -Message "Admin: http://localhost:$port/admin"
Write-Host "=========================================" -ForegroundColor Cyan

function Get-Devices {
    $devs = Read-JsonSafe $devicesPath @{}
    if ($null -eq $devs) { return @{} }
    return $devs
}
function Save-Devices($devs) { return (Write-JsonSafe $devicesPath $devs 5) }

function Test-AdminKey($req) {
    $key = $req.Headers["X-Admin-Key"]
    return ($null -ne $key -and $key.Length -gt 0 -and $key -ceq $Global:AdminKey)
}

function Get-DeviceProfile {
    param($Devs, [string]$Token)
    foreach ($d in $Devs.PSObject.Properties) {
        if ($d.Value.Token -eq $Token) {
            if ($null -ne $d.Value.PSObject.Properties["Profile"]) { return [string]$d.Value.Profile }
            return ""
        }
    }
    return ""
}

function Find-JsonNodesDeep($node, [string[]]$propNames) {
    $found = @()
    if ($node -is [System.Array]) {
        foreach ($item in $node) { $found += @(Find-JsonNodesDeep $item $propNames) }
        return $found
    }
    if ($node -is [System.Management.Automation.PSCustomObject]) {
        $hasAll = $true
        foreach ($n in $propNames) {
            if ($null -eq $node.PSObject.Properties[$n]) { $hasAll = $false; break }
        }
        if ($hasAll) { return @($node) }
        foreach ($p in $node.PSObject.Properties) { $found += @(Find-JsonNodesDeep $p.Value $propNames) }
    }
    return $found
}

$Global:PairFails = @{}
$Global:AdminFails = @{}

$pendingContext = $null
try {
while ($listener.IsListening) {
    if (Test-ServerGracefulStopRequested) {
        Write-Log -Tag "SERVER" -Level "INFO" -Message "Stop request diterima; listener ditutup."
        break
    }
    $req = $null
    try {
        if ($null -eq $pendingContext) { $pendingContext = $listener.BeginGetContext($null, $null) }
        if (-not $pendingContext.AsyncWaitHandle.WaitOne(500)) { continue }
        try {
            $context = $listener.EndGetContext($pendingContext)
        } catch {
            $pendingContext = $null
            throw
        }
        $pendingContext = $null
        $req = $context.Request
        $res = $context.Response
        $res.AddHeader("Access-Control-Allow-Origin", "*")
        $res.AddHeader("Access-Control-Allow-Headers", "Content-Type, Authorization, X-Admin-Key")

        if ($req.HttpMethod -eq "OPTIONS") { $res.StatusCode = 200; $res.Close(); continue }

        $path = $req.Url.LocalPath
        $body = ""
        if ($req.HasEntityBody) {
            $reader = New-Object System.IO.StreamReader($req.InputStream, $req.ContentEncoding)
            $body = $reader.ReadToEnd()
            $reader.Close()
        }

        $respJson = ""
        $contentType = "application/json"
        $res.StatusCode = 200

        # --- WEB PAGES ---
        if ($path -eq "/" -or $path -eq "/index.html") {
            $file = Join-Path $webRoot "index.html"
            if (Test-Path $file) { $respJson = [System.IO.File]::ReadAllText($file); $contentType = "text/html" }
        }
        elseif ($path -eq "/admin" -or $path -eq "/admin.html") {
            $file = Join-Path $webRoot "admin.html"
            if (Test-Path $file) { $respJson = [System.IO.File]::ReadAllText($file); $contentType = "text/html" }
        }
        # --- ADMIN API (dilindungi header X-Admin-Key) ---
        elseif ($path -eq "/api/admin/auth" -and $req.HttpMethod -eq "POST") {
            $data = $body | ConvertFrom-Json
            $ipA = $req.RemoteEndPoint.Address.ToString()
            $nowA = [DateTime]::UtcNow
            if ($Global:AdminFails.ContainsKey($ipA)) {
                $fA = $Global:AdminFails[$ipA]
                if ($fA.Count -ge 10 -and ($nowA - $fA.Last).TotalSeconds -lt 300) {
                    $respJson = '{"status":"error","message":"Terlalu banyak percobaan. Coba lagi dalam beberapa menit."}'
                    $res.StatusCode = 429
                }
            }
            if ($res.StatusCode -eq 200) {
                if ($data.key -ceq $Global:AdminKey) {
                    $Global:AdminFails.Remove($ipA)
                    $respJson = '{"status":"ok"}'
                } else {
                    if ($Global:AdminFails.ContainsKey($ipA)) {
                        $fA = $Global:AdminFails[$ipA]
                        if (($nowA - $fA.Last).TotalSeconds -ge 300) { $Global:AdminFails[$ipA] = @{ Count = 1; Last = $nowA } }
                        else { $Global:AdminFails[$ipA] = @{ Count = $fA.Count + 1; Last = $nowA } }
                    } else {
                        $Global:AdminFails[$ipA] = @{ Count = 1; Last = $nowA }
                    }
                    $respJson = '{"status":"error","message":"Kunci admin salah"}'
                    $res.StatusCode = 401
                }
            }
        }
        elseif ($path.StartsWith("/api/admin")) {
            if (-not (Test-AdminKey $req)) {
                $respJson = '{"status":"error","message":"Unauthorized"}'
                $res.StatusCode = 401
            }
            elseif ($path -eq "/api/admin/devices") {
                $devs = Get-Devices
                $sanitized = @()
                foreach ($d in $devs.PSObject.Properties) {
                    $prof = ""
                    if ($null -ne $d.Value.PSObject.Properties["Profile"]) { $prof = $d.Value.Profile }
                    $sanitized += @{ id = $d.Name; name = $d.Value.Name; status = $d.Value.Status; profile = $prof }
                }
                $respJson = $sanitized | ConvertTo-Json -Depth 5 -Compress
            }
            elseif ($path -eq "/api/admin/pairing") {
                $respJson = @{ code = $Global:PairingCode } | ConvertTo-Json -Compress
            }
            elseif ($path -eq "/api/admin/regenerate_pairing" -and $req.HttpMethod -eq "POST") {
                $Global:PairingCode = (Get-Random -Minimum 100000 -Maximum 999999).ToString()
                [System.IO.File]::WriteAllText((Join-Path $root "Data\pairing.txt"), $Global:PairingCode)
                $respJson = @{ status = "ok"; code = $Global:PairingCode } | ConvertTo-Json -Compress
            }
            elseif ($path -eq "/api/admin/toggle" -and $req.HttpMethod -eq "POST") {
                $data = $body | ConvertFrom-Json
                $devs = Get-Devices
                if (($null -ne $devs.PSObject.Properties[$data.id]) -and ($data.status -eq "Allowed" -or $data.status -eq "Denied")) {
                    $devs.$($data.id).Status = $data.status
                    Save-Devices $devs
                }
                $respJson = '{"status":"ok"}'
            }
            elseif ($path -eq "/api/admin/remove" -and $req.HttpMethod -eq "POST") {
                $data = $body | ConvertFrom-Json
                $devs = Get-Devices
                if ($null -ne $devs.PSObject.Properties[$data.id]) {
                    $devs.PSObject.Properties.Remove($data.id)
                    Save-Devices $devs
                }
                $respJson = '{"status":"ok"}'
            }
            elseif ($path -eq "/api/admin/profiles") {
                $profDir = Join-Path $root "Data\profiles"
                $list = @()
                if (Test-Path $profDir) {
                    foreach ($f in Get-ChildItem $profDir -Filter "*.json") {
                        try {
                            $d = Read-JsonSafe $f.FullName $null
                            if ($null -ne $d) {
                                $money = 0
                                $lvl = 1
                                if ($d.Player -and $null -ne $d.Player.Money) { $money = $d.Player.Money }
                                if ($d.Sectors -and $d.Sectors.Clicker -and $d.Sectors.Clicker.Level) { $lvl = $d.Sectors.Clicker.Level }
                                $list += @{ name = $f.BaseName; money = $money; level = $lvl }
                            }
                        } catch { }
                    }
                }
                $respJson = $list | ConvertTo-Json -Depth 5 -Compress
            }
            elseif ($path -eq "/api/admin/stocks") {
                $out = @()
                $stocks = Read-JsonSafe $stocksPath @()
                if ($null -eq $stocks) { $stocks = @() }
                foreach ($s in $stocks) {
                    $chg = 0
                    if ($s.History -and $s.History.Count -ge 2) {
                        $prev = $s.History[$s.History.Count - 2].Price
                        if ($prev -ne 0) { $chg = [Math]::Round((($s.Price - $prev) / $prev) * 100, 2) }
                    }
                    elseif ($null -ne $s.PSObject.Properties['PrevPrice'] -and $null -ne $s.PSObject.Properties['PrevPrice'].Value) {
                        # stocks.json ringan (Fase 4 lanjutan) tidak membawa History;
                        # ME menyertakan PrevPrice utk change%.
                        $prev = [double]$s.PSObject.Properties['PrevPrice'].Value
                        if ($prev -ne 0) { $chg = [Math]::Round((($s.Price - $prev) / $prev) * 100, 2) }
                    }
                    $out += @{ ticker = $s.Ticker; name = $s.Name; price = $s.Price; change = $chg }
                }
                $respJson = $out | ConvertTo-Json -Depth 5 -Compress
            }
            elseif ($path -eq "/api/admin/queue") {
                $respJson = "[]"
                $qObj = Read-JsonSafe $queuePath $null
                if ($null -ne $qObj) { $respJson = $qObj | ConvertTo-Json -Depth 5 -Compress }
            }
            else {
                $respJson = '{"status":"error","message":"Not Found"}'
                $res.StatusCode = 404
            }
        }
        # --- PUBLIC API ---
        else {
            $auth = $req.Headers["Authorization"]
            $isValid = $false
            $devs = Get-Devices
            
            if ($auth -and $auth.StartsWith("Bearer ")) {
                $token = $auth.Substring(7)
                foreach ($d in $devs.PSObject.Properties) {
                    if ($d.Value.Token -eq $token -and $d.Value.Status -eq "Allowed") { $isValid = $true; break }
                }
            }

            if ($path -eq "/api/pair" -and $req.HttpMethod -eq "POST") {
                $data = $body | ConvertFrom-Json
                $ip = $req.RemoteEndPoint.Address.ToString()
                $nowT = [DateTime]::UtcNow
                if ($Global:PairFails.ContainsKey($ip)) {
                    $fail = $Global:PairFails[$ip]
                    if ($fail.Count -ge 10 -and ($nowT - $fail.Last).TotalSeconds -lt 300) {
                        $respJson = '{"status":"error","message":"Terlalu banyak percobaan. Coba lagi dalam beberapa menit."}'
                        $res.StatusCode = 429
                    }
                }
                if ($res.StatusCode -eq 200) {
                    if ($data.code -eq $Global:PairingCode) {
                        $Global:PairFails.Remove($ip)
                        $devName = ([string]$data.name) -replace '[\x00-\x1F]', ''
                        $devName = $devName.Trim()
                        if ($devName.Length -gt 40) { $devName = $devName.Substring(0, 40) }
                        if (-not $devName) { $devName = "Perangkat" }
                        $devId = [Guid]::NewGuid().ToString()
                        $token = [Guid]::NewGuid().ToString() + [Guid]::NewGuid().ToString()
                        $devs | Add-Member -MemberType NoteProperty -Name $devId -Value @{ Name = $devName; Status = "Allowed"; Token = $token }
                        Save-Devices $devs
                        $respJson = @{ status = "ok"; token = $token } | ConvertTo-Json -Compress
                    } else {
                        if ($Global:PairFails.ContainsKey($ip)) {
                            $fail = $Global:PairFails[$ip]
                            if (($nowT - $fail.Last).TotalSeconds -ge 300) { $Global:PairFails[$ip] = @{ Count = 1; Last = $nowT } }
                            else { $Global:PairFails[$ip] = @{ Count = $fail.Count + 1; Last = $nowT } }
                        } else {
                            $Global:PairFails[$ip] = @{ Count = 1; Last = $nowT }
                        }
                        $respJson = '{"status":"error","message":"Kode pairing salah"}'
                        $res.StatusCode = 401
                    }
                }
            }
            elseif ($path -eq "/api/history") {
                if (-not $isValid) { $respJson = '{"status":"error","message":"Unauthorized"}'; $res.StatusCode = 401 }
                elseif ([string]::IsNullOrWhiteSpace((Get-DeviceProfile $devs $auth.Substring(7)))) { $respJson = '{"status":"error","message":"Login profil dulu"}'; $res.StatusCode = 403 }
                else {
                    $ticker = $req.QueryString["ticker"]
                    if (-not $ticker) { $ticker = "AAPL" }
                    
                    # Fase 4: DB dulu (stock_history); fallback History JSON bila
                    # DB gagal/kosong (kompatibel mode lama).
                    $histData = $null
                    try { $histData = Get-StockHistoryDB -Ticker ([string]$ticker) -Limit 1000 } catch { $histData = $null }
                    if ($null -eq $histData -or @($histData).Count -eq 0) {
                        $histData = @()
                        $stocks = Read-JsonSafe $stocksPath $null
                        if ($null -ne $stocks) {
                            foreach ($s in $stocks) {
                                if ($s.Ticker -eq $ticker) {
                                    if ($s.History) { $histData = $s.History }
                                    break
                                }
                            }
                        }
                    }
                    $respJson = @{ ticker = $ticker; history = $histData } | ConvertTo-Json -Depth 5 -Compress
                }
            }
            elseif ($path -eq "/api/login_profile" -and $req.HttpMethod -eq "POST") {
                if (-not $isValid) { $respJson = '{"status":"error","message":"Unauthorized"}'; $res.StatusCode = 401 }
                else {
                    $data = $body | ConvertFrom-Json
                    $profName = ([string]$data.profile) -replace '[^\w\- ]', ''
                    $profName = $profName.Trim()
                    if ($profName.Length -gt 32) { $profName = $profName.Substring(0, 32) }
                    $profilesDir = Join-Path $root "Data\profiles"
                    $profilePath = Join-Path $profilesDir ($profName + ".json")

                    if (-not [string]::IsNullOrWhiteSpace($profName) -and -not (Test-Path $profilePath)) {
                        $found = Get-ChildItem -Path $profilesDir -Filter "*.json" | Where-Object { $_.BaseName -ieq $profName } | Select-Object -First 1
                        if ($found) { $profName = $found.BaseName; $profilePath = $found.FullName }
                    }

                    if (-not [string]::IsNullOrWhiteSpace($profName) -and (Test-Path $profilePath)) {
                        foreach ($d in $devs.PSObject.Properties) {
                            if ($d.Value.Token -eq $auth.Substring(7)) { $d.Value | Add-Member -MemberType NoteProperty -Name "Profile" -Value $profName -Force; break }
                        }
                        Save-Devices $devs
                        $respJson = @{ status = "ok"; profile = $profName } | ConvertTo-Json -Compress
                    } else {
                        $respJson = @{ status = "error"; message = "Profil tidak ditemukan. Pendaftaran profil baru hanya via TUI (Start-Game.ps1 -> [N] Profil baru)." } | ConvertTo-Json -Compress
                        $res.StatusCode = 404
                    }
                }
            }
            elseif ($path -eq "/api/logout" -and $req.HttpMethod -eq "POST") {
                if ($isValid) {
                    $token = $auth.Substring(7); $newDevs = @{}
                    foreach ($d in $devs.PSObject.Properties) { if ($d.Value.Token -ne $token) { $newDevs[$d.Name] = $d.Value } }
                    Save-Devices $newDevs | Out-Null
                }
                $respJson = '{"status":"ok","message":"Logout berhasil"}'
            }
            elseif ($path -eq "/api/stocks") {
                if (-not $isValid) { $respJson = '{"status":"error","message":"Unauthorized"}'; $res.StatusCode = 401 }
                elseif ([string]::IsNullOrWhiteSpace((Get-DeviceProfile $devs $auth.Substring(7)))) { $respJson = '{"status":"error","message":"Login profil dulu"}'; $res.StatusCode = 403 }
                else { $stocksObj = Read-JsonSafe $stocksPath $null; if ($null -ne $stocksObj) { $respJson = $stocksObj | ConvertTo-Json -Depth 5 -Compress } else { $respJson = '[]' } }
            }
            elseif ($path -eq "/api/stock_vote" -and $req.HttpMethod -eq "POST") {
                if (-not $isValid) { $respJson = '{"status":"error","message":"Unauthorized"}'; $res.StatusCode = 401 }
                else {
                    $profName = Get-DeviceProfile $devs $auth.Substring(7)
                    if ([string]::IsNullOrWhiteSpace($profName)) {
                        $respJson = '{"status":"error","message":"Login profil dulu"}'
                        $res.StatusCode = 403
                    }
                    else {
                        $data = $body | ConvertFrom-Json
                        $ticker = (([string]$data.ticker).ToUpper()) -replace '[^A-Z0-9]', ''
                        $tickerExists = $false
                        if ($ticker) {
                            $stocksObj = Read-JsonSafe $stocksPath $null
                            if ($null -ne $stocksObj) { foreach ($s in @($stocksObj)) { if ($s.Ticker -eq $ticker) { $tickerExists = $true; break } } }
                        }
                        $isPlayerStock = $false
                        if ($tickerExists) {
                            foreach ($s in @($stocksObj)) {
                                $ipP = $s.PSObject.Properties['IsPlayer']
                                if ($s.Ticker -eq $ticker -and $null -ne $ipP -and $ipP.Value) { $isPlayerStock = $true; break }
                            }
                        }
                        if ($isPlayerStock) {
                            Write-Log -Tag "STOCK" -Level "WARN" -Message ("Vote hapus saham {0} ditolak - saham IPO pemain imun vote" -f $ticker)
                            $respJson = '{"status":"error","message":"Saham IPO pemain imun vote - tidak bisa dihapus"}'
                            $res.StatusCode = 403
                        }
                        elseif (-not $tickerExists) {
                            $respJson = '{"status":"error","message":"Saham tidak ditemukan"}'
                            $res.StatusCode = 404
                        }
                        else {
                            $stockVotesPath = Join-Path $root "Data\stock_votes.json"
                            $votes = @{}
                            $objV = Read-JsonSafe $stockVotesPath $null
                            if ($null -ne $objV) {
                                foreach ($p in $objV.PSObject.Properties) {
                                    $listV = @()
                                    if ($null -ne $p.Value) { foreach ($v in @($p.Value)) { $listV += [string]$v } }
                                    $votes[[string]$p.Name] = $listV
                                }
                            }
                            $curList = @()
                            if ($votes.ContainsKey($ticker)) { $curList = @($votes[$ticker]) }
                            if ($curList -contains $profName) {
                                $profCountNow = @(Get-ChildItem (Join-Path $root "Data\profiles") -Filter "*.json" -ErrorAction SilentlyContinue).Count
                                $thresholdNow = if ($profCountNow -ge 1) { [Math]::Ceiling(0.51 * $profCountNow) } else { 1 }
                                $respJson = @{ status = "already"; ticker = $ticker; votes = $curList.Count; threshold = $thresholdNow; total = $profCountNow } | ConvertTo-Json -Compress
                            }
                            else {
                                $curList += $profName
                                $votes[$ticker] = $curList
                                Write-JsonSafe $stockVotesPath $votes 5 | Out-Null
                                $profCountNow = @(Get-ChildItem (Join-Path $root "Data\profiles") -Filter "*.json" -ErrorAction SilentlyContinue).Count
                                $thresholdNow = if ($profCountNow -ge 1) { [Math]::Ceiling(0.51 * $profCountNow) } else { 1 }
                                Write-Log -Tag "STOCK" -Level "OK" -Message ("Profil '{0}' meminta hapus saham {1} ({2}/{3} profil)" -f $profName, $ticker, $curList.Count, $thresholdNow)
                                $respJson = @{ status = "ok"; ticker = $ticker; votes = $curList.Count; threshold = $thresholdNow; total = $profCountNow } | ConvertTo-Json -Compress
                            }
                        }
                    }
                }
            }
            elseif ($path -eq "/api/buy" -and $req.HttpMethod -eq "POST") {
                if (-not $isValid) { $respJson = '{"status":"error","message":"Unauthorized"}'; $res.StatusCode = 401 }
                else {
                    $profName = Get-DeviceProfile $devs $auth.Substring(7)
                    if ([string]::IsNullOrWhiteSpace($profName)) {
                        $respJson = '{"status":"error","message":"Login profil dulu di web sebelum beli"}'
                        $res.StatusCode = 403
                    }
                    else {
                    $data = $body | ConvertFrom-Json
                    $ticker = [string]$data.ticker
                    try { $qty = [int]$data.qty } catch { $qty = 0 }
                    
                    if (-not $ticker -or $ticker.Length -gt 10 -or $qty -lt 1 -or $qty -gt 1000) {
                        $respJson = '{"status":"error","message":"Input tidak valid"}'
                        $res.StatusCode = 400
                    } else {
                        $lockFs = Enter-QueueLock
                        try {
                            $queue = @()
                            $qObj = Read-JsonSafe $queuePath $null
                            if ($null -ne $qObj) { $queue = @(Find-JsonNodesDeep $qObj @('Action','Ticker')) }
                            
                            
                            $orderId = [Guid]::NewGuid().ToString("N")
                            $queue += @{ Id = $orderId; Action = "BUY"; Ticker = $ticker; Qty = $qty; Profile = $profName; Time = [DateTime]::UtcNow.ToString('o') }
                            Write-JsonSafe $queuePath @($queue) 5 -LockHeld | Out-Null
                            
                            Write-Log -Tag "BELI" -Level "OK" -Message ("Profil '{0}' membeli {1} lembar {2} (order {3})" -f $profName, $qty, $ticker, $orderId.Substring(0, 8))
                            $respJson = @{ status = "ok"; message = "Perintah beli dikirim"; orderId = $orderId } | ConvertTo-Json -Compress
                        } finally { Exit-QueueLock $lockFs }
                    }
                    }
                }
            }
            elseif ($path -eq "/api/buy_status") {
                if (-not $isValid) { $respJson = '{"status":"error","message":"Unauthorized"}'; $res.StatusCode = 401 }
                elseif ([string]::IsNullOrWhiteSpace((Get-DeviceProfile $devs $auth.Substring(7)))) { $respJson = '{"status":"error","message":"Login profil dulu"}'; $res.StatusCode = 403 }
                else {
                    $orderId = $req.QueryString["orderId"]
                    $respJson = '{"status":"pending"}'
                    if ($orderId) {
                        $rObj = Read-JsonSafe $receiptsPath $null
                        if ($null -ne $rObj) {
                            $receipts = @(Find-JsonNodesDeep $rObj @('Id','Status'))
                            foreach ($r in $receipts) {
                                if ($r.Id -eq $orderId) {
                                    $respJson = @{ status = $r.Status; message = $r.Message } | ConvertTo-Json -Compress
                                    break
                                }
                            }
                        }
                    }
                }
            }
            elseif ($path -eq "/api/sell" -and $req.HttpMethod -eq "POST") {
                if (-not $isValid) { $respJson = '{"status":"error","message":"Unauthorized"}'; $res.StatusCode = 401 }
                else {
                    $profName = Get-DeviceProfile $devs $auth.Substring(7)
                    if ([string]::IsNullOrWhiteSpace($profName)) {
                        $respJson = '{"status":"error","message":"Login profil dulu di web sebelum jual"}'
                        $res.StatusCode = 403
                    }
                    else {
                    $data = $body | ConvertFrom-Json
                    $ticker = [string]$data.ticker
                    try { $qty = [int]$data.qty } catch { $qty = 0 }

                    # qty -1 = jual SEMUA lembar yang dimiliki (dicek ulang di dashboard)
                    if (-not $ticker -or $ticker.Length -gt 10 -or ($qty -ne -1 -and ($qty -lt 1 -or $qty -gt 1000))) {
                        $respJson = '{"status":"error","message":"Input tidak valid"}'
                        $res.StatusCode = 400
                    } else {
                        $lockFs = Enter-QueueLock
                        try {
                            $queue = @()
                            $qObj = Read-JsonSafe $queuePath $null
                            if ($null -ne $qObj) { $queue = @(Find-JsonNodesDeep $qObj @('Action','Ticker')) }


                            $orderId = [Guid]::NewGuid().ToString("N")
                            $queue += @{ Id = $orderId; Action = "SELL"; Ticker = $ticker; Qty = $qty; Profile = $profName; Time = [DateTime]::UtcNow.ToString('o') }
                            Write-JsonSafe $queuePath @($queue) 5 -LockHeld | Out-Null

                            $qtyTxt = "$qty"
                            if ($qty -eq -1) { $qtyTxt = "SEMUA" }
                            Write-Log -Tag "JUAL" -Level "OK" -Color Green -Message ("Profil '{0}' menjual {1} lembar {2} (order {3})" -f $profName, $qtyTxt, $ticker, $orderId.Substring(0, 8))
                            $respJson = @{ status = "ok"; message = "Perintah jual dikirim"; orderId = $orderId } | ConvertTo-Json -Compress
                        } finally { Exit-QueueLock $lockFs }
                    }
                    }
                }
            }
            elseif ($path -eq "/api/portfolio") {
                if (-not $isValid) { $respJson = '{"status":"error","message":"Unauthorized"}'; $res.StatusCode = 401 }
                else {
                    $profName = Get-DeviceProfile $devs $auth.Substring(7)
                    if ([string]::IsNullOrWhiteSpace($profName)) {
                        $respJson = '{"status":"error","message":"Login profil dulu"}'
                        $res.StatusCode = 403
                    }
                    else {
                        # Baca portfolio profil dari save file (Data\profiles\<nama>.json)
                        # lalu gabungkan harga terkini dari stocks.json utk P/L.
                        $safeName = ($profName -replace '[^A-Za-z0-9._-]', '')
                        $profPath = Join-Path (Join-Path $root "Data\profiles") ($safeName + ".json")
                        $items = @()
                        $stObj = Read-JsonSafe $profPath $null
                        $stocksObj = Read-JsonSafe $stocksPath $null
                        if ($null -ne $stObj) {
                            $pfObj = $null
                            $pfProp = $stObj.PSObject.Properties['Portfolio']
                            if ($null -ne $pfProp) { $pfObj = $pfProp.Value }
                            if ($null -ne $pfObj) {
                                foreach ($p in $pfObj.PSObject.Properties) {
                                    $tk = [string]$p.Name
                                    $sh = 0.0; $avg = 0.0
                                    try { $sh = [double]$p.Value.Shares } catch { $sh = 0.0 }
                                    try { $avg = [double]$p.Value.AvgPrice } catch { $avg = 0.0 }
                                    if ($sh -le 0) { continue }
                                    $nm = $tk; $pr = 0.0
                                    if ($null -ne $stocksObj) {
                                        foreach ($sx in @($stocksObj)) {
                                            if ([string]$sx.Ticker -eq $tk) {
                                                try { $pr = [double]$sx.Price } catch { $pr = 0.0 }
                                                $nmProp = $sx.PSObject.Properties['Name']
                                                if ($null -ne $nmProp) { $nm = [string]$nmProp.Value }
                                                break
                                            }
                                        }
                                    }
                                    $items += @{ Ticker = $tk; Name = $nm; Shares = $sh; AvgPrice = $avg; Price = $pr }
                                }
                            }
                        }
                        $respJson = @{ status = "ok"; profile = $profName; items = $items } | ConvertTo-Json -Depth 5 -Compress
                    }
                }
            }
            else { $respJson = '{"status":"error","message":"Not Found"}'; $res.StatusCode = 404 }
        }

        # --- KIRIM RESPON (ANTI CRASH) ---
        $buffer = [System.Text.Encoding]::UTF8.GetBytes($respJson)
        try {
            $res.ContentType = $contentType
            $res.ContentLength64 = $buffer.Length
            $res.OutputStream.Write($buffer, 0, $buffer.Length)
            $res.Close()
        } catch {
            if ($_.Exception.Message -notmatch "network name is no longer available") {
                Write-Log -Tag "RESPON" -Level "WARN" -Message ("Gagal kirim respon: " + $_.Exception.Message)
            }
        } finally {
            try { $res.OutputStream.Close() } catch {}
            try { $res.Close() } catch {}
        }
    } catch {
        $requestDescription = "request tidak tersedia"
        if ($null -ne $req) {
            try { $requestDescription = $req.HttpMethod + " " + $req.Url.LocalPath } catch {}
        }
        Write-Log -Tag "SERVER" -Level "ERROR" -Message ("Exception saat menangani " + $requestDescription + ": " + $_.Exception.Message)
        if ($listener.IsListening) { Start-Sleep -Milliseconds 200 }
    }
}
} finally {
    if ($null -ne $pendingContext) {
        try {
            if ($pendingContext.AsyncWaitHandle.WaitOne(0)) {
                $lateContext = $listener.EndGetContext($pendingContext)
                if ($null -ne $lateContext -and $null -ne $lateContext.Response) {
                    try { $lateContext.Response.Close() } catch {}
                }
            }
        } catch {}
    }
    if ($null -ne $listener) {
        try { $listener.Stop() } catch {}
        try { $listener.Close() } catch {}
    }
    try { Close-GameDb } catch {}
    Write-Log -Tag "SERVER" -Level "INFO" -Message "Listener dan koneksi DB ditutup."
}
