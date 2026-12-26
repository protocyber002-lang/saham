param()

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$compareScript = Join-Path $repoRoot 'Tools\Compare-MigrationSnapshots.ps1'
$tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("migration-snapshot-smoke-" + [guid]::NewGuid().ToString('N'))
$powerShellPath = (Get-Process -Id $PID).Path
$sourceRoot = Join-Path $tempRoot 'Source'
$backupRoot = Join-Path $tempRoot 'Backup'
$restoreRoot = Join-Path $tempRoot 'Restore'

function New-SnapshotFixture([string]$Root) {
    $dataDir = Join-Path -Path $Root -ChildPath 'Data'
    $profilesDir = Join-Path -Path $dataDir -ChildPath 'profiles'
    $null = New-Item -ItemType Directory -Path $profilesDir -Force
    $profile = @{ Player = @{ Name = 'smoke'; Money = 1000.0 }; Meta = @{} }
    $stocks = @(@{ Ticker = 'TEST'; Price = 10.0 })
    $trades = @(@{ Id = 1; Ticker = 'TEST'; Qty = 1 })
    [System.IO.File]::WriteAllText((Join-Path -Path $profilesDir -ChildPath 'smoke.json'), (ConvertTo-Json -InputObject $profile -Depth 6 -Compress), (New-Object System.Text.UTF8Encoding($false)))
    [System.IO.File]::WriteAllText((Join-Path -Path $dataDir -ChildPath 'stocks.json'), (ConvertTo-Json -InputObject $stocks -Depth 6 -Compress), (New-Object System.Text.UTF8Encoding($false)))
    [System.IO.File]::WriteAllText((Join-Path -Path $dataDir -ChildPath 'trades.json'), (ConvertTo-Json -InputObject $trades -Depth 6 -Compress), (New-Object System.Text.UTF8Encoding($false)))
}

function Invoke-CompareProcess([string]$Report, [string]$Tag) {
    $arguments = '-NoLogo -NoProfile -File "{0}" -SourceRoot "{1}" -BackupRoot "{2}" -RestoreRoot "{3}"' -f $compareScript, $sourceRoot, $backupRoot, $restoreRoot
    if ($Report) { $arguments += ' -OutputPath "{0}"' -f $Report }
    $stdout = Join-Path -Path $tempRoot -ChildPath ($Tag + '.stdout.txt')
    $stderr = Join-Path -Path $tempRoot -ChildPath ($Tag + '.stderr.txt')
    $process = Start-Process -FilePath $powerShellPath -ArgumentList $arguments -Wait -PassThru -NoNewWindow -RedirectStandardOutput $stdout -RedirectStandardError $stderr
    if ($process.ExitCode -ne 0 -and $process.ExitCode -ne 1 -and $process.ExitCode -ne 2) {
        $output = if (Test-Path -Path $stdout) { Get-Content -Path $stdout -Raw } else { '' }
        $errorOutput = if (Test-Path -Path $stderr) { Get-Content -Path $stderr -Raw } else { '' }
        throw ("Compare exited {0}: {1} {2}" -f $process.ExitCode, $output, $errorOutput)
    }
    return $process.ExitCode
}

try {
    New-SnapshotFixture -Root $sourceRoot
    New-SnapshotFixture -Root $backupRoot
    New-SnapshotFixture -Root $restoreRoot

    $sameReport = Join-Path -Path $tempRoot -ChildPath 'same.json'
    $sameCode = Invoke-CompareProcess -Report $sameReport -Tag 'same'
    if ($sameCode -ne 0) { throw ("Snapshot identik harus exit=0, aktual={0}" -f $sameCode) }
    $same = Get-Content -Path $sameReport -Raw | ConvertFrom-Json
    if ($same.Mode -ne 'READ_ONLY' -or $same.BackupPerformed) { throw 'Mode atau BackupPerformed tidak sesuai' }
    if ($same.Differences -or $same.Fatal) { throw 'Snapshot identik dilaporkan berbeda atau fatal' }
    foreach ($root in @($sourceRoot, $backupRoot, $restoreRoot)) {
        if (Test-Path -Path (Join-Path -Path $root -ChildPath 'Data\game.db')) { throw 'Comparator membuat game.db' }
    }
    Write-Host 'PASS: Snapshot identik dan tanpa pembuatan game.db'

    $changedTrades = @(
        @{ Id = 1; Ticker = 'TEST'; Qty = 1 },
        @{ Id = 2; Ticker = 'TEST2'; Qty = 2 }
    )
    [System.IO.File]::WriteAllText((Join-Path -Path $backupRoot -ChildPath 'Data\trades.json'), (ConvertTo-Json -InputObject $changedTrades -Depth 6 -Compress), (New-Object System.Text.UTF8Encoding($false)))
    $differentReport = Join-Path -Path $tempRoot -ChildPath 'different.json'
    $differentCode = Invoke-CompareProcess -Report $differentReport -Tag 'different'
    if ($differentCode -ne 1) { throw ("Perbedaan file harus exit=1, aktual={0}" -f $differentCode) }
    $different = Get-Content -Path $differentReport -Raw | ConvertFrom-Json
    $tradeItem = @($different.Files) | Where-Object { $_.Path -eq 'trades.json' } | Select-Object -First 1
    if ($null -eq $tradeItem -or $tradeItem.Match) { throw 'Perbedaan trades.json tidak terdeteksi' }
    if (-not $different.Differences) { throw 'Report Differences harus true' }
    Write-Host 'PASS: Perbedaan file terdeteksi dengan exit code 1'
    Write-Host 'MIGRATION SNAPSHOT SMOKE RESULT: 2/2 PASS'
} finally {
    Remove-Item -Path $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
}
