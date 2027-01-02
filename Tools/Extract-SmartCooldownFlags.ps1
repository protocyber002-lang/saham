#requires -Version 5.1
<#
.SYNOPSIS
    Menampilkan flag Smart Trading (usage & cooldown) dari file profil JSON.

.DESCRIPTION
    Membaca Data\profiles\<profil>.json dan menampilkan:
    - SmartUses (sisa penggunaan)
    - SmartCooldownStartedUtc / SmartCooldownUntil (waktu cooldown)
    - Sisa cooldown yang dihitung dari flag vs waktu UTC sekarang
    - Jumlah flag PremST* aktif

    Digunakan untuk diagnosis apakah cooldown Smart Trading reset otomatis
    sesuai SmartTradingCooldownSec.

.EXAMPLE
    powershell -File Tools\Extract-SmartCooldownFlags.ps1
    # menampilkan semua profil

.EXAMPLE
    powershell -File Tools\Extract-SmartCooldownFlags.ps1 -Profile FIRDHAN
    # hanya satu profil
#>
param(
    [string]$ProfilesDir = (Join-Path (Split-Path -Parent $PSScriptRoot) "Data\profiles"),
    [string]$Profile = ""
)

$ErrorActionPreference = 'Stop'

$keys = @('SmartUses', 'SmartCooldownStartedUtc', 'SmartCooldownUntil')

function Show-ProfileFlags([string]$Path) {
    $name = [System.IO.Path]::GetFileNameWithoutExtension($Path)
    $raw = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8) -replace "^\uFEFF", ""
    $data = $raw | ConvertFrom-Json
    $flagsProp = $data.PSObject.Properties['Flags']

    Write-Host ("=== Profil: {0} ===" -f $name) -ForegroundColor Cyan
    if ($null -eq $flagsProp -or $null -eq $flagsProp.Value) {
        Write-Host "  (tidak ada section Flags)" -ForegroundColor Yellow
        Write-Host ""
        return
    }
    $flags = $flagsProp.Value

    foreach ($k in $keys) {
        $p = $flags.PSObject.Properties[$k]
        if ($null -eq $p) { Write-Host ("  {0,-26} (tidak ada)" -f $k) }
        else { Write-Host ("  {0,-26} {1}" -f $k, [string]$p.Value) }
    }

    $stCount = 0
    foreach ($p in $flags.PSObject.Properties) {
        if ($p.Name.StartsWith('PremST')) { $stCount++ }
    }
    Write-Host ("  {0,-26} {1}" -f 'PremST* flags', $stCount)

    # Hitung sisa cooldown dari flag vs UTC sekarang.
    $untilProp = $flags.PSObject.Properties['SmartCooldownUntil']
    if ($null -ne $untilProp -and -not [string]::IsNullOrWhiteSpace([string]$untilProp.Value)) {
        try {
            $until = [DateTimeOffset]::Parse([string]$untilProp.Value, [System.Globalization.CultureInfo]::InvariantCulture).UtcDateTime
            $remain = ($until - [DateTime]::UtcNow).TotalSeconds
            Write-Host ("  {0,-26} {1}" -f 'Now (UTC)', [DateTime]::UtcNow.ToString("o"))
            Write-Host ("  {0,-26} {1:N0}" -f 'Sisa cooldown (dtk)', $remain) -ForegroundColor $(if ($remain -gt 0) { 'Yellow' } else { 'Green' })
            Write-Host ("  Catatan: jika sisa <= 0 tapi kuota masih 0 di Dashboard, reset otomatis bermasalah.") -ForegroundColor Gray
        } catch {
            Write-Host ("  SmartCooldownUntil tidak bisa diparse: {0}" -f $_.Exception.Message) -ForegroundColor Red
        }
    }
    Write-Host ""
}

if ($Profile) {
    $path = Join-Path $ProfilesDir ($Profile + ".json")
    if (Test-Path $path) { Show-ProfileFlags $path }
    else { Write-Host ("Profil tidak ditemukan: " + $path) -ForegroundColor Red }
} else {
    if (Test-Path $ProfilesDir) {
        foreach ($f in (Get-ChildItem $ProfilesDir -Filter "*.json" -File -ErrorAction SilentlyContinue)) {
            Show-ProfileFlags $f.FullName
        }
    } else {
        Write-Host ("Folder profil tidak ditemukan: " + $ProfilesDir) -ForegroundColor Red
    }
}
