# HouseMarket.ps1 - Pasar Rumah Ekonomi Nyata (Fase C-2)
# MarketEngine = pemilik tunggal Data\house_market.json: simulasi pembeli
# random, penurunan harga bertahap, dan eksekusi permintaan profil.
# Aksi profil lewat antrian Data\house_requests.json (pola queue.json):
#   Jual (pasang iklan) / Tarik (tarik iklan) / Beli (beli rumah).
# GUI/TUI/web hanya menulis permintaan + membaca pasar. Payout ditandai
# GUI penjual (pemilik file profilnya sendiri) lalu listing dibersihkan ME.
. (Join-Path $PSScriptRoot "Storage.ps1")

$Global:HouseMarketPath   = Join-Path $PSScriptRoot "..\Data\house_market.json"
$Global:HouseRequestsPath = Join-Path $PSScriptRoot "..\Data\house_requests.json"
$Global:WorkCfgPath       = Join-Path $PSScriptRoot "..\Data\work_config.json"
$Global:PasarLogPath      = Join-Path $PSScriptRoot "..\Data\market.log"

# Default pengaturan (dioverride work_config.json, hot-reload <= 3 dtk)
$script:PsrCfg = @{
    Tempo       = 1.0    # pengali interval pasar: 60 = 1 jam pasar = 1 menit nyata
    Decay       = 2.0    # % penurunan harga per jam tak laku
    Lantai      = 60.0   # % harga awal sebagai lantai harga
    PBeliDiskon = 0.5    # peluang pembeli random per jam saat diskon maksimal
    PBeliPenuh  = 0.05   # peluang pembeli random per jam di harga penuh
    PajakJual   = 10.0   # % pajak jual (dipotong dari payout)
}
$script:WorkCfgStamp  = 0
$script:HouseClockSec = 0.0

$script:NpcBuyerNames = @(
    'Bpk. Rahmat', 'Bu Sari', 'Keluarga Wijaya', 'PT Nusantara Propertindo',
    'Bpk. Gunawan', 'Bu Ratna', 'Keluarga Santoso', 'PT Cahaya Abadi',
    'Bpk. Hendra', 'Ibu Mayang'
)

function Get-PsrCfg([string]$key, [double]$def) {
    try { if ($script:PsrCfg.ContainsKey($key)) { return [double]$script:PsrCfg[$key] } } catch { }
    return $def
}

function Write-PasarLog([string]$msg) {
    try {
        $stamp = [DateTime]::Now.ToString("HH:mm:ss")
        [System.IO.File]::AppendAllText($Global:PasarLogPath, "[$stamp] $msg`r`n")
    } catch { }
}

function Reload-PasarConfig {
    try {
        if (Test-Path $Global:WorkCfgPath) {
            $mt = (Get-Item $Global:WorkCfgPath).LastWriteTimeUtc.Ticks
            if ($mt -ne $script:WorkCfgStamp) {
                $script:WorkCfgStamp = $mt
                $wc = Read-JsonSafe $Global:WorkCfgPath $null
                if ($null -ne $wc) {
                    foreach ($pair in @(
                        @('TempoPasar', 'Tempo'),
                        @('PasarRumah_DecayPersenPerJam', 'Decay'),
                        @('PasarRumah_DecayLantaiPersen', 'Lantai'),
                        @('PasarRumah_PeluangBeliDiskon', 'PBeliDiskon'),
                        @('PasarRumah_PeluangBeliPenuh', 'PBeliPenuh'),
                        @('PasarRumah_PajakJualPersen', 'PajakJual'))) {
                        $p = $wc.PSObject.Properties[$pair[0]]
                        if ($null -ne $p) { try { $script:PsrCfg[$pair[1]] = [double]$p.Value } catch { } }
                    }
                    if ((Get-PsrCfg 'Tempo' 1.0) -lt 0.01) { $script:PsrCfg['Tempo'] = 0.01 }
                    if ((Get-PsrCfg 'Decay' 2.0) -lt 0.0) { $script:PsrCfg['Decay'] = 0.0 }
                    if ((Get-PsrCfg 'Lantai' 60.0) -lt 0.0) { $script:PsrCfg['Lantai'] = 0.0 }
                    Write-PasarLog ("[PASAR] Konfigurasi pasar rumah dimuat ulang (TempoPasar={0})" -f (Get-PsrCfg 'Tempo' 1.0))
                }
            }
        }
    } catch { }
}

function Get-HouseMarketME {
    $parsed = Read-JsonSafe $Global:HouseMarketPath $null
    if ($null -eq $parsed) { return @() }
    return @($parsed)
}

function Save-HouseMarketME($list) {
    if (Write-JsonSafe $Global:HouseMarketPath @($list) 6) { return $true }
    Write-PasarLog "[PASAR][ERROR] Gagal menulis house_market.json setelah 10 percobaan"
    return $false
}

function Get-PasarShortId([string]$id) {
    if ($id -and $id.Length -ge 4) { return $id.Substring(0, 4) }
    return $id
}

function New-HouseListing([string]$hid, [string]$prof, [string]$type, [double]$cost, $fac, [double]$harga) {
    return [PSCustomObject]@{
        Id            = $hid
        Type          = $type
        Cost          = $cost
        Facilities    = @($fac)
        HargaAwal     = $harga
        HargaSekarang = $harga
        ListedAt      = [DateTime]::UtcNow.ToString('o')
        ListedBy      = $prof
        Status        = "DIJUAL"
        JamPasar      = 0
        Pembeli       = $null
        HargaJual     = 0.0
        PayoutNominal = 0.0
        PayoutStatus  = $null
    }
}

# Satu jam pasar: peluang pembeli random (proporsional diskon), lalu harga turun.
function Invoke-HouseHourTick($list) {
    $out = @()
    $decay = Get-PsrCfg 'Decay' 2.0
    $lantaiPct = Get-PsrCfg 'Lantai' 60.0
    $pDiskon = Get-PsrCfg 'PBeliDiskon' 0.5
    $pPenuh = Get-PsrCfg 'PBeliPenuh' 0.05
    foreach ($e in @($list)) {
        $status = "DIJUAL"
        $st = $e.PSObject.Properties['Status']
        if ($null -ne $st) { $status = [string]$st.Value }
        if ($status -ne "DIJUAL") { $out += $e; continue }
        $hargaAwal = 0.0
        $hp = $e.PSObject.Properties['HargaAwal']
        if ($null -ne $hp) { try { $hargaAwal = [double]$hp.Value } catch { } }
        $harga = 0.0
        $hsp = $e.PSObject.Properties['HargaSekarang']
        if ($null -ne $hsp) { try { $harga = [double]$hsp.Value } catch { } }
        if ($harga -le 0 -and $hargaAwal -gt 0) { $harga = $hargaAwal }
        if ($hargaAwal -le 0 -and $harga -gt 0) { $hargaAwal = $harga }
        if ($hargaAwal -le 0 -or $harga -le 0) { $out += $e; continue }
        $jam = 0
        $jp = $e.PSObject.Properties['JamPasar']
        if ($null -ne $jp) { try { $jam = [int]$jp.Value } catch { } }
        $jam++
        $maxDisc = 1.0 - ($lantaiPct / 100.0)
        $disc = 0.0
        if ($harga -lt $hargaAwal) { $disc = ($hargaAwal - $harga) / $hargaAwal }
        $p = $pPenuh
        if ($maxDisc -gt 0 -and $disc -gt 0) {
            $p = $pPenuh + (($pDiskon - $pPenuh) * [Math]::Min(1.0, $disc / $maxDisc))
        }
        $rolled = (Get-Random -Minimum 0 -Maximum 10000) / 10000.0
        if ($rolled -lt $p) {
            $nama = $script:NpcBuyerNames[(Get-Random -Minimum 0 -Maximum $script:NpcBuyerNames.Count)]
            Write-PasarLog ("[PASAR] Rumah {0} dibeli {1} (random) Rp {2:N0}" -f (Get-PasarShortId ([string]$e.Id)), $nama, $harga)
            $e | Add-Member -MemberType NoteProperty -Name Status -Value "TERJUAL" -Force
            $e | Add-Member -MemberType NoteProperty -Name Pembeli -Value ([PSCustomObject]@{ Jenis = "random"; Nama = $nama; Waktu = ([DateTime]::UtcNow.ToString('o')) }) -Force
            $e | Add-Member -MemberType NoteProperty -Name HargaJual -Value $harga -Force
            $pajak = Get-PsrCfg 'PajakJual' 10.0
            $e | Add-Member -MemberType NoteProperty -Name PayoutNominal -Value ([Math]::Round($harga * (1.0 - ($pajak / 100.0)), 2)) -Force
            $e | Add-Member -MemberType NoteProperty -Name PayoutStatus -Value "Menunggu" -Force
            $out += $e
            continue
        }
        $lantai = [Math]::Round($hargaAwal * ($lantaiPct / 100.0), 2)
        if ($harga -gt $lantai) {
            $baru = [Math]::Round($harga * (1.0 - ($decay / 100.0)), 2)
            if ($baru -lt $lantai) { $baru = $lantai }
            $e | Add-Member -MemberType NoteProperty -Name HargaSekarang -Value $baru -Force
            Write-PasarLog ("[PASAR] Harga rumah {0} turun {1}% -> Rp {2:N0} (jam ke-{3})" -f (Get-PasarShortId ([string]$e.Id)), $decay, $baru, $jam)
        }
        $e | Add-Member -MemberType NoteProperty -Name JamPasar -Value $jam -Force
        $out += $e
    }
    return $out
}

# Eksekusi permintaan profil: Jual / Beli / Tarik.
function Process-HouseRequests($list, $reqs) {
    $out = @($list)
    foreach ($r in @($reqs)) {
        if ($null -eq $r) { continue }
        $act = ""
        $ap = $r.PSObject.Properties['Action']
        if ($null -ne $ap) { $act = [string]$ap.Value }
        $prof = ""
        $pp = $r.PSObject.Properties['Profile']
        if ($null -ne $pp) { $prof = [string]$pp.Value }
        if ($act -eq "Jual") {
            $hid = ""
            $hp = $r.PSObject.Properties['HouseId']
            if ($null -ne $hp) { $hid = [string]$hp.Value }
            $harga = 0.0
            $mp = $r.PSObject.Properties['HargaMinta']
            if ($null -ne $mp) { try { $harga = [double]$mp.Value } catch { } }
            if ($hid -eq "" -or $prof -eq "" -or $harga -le 0) { Write-PasarLog "[PASAR][WARN] Permintaan Jual tidak valid - dibuang"; continue }
            $exists = $false
            foreach ($e in $out) { if ([string]$e.Id -eq $hid) { $exists = $true; break } }
            if ($exists) { Write-PasarLog ("[PASAR][WARN] Rumah {0} sudah ada di pasar - permintaan Jual dibuang" -f (Get-PasarShortId $hid)); continue }
            $type = "Rumah"
            $tp = $r.PSObject.Properties['Type']
            if ($null -ne $tp -and $tp.Value) { $type = [string]$tp.Value }
            $cost = 0.0
            $cp = $r.PSObject.Properties['Cost']
            if ($null -ne $cp) { try { $cost = [double]$cp.Value } catch { } }
            $fac = @()
            $fp = $r.PSObject.Properties['Facilities']
            if ($null -ne $fp -and $null -ne $fp.Value) { $fac = @($fp.Value) }
            $out += (New-HouseListing $hid $prof $type $cost $fac $harga)
            Write-PasarLog ("[PASAR] Rumah {0} dipasang DIJUAL oleh {1} - harga minta Rp {2:N0}" -f (Get-PasarShortId $hid), $prof, $harga)
        }
        elseif ($act -eq "Beli") {
            $lid = ""
            $lp = $r.PSObject.Properties['ListingId']
            if ($null -ne $lp) { $lid = [string]$lp.Value }
            if ($lid -eq "" -or $prof -eq "") { Write-PasarLog "[PASAR][WARN] Permintaan Beli tidak valid - dibuang"; continue }
            $idx = -1
            for ($i = 0; $i -lt $out.Count; $i++) { if ([string]$out[$i].Id -eq $lid) { $idx = $i; break } }
            if ($idx -lt 0) { Write-PasarLog ("[PASAR][WARN] Rumah {0} tidak ada di pasar - permintaan Beli dibuang" -f (Get-PasarShortId $lid)); continue }
            $e = $out[$idx]
            $status = "DIJUAL"
            $st = $e.PSObject.Properties['Status']
            if ($null -ne $st) { $status = [string]$st.Value }
            if ($status -ne "DIJUAL") { Write-PasarLog ("[PASAR][WARN] Rumah {0} tidak lagi DIJUAL ({1}) - permintaan Beli dibuang" -f (Get-PasarShortId $lid), $status); continue }
            $seller = ""
            $sp = $e.PSObject.Properties['ListedBy']
            if ($null -ne $sp) { $seller = [string]$sp.Value }
            if ($seller -ieq $prof) { Write-PasarLog ("[PASAR][WARN] {0} mencoba membeli rumahnya sendiri ({1}) - dibuang" -f $prof, (Get-PasarShortId $lid)); continue }
            $harga = 0.0
            $hsp = $e.PSObject.Properties['HargaSekarang']
            if ($null -ne $hsp) { try { $harga = [double]$hsp.Value } catch { } }
            if ($harga -le 0) { Write-PasarLog ("[PASAR][WARN] Rumah {0} tanpa harga valid - permintaan Beli dibuang" -f (Get-PasarShortId $lid)); continue }
            $pajak = Get-PsrCfg 'PajakJual' 10.0
            $payout = [Math]::Round($harga * (1.0 - ($pajak / 100.0)), 2)
            $e | Add-Member -MemberType NoteProperty -Name Status -Value "MenungguPayout" -Force
            $e | Add-Member -MemberType NoteProperty -Name Pembeli -Value ([PSCustomObject]@{ Jenis = "profil"; Nama = $prof; Waktu = ([DateTime]::UtcNow.ToString('o')) }) -Force
            $e | Add-Member -MemberType NoteProperty -Name HargaJual -Value $harga -Force
            $e | Add-Member -MemberType NoteProperty -Name PayoutNominal -Value $payout -Force
            $e | Add-Member -MemberType NoteProperty -Name PayoutStatus -Value "Menunggu" -Force
            $out[$idx] = $e
            Write-PasarLog ("[PASAR] Rumah {0} dibeli {1} (profil) - MenungguPayout utk {2}" -f (Get-PasarShortId $lid), $prof, $seller)
        }
        elseif ($act -eq "Tarik") {
            $lid = ""
            $lp = $r.PSObject.Properties['ListingId']
            if ($null -ne $lp) { $lid = [string]$lp.Value }
            if ($lid -eq "" -or $prof -eq "") { Write-PasarLog "[PASAR][WARN] Permintaan Tarik tidak valid - dibuang"; continue }
            $idx = -1
            for ($i = 0; $i -lt $out.Count; $i++) {
                $sp = $out[$i].PSObject.Properties['ListedBy']
                $seller = ""
                if ($null -ne $sp) { $seller = [string]$sp.Value }
                if ([string]$out[$i].Id -eq $lid -and $seller -ieq $prof) { $idx = $i; break }
            }
            if ($idx -lt 0) { Write-PasarLog ("[PASAR][WARN] Tarik gagal: rumah {0} bukan iklan milik {1}" -f (Get-PasarShortId $lid), $prof); continue }
            $status = "DIJUAL"
            $st = $out[$idx].PSObject.Properties['Status']
            if ($null -ne $st) { $status = [string]$st.Value }
            if ($status -ne "DIJUAL") { Write-PasarLog ("[PASAR][WARN] Rumah {0} status {1} - iklan tidak bisa ditarik" -f (Get-PasarShortId $lid), $status); continue }
            $newOut = @()
            for ($i = 0; $i -lt $out.Count; $i++) { if ($i -ne $idx) { $newOut += $out[$i] } }
            $out = $newOut
            Write-PasarLog ("[PASAR] Iklan rumah {0} ditarik oleh {1} - rumah tetap milik penjual" -f (Get-PasarShortId $lid), $prof)
        }
        else {
            Write-PasarLog ("[PASAR][WARN] Permintaan tidak dikenal: '{0}' - dibuang" -f $act)
        }
    }
    return $out
}

# Detak utama pasar rumah: dipanggil MarketEngine tiap detik (tiap tick ME).
function Tick-PasarRumah {
    Reload-PasarConfig
    $hourSec = 3600.0 / (Get-PsrCfg 'Tempo' 1.0)
    $script:HouseClockSec += 1.0
    $hourTick = ($script:HouseClockSec -ge $hourSec)
    if ($hourTick) { $script:HouseClockSec = 0.0 }

    $result = Invoke-WithFileLock -Path "$Global:HouseMarketPath.lock" -TimeoutMs 2000 -ScriptBlock {
        $list = @(Get-HouseMarketME)
        $normalized = $false
        foreach ($e in $list) {
            $lbP = $e.PSObject.Properties['ListedBy']
            $lbVal = ""
            if ($null -ne $lbP -and $null -ne $lbP.Value) { $lbVal = [string]$lbP.Value }
            if ($lbVal -ne "") { continue }
            $svP = $e.PSObject.Properties['Seller']
            if ($null -ne $svP -and $null -ne $svP.Value -and ([string]$svP.Value) -ne "") {
                $e | Add-Member -MemberType NoteProperty -Name ListedBy -Value ([string]$svP.Value) -Force
                $normalized = $true
            }
        }
        $reqs = Read-JsonSafe $Global:HouseRequestsPath $null
        $hadReqs = $false
        if ($null -ne $reqs -and @($reqs).Count -gt 0) {
            $hadReqs = $true
            $list = @(Process-HouseRequests $list $reqs)
        }
        if ($hourTick) { $list = @(Invoke-HouseHourTick $list) }
        $clean = @()
        $removedLunas = $false
        foreach ($e in $list) {
            $psp = $e.PSObject.Properties['PayoutStatus']
            if ($null -ne $psp -and [string]$psp.Value -eq "Lunas") {
                $keep = $false
                $bP = $e.PSObject.Properties['Pembeli']
                $jP = $null
                if ($null -ne $bP -and $null -ne $bP.Value) { $jP = $bP.Value.PSObject.Properties['Jenis'] }
                $dP = $e.PSObject.Properties['Diambil']
                if ($null -ne $dP -and $dP.Value) { $keep = $false }
                elseif ($null -eq $jP -or [string]$jP.Value -ne "profil") { $keep = $false }
                else { $keep = $true }   # pembeli profil belum mengambil rumahnya
                if (-not $keep) { $removedLunas = $true; continue }
            }
            $clean += $e
        }
        $list = $clean
        if ($hadReqs -or $hourTick -or $removedLunas -or $normalized) {
            if (-not (Save-HouseMarketME $list)) { return $false }
            if ($hadReqs) { Write-JsonSafe $Global:HouseRequestsPath @() 5 | Out-Null }
        }
        return $true
    }
    if ($null -eq $result) { Write-PasarLog "[PASAR][WARN] house_market.lock sibuk - tick pasar dilewati" }
}

# Tulis permintaan profil ke antrian (dipakai GUI/TUI/web). Aman dipakai bersamaan.
function Send-HouseRequest($req) {
    $res = Invoke-WithFileLock -Path "$Global:HouseRequestsPath.lock" -TimeoutMs 3000 -ScriptBlock {
        $list = Read-JsonSafe $Global:HouseRequestsPath @()
        if ($null -eq $list) { $list = @() }
        $list = @($list) + @($req)
        return (Write-JsonSafe $Global:HouseRequestsPath @($list) 5)
    }
    if ($null -eq $res) { return $false }
    return ([bool]$res)
}
