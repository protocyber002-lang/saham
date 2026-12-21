# Report-Profiles.ps1 - laporan lintas profil dari cermin SQLite (Fase 5a/5b).
# JSON profil tetap sumber kebenaran; tabel profile_mirror/companies hanya cermin.
# Jalankan: powershell -NoProfile -ExecutionPolicy Bypass -File Tools\Report-Profiles.ps1
$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot "Modules\Storage.ps1")
. (Join-Path $repoRoot "Modules\StockEconomy.ps1")

Write-Host "=== Laporan Lintas Profil (cermin SQLite) ==="
$rows = @(Get-ProfileMirrorAll)
if ($rows.Count -eq 0) {
    Write-Host "Tabel profile_mirror masih kosong."
    Write-Host "Cermin diisi otomatis tiap Save-GameData (DashboardGUI). Jalankan game dulu, lalu ulangi laporan ini."
} else {
    $total = 0.0
    foreach ($r in $rows) { try { $total += [double]$r.Money } catch { } }
    Write-Host ("{0,-16} {1,20} {2}  {3}" -f "Profil", "Money", "Snapshot (UTC)", "Holdings")
    foreach ($r in $rows) {
        $h = ""
        try {
            $obj = ConvertFrom-JsonCompat ([string]$r.Holdings)
            $parts = @()
            foreach ($p in $obj.PSObject.Properties) {
                $sh = 0.0
                try { $sh = [double]$p.Value.Shares } catch { }
                if ($sh -gt 0) { $parts += ("{0}x{1}" -f $p.Name, $sh) }
            }
            $h = $parts -join ", "
        } catch { }
        Write-Host ("{0,-16} Rp {1,18:N2} {2}  {3}" -f $r.Profile, ([double]$r.Money), ([string]$r.TimeIso), $h)
    }
    Write-Host ""
    Write-Host ("Total Money (semua profil ter-cermin): Rp {0:N2}" -f $total)
}

Write-Host ""
$co = @(Get-CompaniesDB)
if ($co.Count -eq 0) {
    Write-Host "Tabel companies masih kosong (terisi otomatis saat IPO/delisting terjadi)."
} else {
    Write-Host ("Registry IPO ter-cermin: {0} perusahaan" -f $co.Count)
    foreach ($c in $co) {
        Write-Host ("  {0,-10} {1,-20} owner={2,-14} lembar={3:N0} divPaid=Rp {4:N2} status={5}" -f $c.Ticker, $c.Name, $c.Owner, ([double]$c.Lembar), ([double]$c.DivPaid), $c.Status)
    }
}
Close-GameDb
