param(
    [switch]$Force
)

$ErrorActionPreference = 'Stop'

$scriptPattern = '(?i)(^|[\\/])(DashboardGUI|MarketEngine|ServerGUI|AdminGUI|TUI|Start-Game|Start-RestartCenter|Start-FinancialGUI|Server)\.(ps1|vbs)'

$targets = @(
    Get-CimInstance Win32_Process |
        Where-Object {
            $_.ProcessId -ne $PID -and
            $_.Name -match '^(powershell|pwsh|wscript|cscript)\.exe$' -and
            $_.CommandLine -match $scriptPattern
        } |
        Select-Object ProcessId, Name, CommandLine
)

if ($targets.Count -eq 0) {
    Write-Host 'Tidak ada proses target yang ditemukan.'
    return
}

Write-Host 'Target yang akan ditutup:'
$targets | Format-List ProcessId, Name, CommandLine

Write-Warning 'Force kill dapat mengganggu penulisan stocks.json dan meninggalkan file tmp atau data tidak konsisten.'

if (-not $Force) {
    Write-Host 'Periksa target di atas. Jalankan ulang dengan -Force jika yakin.'
    return
}

$answer = Read-Host "Ketik STOP untuk memaksa menutup $($targets.Count) proses"
if ($answer -cne 'STOP') {
    Write-Host 'Dibatalkan.'
    return
}

foreach ($target in $targets) {
    try {
        $process = Get-Process -Id $target.ProcessId -ErrorAction Stop
        $null = $process.CloseMainWindow()
    } catch {
    }
}

Start-Sleep -Seconds 3

foreach ($target in $targets) {
    $process = Get-Process -Id $target.ProcessId -ErrorAction SilentlyContinue

    if ($null -eq $process) {
        Write-Host "PID $($target.ProcessId) sudah tidak aktif."
        continue
    }

    try {
        Stop-Process -Id $target.ProcessId -Force -ErrorAction Stop
        Write-Host "Dihentikan: PID $($target.ProcessId) $($target.Name)"
    } catch {
        Write-Warning "Gagal menghentikan PID $($target.ProcessId): $($_.Exception.Message)"
    }
}