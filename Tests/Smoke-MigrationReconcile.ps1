param()

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'Modules\MigrationReconcile.ps1')
$reconcileScript = Join-Path $repoRoot 'Tools\Reconcile-Migration.ps1'
$tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("migration-reconcile-smoke-" + [guid]::NewGuid().ToString('N'))
$powerShellPath = (Get-Process -Id $PID).Path
$passed = 0
$total = 0

function Assert-SmokeReconcile([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}

function Write-SmokeJson([string]$Path, [string]$Content) {
    [System.IO.File]::WriteAllText($Path, $Content, (New-Object System.Text.UTF8Encoding($false)))
}

function Invoke-SmokeReconcileProcess([string]$Root, [string]$Report) {
    $arguments = '-NoLogo -NoProfile -File "{0}" -RootPath "{1}" -ReferenceUtc "2026-01-02T00:00:00Z"' -f $reconcileScript, $Root
    if ($Report) { $arguments += ' -OutputPath "{0}"' -f $Report }
    $stdout = Join-Path $tempRoot 'missing.stdout.txt'
    $stderr = Join-Path $tempRoot 'missing.stderr.txt'
    $process = Start-Process -FilePath $powerShellPath -ArgumentList $arguments -Wait -PassThru -NoNewWindow -RedirectStandardOutput $stdout -RedirectStandardError $stderr
    return $process.ExitCode
}

function Pass-SmokeReconcile([string]$Message) {
    $script:passed++
    Write-Host ("PASS: {0}" -f $Message)
}

try {
    $null = New-Item -ItemType Directory -Path $tempRoot -Force
    $jsonCases = @(
        @{ Name = 'empty'; Content = '[]'; Array = $true; Count = 0 },
        @{ Name = 'whitespace-empty'; Content = '[ ]'; Array = $true; Count = 0 },
        @{ Name = 'one'; Content = '[{"Id":1}]'; Array = $true; Count = 1 },
        @{ Name = 'many'; Content = '[{"Id":1},{"Id":2}]'; Array = $true; Count = 2 },
        @{ Name = 'object'; Content = '{"Player":{"Money":1000}}'; Array = $false; Count = 1 }
    )
    foreach ($case in $jsonCases) {
        $path = Join-Path $tempRoot ($case.Name + '.json')
        Write-SmokeJson $path $case.Content
        $read = Read-ReconJsonArray $path
        Assert-SmokeReconcile $read.Ok ("JSON case gagal dibaca: " + $case.Name)
        Assert-SmokeReconcile ($read.IsArray -eq $case.Array) ("Bentuk array salah: " + $case.Name)
        Assert-SmokeReconcile ($read.Items.Count -eq $case.Count) ("Jumlah item salah: " + $case.Name)
    }
    $total++
    Pass-SmokeReconcile 'JSON empty, one-element, multi-element, dan profile object'

    $timeA = ConvertTo-ReconTimeKey '2026-01-01T00:00:00Z'
    $timeB = ConvertTo-ReconTimeKey '2026-01-01T07:00:00+07:00'
    Assert-SmokeReconcile ($null -ne $timeA -and $timeA -eq $timeB) 'Timestamp UTC dan offset tidak normalize sama'
    $total++
    Pass-SmokeReconcile 'Normalisasi timestamp UTC dan offset'

    $jsonTrade = [PSCustomObject]@{ Ticker = 'TEST'; Side = 'BELI'; Qty = 1.0; Price = 10.0; Trader = 'smoke'; Sec = 123; Time = '2026-01-01T00:00:00Z' }
    $dbTrade = [PSCustomObject]@{ Ticker = 'TEST'; Side = 'BELI'; Qty = 1; Price = 10; Trader = 'smoke'; Sec = 123; Time = '2026-01-01T07:00:00+07:00' }
    Assert-SmokeReconcile ((ConvertTo-ReconTradeKey $jsonTrade 'Exact') -eq (ConvertTo-ReconTradeKey $dbTrade 'Exact')) 'Trade key Exact tidak cocok'
    $total++
    Pass-SmokeReconcile 'Trade key Exact dan normalisasi numeric/time'

    Assert-SmokeReconcile ((ConvertTo-ReconIntegerKey 123.0) -eq '123') 'Integer valid tidak dinormalisasi benar'
    Assert-SmokeReconcile ($null -eq (ConvertTo-ReconIntegerKey 123.5)) 'Integer pecahan tidak boleh dibulatkan'
    Assert-SmokeReconcile ($null -eq (ConvertTo-ReconIntegerKey $true)) 'Boolean tidak boleh dianggap integer'
    Assert-SmokeReconcile ($null -eq (ConvertTo-ReconNumberKey $false)) 'Boolean tidak boleh dianggap number'
    $total++
    Pass-SmokeReconcile 'Integer pecahan dan boolean tidak dianggap valid'

    $r1 = New-ReconRecord 'A' 'x' '1' 'JsonIndex' '' '' $false
    $r2 = New-ReconRecord 'A' 'x' '2' 'JsonIndex' '' '' $false
    $d1 = New-ReconRecord 'A' 'x' '11' 'DbRowId' '' '' $false
    $multi = Compare-ReconMultiset @($r1, $r2) @($d1)
    Assert-SmokeReconcile ($multi.Matched -eq 1 -and $multi.JsonNotInDb -eq 1 -and $multi.DbNotInJson -eq 0) 'Multiset duplikat tidak preservasi'
    $total++
    Pass-SmokeReconcile 'Multiset duplikat'

    $invalid = New-ReconRecord 'A' 'x' '3' 'JsonIndex' '' '' $true
    $valid = New-ReconRecord 'A' 'x' '12' 'DbRowId' '' '' $false
    $invalidResult = Compare-ReconMultiset @($invalid) @($valid)
    Assert-SmokeReconcile ($invalidResult.Matched -eq 0 -and $invalidResult.ReadErrors -eq 1) 'Record invalid ikut match atau tidak dihitung error'
    $total++
    Pass-SmokeReconcile 'Record invalid tidak match record valid'

    $jsonKey = New-ReconRecord 'SecretProfileName' '123456.78' '1' 'JsonIndex' '' '' $false
    $dbDifferent = New-ReconRecord 'SecretProfileName' '999999.99' '11' 'DbRowId' '' '' $false
    $keyed = Compare-ReconKeyed @($jsonKey) @($dbDifferent)
    Assert-SmokeReconcile ($keyed.ValueDiff -eq 1 -and $keyed.Matched -eq 0) 'Money/status diff tidak terdeteksi'
    $serialized = $keyed | ConvertTo-Json -Depth 8 -Compress
    Assert-SmokeReconcile (-not $serialized.Contains('SecretProfileName') -and -not $serialized.Contains('123456.78') -and -not $serialized.Contains('999999.99')) 'Report membocorkan key/value mentah'
    $safeRecord = ConvertTo-ReconSafeRecord $jsonKey 'SecretProfileName' '123456.78'
    Assert-SmokeReconcile ($null -eq $safeRecord.PSObject.Properties['TimeKey']) 'Safe record masih mengandung TimeKey'
    $total += 2
    Pass-SmokeReconcile 'Keyed diff dan privasi hash'
    Pass-SmokeReconcile 'Safe record tidak mengekspos TimeKey'

    $oldRecord = New-ReconRecord 'OLD' '' '1' 'DbRowId' '' (ConvertTo-ReconTimeKey '2025-12-01T00:00:00Z') $false
    $newRecord = New-ReconRecord 'NEW' '' '2' 'DbRowId' '' (ConvertTo-ReconTimeKey '2026-01-01T23:59:00Z') $false
    $jsonRecords = @((New-ReconRecord 'JSON' '' '0' 'JsonIndex' '' (ConvertTo-ReconTimeKey '2026-01-01T00:00:00Z') $false))
    $oldestJsonTime = Get-ReconOldestTimeKey $jsonRecords
    Assert-SmokeReconcile ((Get-ReconCapAssessment $oldRecord 500 500 $oldestJsonTime) -eq 'RETENTION_CANDIDATE_CAP') 'Record lama seharusnya kandidat retensi'
    Assert-SmokeReconcile ((Get-ReconCapAssessment $newRecord 500 500 $oldestJsonTime) -eq 'REVIEW') 'Record baru tidak boleh jadi kandidat retensi'
    Assert-SmokeReconcile ((Get-ReconCapAssessment $oldRecord 499 500 $oldestJsonTime) -eq 'REVIEW') 'Cap belum tercapai harus review'
    $total++
    Pass-SmokeReconcile 'Retensi cap hanya untuk record lebih tua dari JSON terlama'

    Assert-SmokeReconcile ((Get-ReconRetentionStatus 'RETENTION_CANDIDATE' 2 1 $false) -eq 'REVIEW') 'Status campuran retensi dan review harus REVIEW'
    Assert-SmokeReconcile ((Get-ReconRetentionStatus 'RETENTION_CANDIDATE' 2 2 $false) -eq 'RETENTION_CANDIDATE') 'Semua kandidat retensi harus tetap kandidat'
    Assert-SmokeReconcile ((Get-ReconRetentionStatus 'RETENTION_CANDIDATE' 2 1 $true) -eq 'FATAL') 'Error baca tidak boleh tertimpa status retensi'
    $total++
    Pass-SmokeReconcile 'Status campuran retensi/review dan fatal'

    $missingRoot = Join-Path $tempRoot 'missing'
    $null = New-Item -ItemType Directory -Path $missingRoot -Force
    $missingCode = Invoke-SmokeReconcileProcess $missingRoot ''
    Assert-SmokeReconcile ($missingCode -eq 2) ("Missing Data harus exit=2, aktual=" + $missingCode)
    Assert-SmokeReconcile (-not (Test-Path (Join-Path $missingRoot 'Data\game.db'))) 'Tool membuat game.db saat data missing'
    $total++
    Pass-SmokeReconcile 'Missing Data exit code 2 dan tanpa pembuatan game.db'

    Write-Host ("MIGRATION RECONCILE SMOKE RESULT: {0}/{1} PASS" -f $passed, $total)
} finally {
    Remove-Item $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
}
