param()

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$auditScript = Join-Path $repoRoot 'Tools\Audit-Migration.ps1'
$tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("migration-audit-smoke-" + [guid]::NewGuid().ToString('N'))
$powerShellPath = (Get-Process -Id $PID).Path

function Invoke-AuditProcess([string]$Root, [string]$Report, [switch]$AllowMissingData) {
    $arguments = '-NoLogo -NoProfile -File "{0}" -RootPath "{1}"' -f $auditScript, $Root
    if ($Report) { $arguments += ' -OutputPath "{0}"' -f $Report }
    if ($AllowMissingData) { $arguments += ' -AllowMissingData' }
    $stdout = "$Root.stdout.txt"
    $stderr = "$Root.stderr.txt"
    $process = Start-Process -FilePath $powerShellPath -ArgumentList $arguments -Wait -PassThru -NoNewWindow -RedirectStandardOutput $stdout -RedirectStandardError $stderr
    if ($process.ExitCode -ne 0 -and $process.ExitCode -ne 2) {
        $output = if (Test-Path $stdout) { Get-Content $stdout -Raw } else { '' }
        $errorOutput = if (Test-Path $stderr) { Get-Content $stderr -Raw } else { '' }
        throw ("Audit exited {0}: {1} {2}" -f $process.ExitCode, $output, $errorOutput)
    }
    return $process.ExitCode
}

try {
    $dataDir = Join-Path $tempRoot 'Data'
    $profilesDir = Join-Path $dataDir 'profiles'
    $null = New-Item -ItemType Directory -Path $profilesDir -Force
    $profile = @{ Player = @{ Name = 'smoke'; Money = 1000.0 }; Meta = @{} }
    $stocks = @(
        @{ Ticker = 'TEST'; Price = 10.0; History = @(@{ Time = '2026-01-01T00:00:00Z'; Price = 10.0 }) },
        @{ Ticker = 'TEST2'; Price = 20.0 }
    )
    $companies = @(@{ Ticker = 'TEST'; Name = 'Test Corp' })
    [System.IO.File]::WriteAllText((Join-Path $profilesDir 'smoke.json'), (ConvertTo-Json -InputObject $profile -Depth 6 -Compress), (New-Object System.Text.UTF8Encoding($false)))
    [System.IO.File]::WriteAllText((Join-Path $dataDir 'stocks.json'), (ConvertTo-Json -InputObject $stocks -Depth 6 -Compress), (New-Object System.Text.UTF8Encoding($false)))
    [System.IO.File]::WriteAllText((Join-Path $dataDir 'companies.json'), (ConvertTo-Json -InputObject $companies -Depth 6 -Compress), (New-Object System.Text.UTF8Encoding($false)))

    $reportPath = Join-Path $tempRoot 'report.json'
    $code = Invoke-AuditProcess -Root $tempRoot -Report $reportPath -AllowMissingData
    if ($code -ne 0) { throw ("Audit tiruan exit={0}" -f $code) }
    if (Test-Path (Join-Path $dataDir 'game.db')) { throw 'Audit membuat game.db' }
    $report = Get-Content $reportPath -Raw | ConvertFrom-Json
    $profileItem = @($report.Json) | Where-Object { $_.Name -eq 'profiles' } | Select-Object -First 1
    $stockItem = @($report.Json) | Where-Object { $_.Name -eq 'stocks' } | Select-Object -First 1
    if ($profileItem.Entries -ne 1 -or $stockItem.Entries -ne 2 -or $stockItem.HistoryPoints -ne 1) {
        throw 'Inventory JSON tidak sesuai'
    }
    if ($report.BackupPerformed) { throw 'BackupPerformed harus false' }
    Write-Host 'PASS: Audit-Migration inventory JSON dan read-only DB check'

    $emptyRoot = Join-Path $tempRoot 'empty'
    $null = New-Item -ItemType Directory -Path $emptyRoot -Force
    $missingCode = Invoke-AuditProcess -Root $emptyRoot -Report ''
    if ($missingCode -ne 2) { throw ("Data missing harus exit=2, aktual={0}" -f $missingCode) }
    Write-Host 'PASS: Audit-Migration missing Data exit code'
    Write-Host 'MIGRATION AUDIT SMOKE RESULT: 2/2 PASS'
} finally {
    Remove-Item $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
}
