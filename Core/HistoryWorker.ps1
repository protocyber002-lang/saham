param(
    [Parameter(Mandatory = $true)][string]$Root,
    [Parameter(Mandatory = $true)][string]$TickerCsv
)

. (Join-Path $Root "Modules\Storage.ps1")
. (Join-Path $Root "Modules\Db.ps1")
. (Join-Path $Root "Modules\DataStore.ps1")

function Convert-WorkerPoint($point) {
    if ($null -eq $point -or $point -is [double] -or $point -is [int]) { return $point }
    $time = Get-EntryField $point 'Time'
    $o = Get-EntryField $point 'O'
    $h = Get-EntryField $point 'H'
    $l = Get-EntryField $point 'L'
    $c = Get-EntryField $point 'C'
    $price = Get-EntryField $point 'Price'
    if ($null -eq $price) { $price = $c }
    if ($null -eq $time -and $null -eq $o -and $null -eq $h -and $null -eq $l -and $null -eq $c -and $null -eq $price) { return $point }
    $timeText = $null
    if ($time -is [DateTime] -or $time -is [DateTimeOffset]) { $timeText = $time.ToString("o") }
    elseif ($null -ne $time) { $timeText = [string]$time }
    $priceValue = 0.0; if ($null -ne $price) { $priceValue = [double]$price }
    $oValue = $priceValue; if ($null -ne $o) { $oValue = [double]$o }
    $hValue = $priceValue; if ($null -ne $h) { $hValue = [double]$h }
    $lValue = $priceValue; if ($null -ne $l) { $lValue = [double]$l }
    $cValue = $priceValue; if ($null -ne $c) { $cValue = [double]$c }
    return [PSCustomObject]@{ Time = $timeText; O = $oValue; H = $hValue; L = $lValue; C = $cValue; Price = $priceValue }
}

function Get-WorkerHistory([string]$Ticker) {
    $connection = $null
    $command = $null
    $reader = $null
    try {
        $database = Join-Path $Root "Data\game.db"
        if (-not (Test-Path $database)) { return $null }
        Import-DbAssembly | Out-Null
        $connection = New-Object System.Data.SQLite.SQLiteConnection
        $connection.ConnectionString = ("Data Source={0};Version=3;Read Only=True;" -f $database)
        $connection.Open()
        $command = $connection.CreateCommand()
        $command.CommandText = "SELECT TimeIso, O, H, L, C FROM stock_history WHERE Ticker = @ticker ORDER BY TimeIso DESC LIMIT 1000;"
        $command.CommandTimeout = 10
        $null = $command.Parameters.AddWithValue("@ticker", $Ticker)
        $reader = $command.ExecuteReader()
        $rows = New-Object System.Collections.Generic.List[object]
        while ($reader.Read()) {
            $rows.Add([PSCustomObject]@{
                Time = [string]$reader.GetValue(0)
                O = [double]$reader.GetValue(1)
                H = [double]$reader.GetValue(2)
                L = [double]$reader.GetValue(3)
                C = [double]$reader.GetValue(4)
            })
        }
        $ordered = New-Object System.Collections.Generic.List[object]
        for ($i = $rows.Count - 1; $i -ge 0; $i--) { $ordered.Add($rows[$i]) }
        $result = $ordered.ToArray()
        return ,$result
    } catch { return $null } finally {
        if ($null -ne $reader) { try { $reader.Dispose() } catch { } }
        if ($null -ne $command) { try { $command.Dispose() } catch { } }
        if ($null -ne $connection) { try { $connection.Dispose() } catch { } }
    }
}

$stocks = @()
try { $stocks = Read-JsonSafe (Join-Path $Root "Data\stocks.json") @() } catch { $stocks = @() }
if ($null -eq $stocks) { $stocks = @() }
$byTicker = @{}
foreach ($stock in $stocks) {
    try {
        $ticker = [string]$stock.Ticker
        if (-not [string]::IsNullOrWhiteSpace($ticker)) { $byTicker[$ticker] = $stock }
    } catch { }
}

$result = @{}
$failed = @{}
$database = Join-Path $Root "Data\game.db"
$databaseExists = Test-Path $database
foreach ($ticker in @($TickerCsv -split ',')) {
    $ticker = [string]$ticker.Trim()
    if ([string]::IsNullOrWhiteSpace($ticker)) { continue }
    $points = $null
    $readFailed = $false
    try {
        $rows = $null
        for ($attempt = 0; $attempt -lt 3; $attempt++) {
            $rows = Get-WorkerHistory $ticker
            if ($null -ne $rows) { break }
            if (-not $databaseExists -or $attempt -eq 2) { break }
            Start-Sleep -Milliseconds 200
        }
        if ($null -eq $rows -and $databaseExists) { $readFailed = $true }
        if ($null -ne $rows -and @($rows).Count -gt 0) {
            $list = New-Object System.Collections.Generic.List[object]
            foreach ($row in @($rows)) {
                $converted = Convert-WorkerPoint $row
                if ($null -ne $converted) { $list.Add($converted) }
            }
            $points = $list.ToArray()
        }
    } catch { $points = $null }
    if ($null -eq $points) {
        $points = @()
        if ($byTicker.ContainsKey($ticker)) {
            try {
                $history = Get-EntryField ($byTicker[$ticker]) 'History'
                if ($null -ne $history) {
                    $list = New-Object System.Collections.Generic.List[object]
                    foreach ($point in @($history)) {
                        $converted = Convert-WorkerPoint $point
                        if ($null -ne $converted) { $list.Add($converted) }
                    }
                    $points = $list.ToArray()
                }
            } catch { $points = @() }
        }
    }
    if (@($points).Count -gt 0) { $readFailed = $false }
    if ($readFailed -and @($points).Count -eq 0) { $failed[$ticker] = $true }
    elseif ($failed.ContainsKey($ticker)) { $null = $failed.Remove($ticker) }
    $result[$ticker] = $points
}

return @{ Result = $result; Failed = $failed }
