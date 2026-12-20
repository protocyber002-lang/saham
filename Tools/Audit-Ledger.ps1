# Audit-Ledger.ps1 - Opsi C: validasi integritas ledger vs uang profil (read-only).
# Jalankan di Windows PowerShell 5.1:
#   powershell -NoProfile -ExecutionPolicy Bypass -File Tools\Audit-Ledger.ps1
#   Opsi: -ShowCategories (rincian kategori), -Note "catatan utk anchor", -ResetBaseline (hapus anchor lama)
# Yang dilakukan:
#   1. Baca SEMUA profil Data\profiles\*.json -> jumlah Money.
#   2. Bandingkan dengan proyeksi ledger sejak audit terakhir (anchor di game.db).
#   3. Cetak laporan. Satu-satunya penulisan = 1 baris anchor di tabel audit_anchor.
# Exit code: 0 = sehat/baseline, 1 = drift terdeteksi, 2 = error lingkungan.

param(
    [switch]$ShowCategories,
    [switch]$ResetBaseline,
    [string]$Note = ""
)

$ErrorActionPreference = "Stop"
$repoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot "Modules\Db.ps1")
. (Join-Path $repoRoot "Modules\Storage.ps1")
. (Join-Path $repoRoot "Modules\DataStore.ps1")

# -ResetBaseline: hapus anchor audit lama -> audit ini jadi baseline baru
# (dipakai juga setelah salah jalur data, agar drift palsu tidak terbawa)
if ($ResetBaseline) {
    try {
        $db0 = Get-GameDb
        if ($null -ne $db0) {
            $null = Invoke-DbExec -Connection $db0 -Sql "DELETE FROM audit_anchor;"
            Write-Host "Anchor audit lama dihapus - run ini jadi baseline baru." -ForegroundColor Cyan
        }
    } catch { }
}

# Baca nilai Money aman: angka atau teks, Invariant -> CurrentCulture, tak pernah melempar.
function Read-MoneySafe($val) {
    if ($null -eq $val) { return 0.0 }
    try { return [double]$val } catch { }
    $txt = ([string]$val).Trim()
    if ($txt -eq "") { return 0.0 }
    try { return [double]::Parse($txt, [System.Globalization.CultureInfo]::InvariantCulture) } catch { }
    try { return [double]::Parse($txt, [System.Globalization.CultureInfo]::CurrentCulture) } catch { }
    return 0.0
}

# --- 1. Jumlah Money semua profil ---
$profilesDir = Join-Path $repoRoot "Data\profiles"
$moneySum = 0.0
$perProfile = @()
if (Test-Path $profilesDir) {
    foreach ($f in @(Get-ChildItem -Path $profilesDir -Filter "*.json" -File -ErrorAction SilentlyContinue)) {
        try {
            $gs = Read-JsonSafe $f.FullName $null
            if ($null -eq $gs) { continue }
            $m = 0.0
            $player = Get-EntryField $gs "Player"
            if ($null -ne $player) { $m = Read-MoneySafe (Get-EntryField $player "Money") }
            $perProfile += [PSCustomObject]@{ Nama = [System.IO.Path]::GetFileNameWithoutExtension($f.Name); Money = $m }
            $moneySum += $m
        } catch { }
    }
}

Write-Host "=== Audit Ledger (Opsi C) ==="
Write-Host ("Profil terbaca : {0} file di Data\profiles" -f $perProfile.Count)
foreach ($p in $perProfile) { Write-Host ("  {0,-24} Rp {1:N2}" -f $p.Nama, $p.Money) }
Write-Host ("Total Money semua profil  : Rp {0:N2}" -f $moneySum)

# --- 2. Ringkasan ledger per kategori (informasi) ---
try {
    $sum = @(Get-LedgerSummary)
    if ($sum.Count -gt 0 -and $ShowCategories) {
        Write-Host ""
        Write-Host "Ringkasan ledger per kategori:"
        foreach ($r in $sum) { Write-Host ("  {0,-24} {1,-7} {2,6} x  Rp {3:N2}" -f $r.Category, $r.Direction, $r.Jumlah, $r.Total) }
    }
} catch { }

# --- 3. Audit drift vs anchor terakhir ---
$rep = Invoke-LedgerAudit -MoneySum $moneySum -Note ("AuditLedger.ps1 " + $Note)
Write-Host ""
if ($null -eq $rep) {
    Write-Host "GAGAL: audit tidak bisa dijalankan (game.db tidak terbaca / tabel tidak tersedia)" -ForegroundColor Red
    exit 2
}
if ($rep.IsBaseline) {
    Write-Host "AUDIT PERTAMA: anchor dibuat - tidak ada penilaian selisih masa lalu." -ForegroundColor Cyan
    Write-Host ("  Anchor: Money Rp {0:N2} pada posisi ledger Id {1}" -f $rep.MoneySum, $rep.NewAnchorId)
    Write-Host "  Jalankan lagi kapan saja: selisih vs anchor ini yang akan dinilai."
    exit 0
}
Write-Host ("Proyeksi uang (anchor lama + net ledger) : Rp {0:N2}" -f $rep.Expected)
Write-Host ("Uang aktual (jumlah Money profil)        : Rp {0:N2}" -f $rep.MoneySum)
if ([Math]::Abs($rep.Drift) -lt 0.01) {
    Write-Host "HASIL: SEHAT - tidak ada drift (setiap perubahan uang tercatat di ledger)" -ForegroundColor Green
    exit 0
}
Write-Host ("HASIL: DRIFT Rp {0:N2} - ada perubahan uang yang tidak tercatat di ledger (atau sebaliknya)" -f $rep.Drift) -ForegroundColor Yellow
Write-Host "Catatan 1: drift kecil & bolak-balik biasanya JEDA SIMPAN - Money dibaca dari file save profil yang" -ForegroundColor Yellow
Write-Host "  di-update berkala oleh GUI, sementara buffer ledger di-flush tiap 60 detik (fasa beda)." -ForegroundColor Yellow
Write-Host "  Uji: tutup game (save final) lalu jalankan audit lagi - harap drift 0." -ForegroundColor Yellow
Write-Host "Catatan 2: drift konsisten/lain setiap run = jalur uang yang belum lewat Add-PlayerMoney." -ForegroundColor Yellow
# Rincian arus ledger sejak anchor sebelumnya - membantu melacak kategori sumber drift
try {
    $audConn = Get-GameDb
    if ($null -ne $audConn -and $rep.LastAnchorId -gt 0) {
        $aPrev = @(Invoke-DbQuery -Connection $audConn -Sql "SELECT LastLedgerId FROM audit_anchor WHERE Id = @id;" -Params @{ id = [int64]$rep.LastAnchorId })
        if ($aPrev.Count -gt 0) {
            $rows = @(Invoke-DbQuery -Connection $audConn -Sql "SELECT Category, Direction, COUNT(*) AS Jumlah, SUM(Amount) AS Total FROM ledger WHERE Id > @l GROUP BY Category, Direction ORDER BY Category, Direction;" -Params @{ l = [int64]$aPrev[0].LastLedgerId })
            if ($rows.Count -gt 0) {
                Write-Host ""
                Write-Host "Arus ledger sejak anchor sebelumnya (pembanding drift):"
                foreach ($r in $rows) { Write-Host ("  {0,-24} {1,-7} {2,6} x  Rp {3:N2}" -f $r.Category, $r.Direction, $r.Jumlah, $r.Total) }
            }
        }
    }
} catch { }
exit 1
