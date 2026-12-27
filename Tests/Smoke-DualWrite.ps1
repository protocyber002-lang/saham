param()

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'Modules\StockEconomy.ps1')
$dualWriteTool = Join-Path $repoRoot 'Tools\Reconcile-DualWrite.ps1'
$tempRoot = Join-Path ([IO.Path]::GetTempPath()) ("dual-write-smoke-" + [Guid]::NewGuid().ToString('N'))
$powerShellPath = (Get-Process -Id $PID).Path
$passed = 0
$total = 0
$script:MirrorCalls = New-Object System.Collections.Generic.List[object]
$script:MirrorResult = $true

function Assert-SmokeDualWrite([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}

function Pass-SmokeDualWrite([string]$Message) {
    $script:passed++
    Write-Host ("PASS: {0}" -f $Message)
}

function Write-SmokeDualWriteJson([string]$Path, [string]$Content) {
    [IO.File]::WriteAllText($Path, $Content, (New-Object System.Text.UTF8Encoding($false)))
}

function Mirror-SeAnnouncement {
    param($TimeIso, $Message, $MirrorKey = '', $Connection = $null)
    $script:MirrorCalls.Add([PSCustomObject]@{ Kind = 'announcements'; Key = $MirrorKey })
    return $script:MirrorResult
}

function Mirror-SeTrade {
    param($Entry, $Connection = $null)
    $script:MirrorCalls.Add([PSCustomObject]@{ Kind = 'trades'; Key = [string](Get-ReconField $Entry 'MirrorKey') })
    return $script:MirrorResult
}

function Invoke-SmokeDualWriteProcess([string]$Root) {
    $arguments = '-NoLogo -NoProfile -File "{0}" -RootPath "{1}"' -f $dualWriteTool, $Root
    $stdout = Join-Path $tempRoot 'missing.stdout.txt'
    $stderr = Join-Path $tempRoot 'missing.stderr.txt'
    $process = Start-Process -FilePath $powerShellPath -ArgumentList $arguments -Wait -PassThru -NoNewWindow -RedirectStandardOutput $stdout -RedirectStandardError $stderr
    return $process.ExitCode
}

try {
    $null = New-Item -ItemType Directory -Path $tempRoot -Force

    $annPath = Join-Path $tempRoot 'announcements.json'
    Write-SmokeDualWriteJson $annPath '[ ]'
    $annEntry = [PSCustomObject]@{ Time = '2026-01-01T00:00:00Z'; Message = 'hello'; MirrorKey = 'KEY1' }
    $script:MirrorCalls.Clear()
    $writeOk = Write-DualWriteJsonEntry -Path $annPath -Entry $annEntry -Kind 'announcements' -Cap 50
    $annRead = Read-ReconJsonArray $annPath
    Assert-SmokeDualWrite ($writeOk -and $annRead.Ok -and $annRead.IsArray -and $annRead.Items.Count -eq 1 -and $script:MirrorCalls.Count -eq 1) 'Empty array write gagal'
    $total++
    Pass-SmokeDualWrite 'Array kosong dan MirrorKey pertama'

    $beforeCalls = $script:MirrorCalls.Count
    $annRetryEntry = $annEntry.PSObject.Copy()
    $annRetryEntry.MirrorKey = 'key1'
    $writeOk = Write-DualWriteJsonEntry -Path $annPath -Entry $annRetryEntry -Kind 'announcements' -Cap 50
    $annRead = Read-ReconJsonArray $annPath
    Assert-SmokeDualWrite ($writeOk -and $annRead.Items.Count -eq 1 -and $script:MirrorCalls.Count -eq ($beforeCalls + 1)) 'Retry MirrorKey tidak idempotent'
    $total++
    Pass-SmokeDualWrite 'Retry idempotent tanpa duplikat JSON'

    $conflictEntry = [PSCustomObject]@{ Time = '2026-01-01T00:00:00Z'; Message = 'changed'; MirrorKey = 'KEY1' }
    $beforeCalls = $script:MirrorCalls.Count
    $writeOk = Write-DualWriteJsonEntry -Path $annPath -Entry $conflictEntry -Kind 'announcements' -Cap 50
    $annRead = Read-ReconJsonArray $annPath
    Assert-SmokeDualWrite (-not $writeOk -and $annRead.Items.Count -eq 1 -and $annRead.Items[0].Message -eq 'hello' -and $script:MirrorCalls.Count -eq $beforeCalls) 'Konflik MirrorKey mengubah JSON'
    $total++
    Pass-SmokeDualWrite 'Konflik MirrorKey ditolak tanpa overwrite'

    $badPath = Join-Path $tempRoot 'corrupt.json'
    Write-SmokeDualWriteJson $badPath '{'
    $beforeCalls = $script:MirrorCalls.Count
    $writeOk = Write-DualWriteJsonEntry -Path $badPath -Entry $annEntry -Kind 'announcements' -Cap 50
    Assert-SmokeDualWrite (-not $writeOk -and $script:MirrorCalls.Count -eq $beforeCalls -and [IO.File]::ReadAllText($badPath) -eq '{') 'JSON corrupt ditulis ulang'
    $total++
    Pass-SmokeDualWrite 'JSON corrupt ditolak dan mirror tidak dipanggil'

    $objectPath = Join-Path $tempRoot 'object.json'
    Write-SmokeDualWriteJson $objectPath '{}'
    $beforeCalls = $script:MirrorCalls.Count
    $writeOk = Write-DualWriteJsonEntry -Path $objectPath -Entry $annEntry -Kind 'announcements' -Cap 50
    Assert-SmokeDualWrite (-not $writeOk -and $script:MirrorCalls.Count -eq $beforeCalls -and [IO.File]::ReadAllText($objectPath) -eq '{}') 'JSON object diterima sebagai array'
    $total++
    Pass-SmokeDualWrite 'JSON object ditolak'

    $missingWithBackupPath = Join-Path $tempRoot 'missing-with-backup.json'
    Write-SmokeDualWriteJson "$missingWithBackupPath.bak" '[]'
    $beforeCalls = $script:MirrorCalls.Count
    $writeOk = Write-DualWriteJsonEntry -Path $missingWithBackupPath -Entry $annEntry -Kind 'announcements' -Cap 50
    Assert-SmokeDualWrite (-not $writeOk -and -not (Test-Path -LiteralPath $missingWithBackupPath) -and $script:MirrorCalls.Count -eq $beforeCalls -and [IO.File]::ReadAllText("$missingWithBackupPath.bak") -eq '[]') 'Missing primary dengan backup ditimpa'
    $total++
    Pass-SmokeDualWrite 'JSON primary hilang dengan backup ditolak'

    $invalidKeyEntry = $annEntry.PSObject.Copy()
    $invalidKeyEntry.MirrorKey = @{ invalid = 'key' }
    $beforeCalls = $script:MirrorCalls.Count
    $writeOk = Write-DualWriteJsonEntry -Path $annPath -Entry $invalidKeyEntry -Kind 'announcements' -Cap 50
    Assert-SmokeDualWrite (-not $writeOk -and $script:MirrorCalls.Count -eq $beforeCalls) 'MirrorKey objek diterima'
    $total++
    Pass-SmokeDualWrite 'MirrorKey objek atau array ditolak'

    $directoryPath = Join-Path $tempRoot 'directory.json'
    $null = New-Item -ItemType Directory -Path $directoryPath -Force
    $beforeCalls = $script:MirrorCalls.Count
    $writeOk = Write-DualWriteJsonEntry -Path $directoryPath -Entry $annEntry -Kind 'announcements' -Cap 50
    Assert-SmokeDualWrite (-not $writeOk -and $script:MirrorCalls.Count -eq $beforeCalls) 'Write failure tetap memanggil mirror'
    $total++
    Pass-SmokeDualWrite 'Write failure tidak memanggil mirror'

    $script:MirrorResult = $false
    $gapPath = Join-Path $tempRoot 'mirror-gap.json'
    $writeOk = Write-DualWriteJsonEntry -Path $gapPath -Entry $annEntry -Kind 'announcements' -Cap 50
    $script:MirrorResult = $true
    $gapRead = Read-ReconJsonArray $gapPath
    $gapResult = Invoke-DualWriteReconciliation -JsonItems $gapRead.Items -DbItems @() -Kind 'announcements' -Cap 50
    Assert-SmokeDualWrite ($writeOk -and $gapRead.Items.Count -eq 1 -and $gapResult.Status -eq 'REVIEW' -and $gapResult.JsonOnly -eq 1) 'Mirror failure menghilangkan JSON atau drift'
    $total++
    Pass-SmokeDualWrite 'Mirror failure meninggalkan JSON dan terlihat sebagai REVIEW'

    $capPath = Join-Path $tempRoot 'cap.json'
    for ($i = 1; $i -le 3; $i++) {
        $capOk = Write-DualWriteAnnouncement -Path $capPath -TimeIso ([DateTime]::UtcNow.ToString('o')) -Message ("m{0}" -f $i) -MirrorKey ("K{0}" -f $i) -Cap 2
        Assert-SmokeDualWrite $capOk ("Cap write gagal pada {0}" -f $i)
    }
    $capRead = Read-ReconJsonArray $capPath
    Assert-SmokeDualWrite ($capRead.Items.Count -eq 2 -and $capRead.Items[0].Message -eq 'm2' -and $capRead.Items[1].Message -eq 'm3') 'Cap retensi tidak benar'
    $total++
    Pass-SmokeDualWrite 'Cap retensi mempertahankan entri terbaru'

    $wrapperAnnPath = Join-Path $tempRoot 'wrapper-announcements.json'
    $wrapperTradePath = Join-Path $tempRoot 'wrapper-trades.json'
    $Global:AnnouncementsPath = $wrapperAnnPath
    $Global:TradesPath = $wrapperTradePath
    $script:MirrorCalls.Clear()
    $wrapperOutput = @(Add-SeAnnouncement 'wrapper announcement' 'W1')
    $wrapperTradeOk = Send-TradeLog @{ Ticker = 'TEST'; Side = 'BELI'; Qty = 1; Price = 2; Trader = 'smoke'; MirrorKey = 'W2'; Sec = 123; Time = '2026-01-01T00:00:00Z' }
    $wrapperAnnRead = Read-ReconJsonArray $wrapperAnnPath
    $wrapperTradeRead = Read-ReconJsonArray $wrapperTradePath
    Assert-SmokeDualWrite ($wrapperOutput.Count -eq 0 -and $wrapperTradeOk -and $wrapperAnnRead.Items.Count -eq 1 -and $wrapperTradeRead.Items.Count -eq 1 -and $script:MirrorCalls.Count -eq 2) 'Caller dual-write tidak terintegrasi'
    $total++
    Pass-SmokeDualWrite 'Caller announcement dan trade memakai writer bersama'

    $tradePath = Join-Path $tempRoot 'trades.json'
    $trade1 = [PSCustomObject]@{ Ticker = 'TEST'; Side = 'BELI'; Qty = 1; Price = 10; Trader = 'smoke'; Sec = 123; Time = '2026-01-01T00:00:00Z'; MirrorKey = 'T1' }
    $trade2 = [PSCustomObject]@{ Ticker = 'TEST'; Side = 'BELI'; Qty = 1; Price = 10; Trader = 'smoke'; Sec = 123; Time = '2026-01-01T00:00:00Z'; MirrorKey = 'T2' }
    $tradeOk1 = Write-DualWriteJsonEntry -Path $tradePath -Entry $trade1 -Kind 'trades' -Cap 500
    $tradeOk2 = Write-DualWriteJsonEntry -Path $tradePath -Entry $trade2 -Kind 'trades' -Cap 500
    $tradeRead = Read-ReconJsonArray $tradePath
    Assert-SmokeDualWrite ($tradeOk1 -and $tradeOk2 -and $tradeRead.Items.Count -eq 2) 'Duplicate natural record terhapus'
    $total++
    Pass-SmokeDualWrite 'Duplicate natural record tetap distinct'

    $legacyTradeJson = [PSCustomObject]@{ Ticker = 'TEST'; Side = 'BELI'; Qty = 1; Price = 10; Trader = 'smoke'; Sec = 123; Time = '2026-01-01T00:00:00Z' }
    $legacyTradeDb = [PSCustomObject]@{ DbRowId = 20; Ticker = 'TEST'; Side = 'BELI'; Qty = 1; Price = 10; Trader = 'smoke'; Sec = 123; Time = '2026-01-01T00:00:00Z' }
    $legacyDuplicateResult = Invoke-DualWriteReconciliation -JsonItems @($legacyTradeJson, $legacyTradeJson) -DbItems @($legacyTradeDb) -Kind 'trades' -Cap 500
    Assert-SmokeDualWrite ($legacyDuplicateResult.Matched -eq 1 -and $legacyDuplicateResult.JsonOnly -eq 1 -and $legacyDuplicateResult.DbOnly -eq 0 -and $legacyDuplicateResult.DuplicateMirrorKeys -eq 0) 'Duplicate legacy record hilang'
    $total++
    Pass-SmokeDualWrite 'Duplicate legacy tanpa MirrorKey tetap preservasi multiset'

    $invalidTrade = [PSCustomObject]@{ Ticker = 'TEST'; Side = 'BELI'; Price = 10; Trader = 'smoke'; Sec = 123; Time = '2026-01-01T00:00:00Z'; MirrorKey = 'T3' }
    $beforeCalls = $script:MirrorCalls.Count
    $invalidOk = Write-DualWriteJsonEntry -Path $tradePath -Entry $invalidTrade -Kind 'trades' -Cap 500
    $fractionTrade = [PSCustomObject]@{ Ticker = 'TEST'; Side = 'BELI'; Qty = 1; Price = 10; Trader = 'smoke'; Sec = 123.5; Time = '2026-01-01T00:00:00Z'; MirrorKey = 'T4' }
    $fractionOk = Write-DualWriteJsonEntry -Path $tradePath -Entry $fractionTrade -Kind 'trades' -Cap 500
    Assert-SmokeDualWrite (-not $invalidOk -and -not $fractionOk -and $script:MirrorCalls.Count -eq $beforeCalls) 'Trade invalid atau Sec pecahan diterima'
    $total++
    Pass-SmokeDualWrite 'Trade invalid dan Sec pecahan ditolak'

    $dbAnn = [PSCustomObject]@{ DbRowId = 1; Time = '2026-01-01T07:00:00+07:00'; Message = 'hello'; MirrorKey = 'KEY1' }
    $keyedResult = Invoke-DualWriteReconciliation -JsonItems @($annEntry) -DbItems @($dbAnn) -Kind 'announcements' -Cap 50
    $legacyJson = [PSCustomObject]@{ Time = '2026-01-01T00:00:00Z'; Message = 'legacy' }
    $legacyDb = [PSCustomObject]@{ DbRowId = 2; Time = '2026-01-01T07:00:00+07:00'; Message = 'legacy' }
    $legacyResult = Invoke-DualWriteReconciliation -JsonItems @($legacyJson) -DbItems @($legacyDb) -Kind 'announcements' -Cap 50
    $dbTrade = [PSCustomObject]@{ DbRowId = 3; Ticker = 'TEST'; Side = 'BELI'; Qty = 1; Price = 10; Trader = 'smoke'; Sec = 123; Time = '2026-01-01T07:00:00+07:00'; MirrorKey = 'T1' }
    $tradeResult = Invoke-DualWriteReconciliation -JsonItems @($trade1) -DbItems @($dbTrade) -Kind 'trades' -Cap 500
    Assert-SmokeDualWrite ($keyedResult.Status -eq 'OK' -and $legacyResult.Status -eq 'OK' -and $tradeResult.Status -eq 'OK') 'Normalization atau legacy matching gagal'
    $total++
    Pass-SmokeDualWrite 'UTC offset, keyed, dan legacy record cocok'

    $duplicateResult = Invoke-DualWriteReconciliation -JsonItems @($annEntry, $annEntry) -DbItems @($dbAnn) -Kind 'announcements' -Cap 50
    Assert-SmokeDualWrite ($duplicateResult.DuplicateMirrorKeys -ge 1 -and $duplicateResult.Status -eq 'REVIEW') 'Duplicate MirrorKey tidak terdeteksi'
    $total++
    Pass-SmokeDualWrite 'Duplicate MirrorKey menghasilkan REVIEW'

    $invalidResult = Invoke-DualWriteReconciliation -JsonItems @($invalidTrade) -DbItems @($dbTrade) -Kind 'trades' -Cap 500
    Assert-SmokeDualWrite ($invalidResult.ReadErrors -gt 0 -and $invalidResult.Matched -eq 0 -and $invalidResult.Status -eq 'FATAL') 'Record invalid ikut match'
    $total++
    Pass-SmokeDualWrite 'Record invalid tidak match valid record'

    $serialized = $gapResult | ConvertTo-Json -Depth 10 -Compress
    Assert-SmokeDualWrite (-not $serialized.Contains('KEY1') -and -not $serialized.Contains('hello') -and -not $serialized.Contains('2026-01-01') -and -not $serialized.Contains('TimeKey')) 'Report membocorkan data mentah'
    $total++
    Pass-SmokeDualWrite 'Safe output tidak mengekspos key, pesan, waktu, atau TimeKey'

    $j1 = [PSCustomObject]@{ Time = '2026-01-01T00:00:00Z'; Message = 'j1'; MirrorKey = 'J1' }
    $j2 = [PSCustomObject]@{ Time = '2026-01-01T01:00:00Z'; Message = 'j2'; MirrorKey = 'J2' }
    $d1 = [PSCustomObject]@{ DbRowId = 11; Time = $j1.Time; Message = $j1.Message; MirrorKey = $j1.MirrorKey }
    $d2 = [PSCustomObject]@{ DbRowId = 12; Time = $j2.Time; Message = $j2.Message; MirrorKey = $j2.MirrorKey }
    $old = [PSCustomObject]@{ DbRowId = 13; Time = '2025-12-31T00:00:00Z'; Message = 'old'; MirrorKey = 'OLD' }
    $recent = [PSCustomObject]@{ DbRowId = 14; Time = '2026-01-02T00:00:00Z'; Message = 'recent'; MirrorKey = 'RECENT' }
    $mixedResult = Invoke-DualWriteReconciliation -JsonItems @($j1, $j2) -DbItems @($d1, $d2, $old, $recent) -Kind 'announcements' -Cap 2
    Assert-SmokeDualWrite ($mixedResult.Status -eq 'REVIEW' -and $mixedResult.DbOnly -eq 2 -and $mixedResult.RetentionCandidateItems -eq 1) 'Status campuran retensi/review salah'
    $total++
    Pass-SmokeDualWrite 'Campuran retensi dan review menjadi REVIEW'

    $missingRoot = Join-Path $tempRoot 'missing'
    $null = New-Item -ItemType Directory -Path $missingRoot -Force
    $missingCode = Invoke-SmokeDualWriteProcess $missingRoot
    Assert-SmokeDualWrite ($missingCode -eq 2) ("Missing Data harus exit=2, aktual=" + $missingCode)
    Assert-SmokeDualWrite (-not (Test-Path (Join-Path $missingRoot 'Data\game.db'))) 'Tool membuat game.db saat data missing'
    $total++
    Pass-SmokeDualWrite 'Missing Data exit code 2 dan tanpa game.db'

    Write-Host ("DUAL_WRITE SMOKE RESULT: {0}/{1} PASS" -f $passed, $total)
} finally {
    Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
}
