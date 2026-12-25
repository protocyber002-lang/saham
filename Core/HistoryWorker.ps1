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
foreach ($ticker in @($TickerCsv -split ',')) {
    $ticker = [string]$ticker.Trim()
    if ([string]::IsNullOrWhiteSpace($ticker)) { continue }
    $points = $null
    try {
        $rows = Get-StockHistoryDB -Ticker $ticker -Limit 1000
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
    $result[$ticker] = $points
}

return @{ Result = $result }
