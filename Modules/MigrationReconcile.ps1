function Get-ReconField {
    param($Object, [string]$Name)
    if ($null -eq $Object) { return $null }
    try {
        if ($Object -is [System.Collections.IDictionary]) {
            if ($Object.Contains($Name)) { return $Object[$Name] }
            foreach ($key in $Object.Keys) {
                if ([string]$key -ieq $Name) { return $Object[$key] }
            }
        } else {
            $property = $Object.PSObject.Properties[$Name]
            if ($null -ne $property) { return $property.Value }
            foreach ($property in $Object.PSObject.Properties) {
                if ($property.Name -ieq $Name) { return $property.Value }
            }
        }
    } catch { }
    return $null
}

function Read-ReconJsonArray([string]$Path) {
    $items = New-Object System.Collections.Generic.List[object]
    $result = [PSCustomObject]@{ Ok = $false; Items = $items; Error = $null; IsArray = $false }
    if (-not (Test-Path -Path $Path)) {
        $result.Error = 'MISSING'
        return $result
    }
    try {
        $raw = [System.IO.File]::ReadAllText($Path, (New-Object System.Text.UTF8Encoding($false)))
        if ([string]::IsNullOrWhiteSpace($raw)) { throw 'File JSON kosong' }
        $parsed = $null
        $parsed = ConvertFrom-Json -InputObject $raw -ErrorAction Stop
        if ($null -eq $parsed) {
            if ($raw.Trim() -match '^\[\s*\]$') {
                $result.IsArray = $true
                $result.Ok = $true
                return $result
            }
            throw 'JSON tidak menghasilkan objek'
        }
        if ($raw.TrimStart().StartsWith('[')) { $result.IsArray = $true }
        if ($parsed -is [System.Collections.IEnumerable] -and $parsed -isnot [string] -and $parsed -isnot [System.Collections.IDictionary]) {
            foreach ($item in $parsed) { $items.Add($item) }
        } else {
            $items.Add($parsed)
        }
        $result.Ok = $true
    } catch {
        $result.Error = $_.Exception.Message
    }
    return $result
}

function ConvertTo-ReconNumberKey($Value) {
    if ($null -eq $Value) { return $null }
    if ($Value -is [bool] -or $Value -is [DateTime] -or $Value -is [DateTimeOffset]) { return $null }
    if ($Value -is [System.Collections.IEnumerable] -and $Value -isnot [string]) { return $null }
    try {
        $number = 0.0
        if ($Value -is [string]) {
            $number = [double]::Parse($Value, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture)
        } else {
            $number = [double]$Value
        }
        if ([double]::IsNaN($number) -or [double]::IsInfinity($number)) { return $null }
        if ($number -eq 0) { $number = 0.0 }
        return $number.ToString('R', [System.Globalization.CultureInfo]::InvariantCulture)
    } catch { return $null }
}

function ConvertTo-ReconMoneyKey($Value) {
    return ConvertTo-ReconNumberKey $Value
}

function ConvertTo-ReconIntegerKey($Value) {
    if ($null -eq $Value) { return $null }
    if ($Value -is [bool] -or $Value -is [DateTime] -or $Value -is [DateTimeOffset]) { return $null }
    if ($Value -is [System.Collections.IEnumerable] -and $Value -isnot [string]) { return $null }
    try {
        $number = 0.0
        if ($Value -is [string]) {
            $number = [decimal]::Parse($Value, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture)
        } else {
            $number = [decimal]$Value
        }
        if ($number -ne [Math]::Truncate($number)) { return $null }
        if ($number -lt [int64]::MinValue -or $number -gt [int64]::MaxValue) { return $null }
        return ([int64]$number).ToString([System.Globalization.CultureInfo]::InvariantCulture)
    } catch { return $null }
}

function ConvertTo-ReconTimeKey($Value) {
    if ($null -eq $Value) { return $null }
    try {
        if ($Value -is [DateTimeOffset]) {
            return $Value.UtcDateTime.Ticks.ToString([System.Globalization.CultureInfo]::InvariantCulture)
        }
        if ($Value -is [DateTime]) {
            $dt = $Value
            if ($dt.Kind -eq [DateTimeKind]::Unspecified) {
                $dt = [DateTime]::SpecifyKind($dt, [DateTimeKind]::Utc)
            }
            return $dt.ToUniversalTime().Ticks.ToString([System.Globalization.CultureInfo]::InvariantCulture)
        }
        $text = [string]$Value
        if ([string]::IsNullOrWhiteSpace($text)) { return $null }
        $styles = [System.Globalization.DateTimeStyles]::AllowWhiteSpaces -bor [System.Globalization.DateTimeStyles]::AssumeUniversal
        $dto = [DateTimeOffset]::Parse($text, [System.Globalization.CultureInfo]::InvariantCulture, $styles)
        return $dto.UtcDateTime.Ticks.ToString([System.Globalization.CultureInfo]::InvariantCulture)
    } catch { return $null }
}

function ConvertTo-ReconKeyPart($Value) {
    $text = [string]$Value
    return $text.Length.ToString([System.Globalization.CultureInfo]::InvariantCulture) + ':' + $text
}

function ConvertTo-ReconKeyHash([string]$Key) {
    if ($null -eq $Key) { $Key = '' }
    $bytes = (New-Object System.Text.UTF8Encoding($false)).GetBytes($Key)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $hash = $sha.ComputeHash($bytes)
    } finally {
        $sha.Dispose()
    }
    return ([BitConverter]::ToString($hash)).Replace('-', '').ToLowerInvariant()
}

function ConvertTo-ReconTradeKey($Item, [string]$Mode) {
    $validModes = @('Exact', 'NoTime', 'NoSec', 'BusinessOnly')
    if ($validModes -notcontains $Mode) { throw ("Mode trade tidak dikenal: $Mode") }
    $ticker = Get-ReconField $Item 'Ticker'
    $side = Get-ReconField $Item 'Side'
    $qty = Get-ReconField $Item 'Qty'
    $price = Get-ReconField $Item 'Price'
    $trader = Get-ReconField $Item 'Trader'
    if ($null -eq $ticker -or $null -eq $side -or $null -eq $qty -or $null -eq $price) { return $null }
    $tickerText = [string]$ticker
    $sideText = [string]$side
    if ($tickerText.Length -eq 0 -or $sideText.Length -eq 0) { return $null }
    $qtyKey = ConvertTo-ReconNumberKey $qty
    $priceKey = ConvertTo-ReconNumberKey $price
    if ($null -eq $qtyKey -or $null -eq $priceKey) { return $null }
    $traderText = ''
    if ($null -ne $trader) { $traderText = [string]$trader }
    $parts = @(
        't=' + (ConvertTo-ReconKeyPart ($tickerText.ToUpperInvariant())),
        's=' + (ConvertTo-ReconKeyPart ($sideText.ToUpperInvariant())),
        'q=' + (ConvertTo-ReconKeyPart $qtyKey),
        'p=' + (ConvertTo-ReconKeyPart $priceKey),
        'r=' + (ConvertTo-ReconKeyPart ($traderText.ToUpperInvariant()))
    )
    if ($Mode -eq 'Exact' -or $Mode -eq 'NoTime') {
        $sec = Get-ReconField $Item 'Sec'
        $secKey = ConvertTo-ReconIntegerKey $sec
        if ($null -eq $secKey) { return $null }
        $parts += 'c=' + (ConvertTo-ReconKeyPart $secKey)
    }
    if ($Mode -eq 'Exact' -or $Mode -eq 'NoSec') {
        $time = Get-ReconField $Item 'Time'
        $timeKey = ConvertTo-ReconTimeKey $time
        if ($null -eq $timeKey) { return $null }
        $parts += 'm=' + (ConvertTo-ReconKeyPart $timeKey)
    }
    return ($parts -join '|')
}

function ConvertTo-ReconAnnouncementKey($Item, [string]$Mode) {
    $validModes = @('Exact', 'MessageOnly', 'TimeOnly')
    if ($validModes -notcontains $Mode) { throw ("Mode announcement tidak dikenal: $Mode") }
    $message = Get-ReconField $Item 'Message'
    $messageText = ''
    if ($null -ne $message) { $messageText = [string]$message }
    if ($messageText.Length -eq 0) { return $null }
    $timeKey = $null
    if ($Mode -eq 'Exact' -or $Mode -eq 'TimeOnly') {
        $timeKey = ConvertTo-ReconTimeKey (Get-ReconField $Item 'Time')
        if ($null -eq $timeKey) { return $null }
    }
    if ($Mode -eq 'Exact') {
        return 'm=' + (ConvertTo-ReconKeyPart $timeKey) + '|t=' + (ConvertTo-ReconKeyPart $messageText)
    }
    if ($Mode -eq 'MessageOnly') { return 'm=' + (ConvertTo-ReconKeyPart $messageText) }
    return 't=' + (ConvertTo-ReconKeyPart $timeKey)
}

function New-ReconRecord($Key, $ValueKey, [string]$Locator, [string]$LocatorType, [string]$Status, [string]$TimeKey, [bool]$HasError = $false) {
    return [PSCustomObject]@{
        Key = [string]$Key
        ValueKey = [string]$ValueKey
        Locator = $Locator
        LocatorType = $LocatorType
        Status = $Status
        TimeKey = $TimeKey
        Error = $HasError
    }
}

function ConvertTo-ReconSafeRecord($Record, [string]$Key, [string]$ValueKey) {
    return [PSCustomObject]@{
        Locator = [string]$Record.Locator
        LocatorType = [string]$Record.LocatorType
        KeyHash = ConvertTo-ReconKeyHash $Key
        ValueHash = ConvertTo-ReconKeyHash $ValueKey
        Status = [string]$Record.Status
    }
}

function Get-ReconOldestTimeKey($Records) {
    $oldest = $null
    foreach ($record in $Records) {
        if ($record.Error -or [string]::IsNullOrWhiteSpace([string]$record.TimeKey)) { continue }
        if ($null -eq $oldest -or [long]$record.TimeKey -lt [long]$oldest) { $oldest = [string]$record.TimeKey }
    }
    return $oldest
}

function Get-ReconCapAssessment($Item, [int]$JsonCount, [int]$Cap, [string]$OldestJsonTimeKey) {
    if ($null -eq $Item) { return 'REVIEW' }
    if ($JsonCount -lt $Cap) { return 'REVIEW' }
    if ([string]::IsNullOrWhiteSpace([string]$Item.TimeKey) -or [string]::IsNullOrWhiteSpace([string]$OldestJsonTimeKey)) { return 'REVIEW' }
    if ([long]$Item.TimeKey -lt [long]$OldestJsonTimeKey) { return 'RETENTION_CANDIDATE_CAP' }
    return 'REVIEW'
}

function Get-ReconRetentionStatus($BaseStatus, [int]$DbOnlyCount, [int]$RetentionCandidateCount, [bool]$Fatal) {
    if ($Fatal) { return 'FATAL' }
    if ($BaseStatus -eq 'REVIEW') { return 'REVIEW' }
    if ($DbOnlyCount -gt 0 -and $RetentionCandidateCount -lt $DbOnlyCount) { return 'REVIEW' }
    if ($DbOnlyCount -gt 0) { return 'RETENTION_CANDIDATE' }
    return $BaseStatus
}

function Compare-ReconMultiset($JsonRecords, $DbRecords) {
    $jsonList = New-Object System.Collections.Generic.List[object]
    $dbList = New-Object System.Collections.Generic.List[object]
    if ($null -ne $JsonRecords) { foreach ($record in $JsonRecords) { $jsonList.Add($record) } }
    if ($null -ne $DbRecords) { foreach ($record in $DbRecords) { $dbList.Add($record) } }
    $jsonGroups = New-Object 'System.Collections.Generic.Dictionary[string,object]' -ArgumentList ([System.StringComparer]::Ordinal)
    $dbGroups = New-Object 'System.Collections.Generic.Dictionary[string,object]' -ArgumentList ([System.StringComparer]::Ordinal)
    $allKeys = New-Object 'System.Collections.Generic.Dictionary[string,object]' -ArgumentList ([System.StringComparer]::Ordinal)
    for ($i = 0; $i -lt $jsonList.Count; $i++) {
        $record = $jsonList[$i]
        $key = [string]$record.Key
        if ($record.Error -or $key.Length -eq 0) { $key = "!INVALID!Json:$i" }
        if (-not $jsonGroups.ContainsKey($key)) { $jsonGroups[$key] = New-Object System.Collections.Generic.List[object] }
        $jsonGroups[$key].Add($record)
        $allKeys[$key] = $null
    }
    for ($i = 0; $i -lt $dbList.Count; $i++) {
        $record = $dbList[$i]
        $key = [string]$record.Key
        if ($record.Error -or $key.Length -eq 0) { $key = "!INVALID!Db:$i" }
        if (-not $dbGroups.ContainsKey($key)) { $dbGroups[$key] = New-Object System.Collections.Generic.List[object] }
        $dbGroups[$key].Add($record)
        $allKeys[$key] = $null
    }
    $matched = 0
    $jsonOnly = New-Object System.Collections.Generic.List[object]
    $dbOnly = New-Object System.Collections.Generic.List[object]
    foreach ($key in $allKeys.Keys) {
        $jsonGroup = $null
        $dbGroup = $null
        if ($jsonGroups.ContainsKey($key)) { $jsonGroup = $jsonGroups[$key] }
        if ($dbGroups.ContainsKey($key)) { $dbGroup = $dbGroups[$key] }
        $jsonCount = 0
        $dbCount = 0
        if ($null -ne $jsonGroup) { $jsonCount = $jsonGroup.Count }
        if ($null -ne $dbGroup) { $dbCount = $dbGroup.Count }
        $common = [Math]::Min($jsonCount, $dbCount)
        $matched += $common
        for ($i = $common; $i -lt $jsonCount; $i++) {
            $jsonOnly.Add((ConvertTo-ReconSafeRecord $jsonGroup[$i] $key ''))
        }
        for ($i = $common; $i -lt $dbCount; $i++) {
            $dbOnly.Add((ConvertTo-ReconSafeRecord $dbGroup[$i] $key ''))
        }
    }
    $readErrors = 0
    foreach ($record in $jsonList) { if ($record.Error -or [string]::IsNullOrEmpty([string]$record.Key)) { $readErrors++ } }
    foreach ($record in $dbList) { if ($record.Error -or [string]::IsNullOrEmpty([string]$record.Key)) { $readErrors++ } }
    return [PSCustomObject]@{
        JsonCount = $jsonList.Count
        DbCount = $dbList.Count
        Matched = $matched
        JsonNotInDb = $jsonOnly.Count
        DbNotInJson = $dbOnly.Count
        ReadErrors = $readErrors
        JsonOnlyItems = $jsonOnly.ToArray()
        DbOnlyItems = $dbOnly.ToArray()
    }
}

function Compare-ReconKeyed($JsonRecords, $DbRecords) {
    $jsonList = New-Object System.Collections.Generic.List[object]
    $dbList = New-Object System.Collections.Generic.List[object]
    if ($null -ne $JsonRecords) { foreach ($record in $JsonRecords) { $jsonList.Add($record) } }
    if ($null -ne $DbRecords) { foreach ($record in $DbRecords) { $dbList.Add($record) } }
    $jsonGroups = New-Object 'System.Collections.Generic.Dictionary[string,object]' -ArgumentList ([System.StringComparer]::Ordinal)
    $dbGroups = New-Object 'System.Collections.Generic.Dictionary[string,object]' -ArgumentList ([System.StringComparer]::Ordinal)
    $allKeys = New-Object 'System.Collections.Generic.Dictionary[string,object]' -ArgumentList ([System.StringComparer]::Ordinal)
    for ($i = 0; $i -lt $jsonList.Count; $i++) {
        $record = $jsonList[$i]
        $key = [string]$record.Key
        if ($record.Error -or $key.Length -eq 0) { $key = "!INVALID!Json:$i" }
        if (-not $jsonGroups.ContainsKey($key)) { $jsonGroups[$key] = New-Object System.Collections.Generic.List[object] }
        $jsonGroups[$key].Add($record)
        $allKeys[$key] = $null
    }
    for ($i = 0; $i -lt $dbList.Count; $i++) {
        $record = $dbList[$i]
        $key = [string]$record.Key
        if ($record.Error -or $key.Length -eq 0) { $key = "!INVALID!Db:$i" }
        if (-not $dbGroups.ContainsKey($key)) { $dbGroups[$key] = New-Object System.Collections.Generic.List[object] }
        $dbGroups[$key].Add($record)
        $allKeys[$key] = $null
    }
    $matched = 0
    $valueDiffCount = 0
    $jsonOnly = New-Object System.Collections.Generic.List[object]
    $dbOnly = New-Object System.Collections.Generic.List[object]
    $valueDiff = New-Object System.Collections.Generic.List[object]
    foreach ($key in $allKeys.Keys) {
        $jsonGroup = $null
        $dbGroup = $null
        if ($jsonGroups.ContainsKey($key)) { $jsonGroup = $jsonGroups[$key] }
        if ($dbGroups.ContainsKey($key)) { $dbGroup = $dbGroups[$key] }
        if ($null -eq $jsonGroup -or $null -eq $dbGroup) {
            if ($null -ne $jsonGroup) {
                foreach ($record in $jsonGroup) { $jsonOnly.Add((ConvertTo-ReconSafeRecord $record $key $record.ValueKey)) }
            }
            if ($null -ne $dbGroup) {
                foreach ($record in $dbGroup) { $dbOnly.Add((ConvertTo-ReconSafeRecord $record $key $record.ValueKey)) }
            }
            continue
        }
        $jsonValues = New-Object 'System.Collections.Generic.Dictionary[string,object]' -ArgumentList ([System.StringComparer]::Ordinal)
        $dbValues = New-Object 'System.Collections.Generic.Dictionary[string,object]' -ArgumentList ([System.StringComparer]::Ordinal)
        $allValues = New-Object 'System.Collections.Generic.Dictionary[string,object]' -ArgumentList ([System.StringComparer]::Ordinal)
        foreach ($record in $jsonGroup) {
            $valueKey = [string]$record.ValueKey
            if (-not $jsonValues.ContainsKey($valueKey)) { $jsonValues[$valueKey] = New-Object System.Collections.Generic.List[object] }
            $jsonValues[$valueKey].Add($record)
            $allValues[$valueKey] = $null
        }
        foreach ($record in $dbGroup) {
            $valueKey = [string]$record.ValueKey
            if (-not $dbValues.ContainsKey($valueKey)) { $dbValues[$valueKey] = New-Object System.Collections.Generic.List[object] }
            $dbValues[$valueKey].Add($record)
            $allValues[$valueKey] = $null
        }
        $jsonUnmatched = New-Object System.Collections.Generic.List[object]
        $dbUnmatched = New-Object System.Collections.Generic.List[object]
        foreach ($valueKey in $allValues.Keys) {
            $jsonValueGroup = $null
            $dbValueGroup = $null
            if ($jsonValues.ContainsKey($valueKey)) { $jsonValueGroup = $jsonValues[$valueKey] }
            if ($dbValues.ContainsKey($valueKey)) { $dbValueGroup = $dbValues[$valueKey] }
            $jsonValueCount = 0
            $dbValueCount = 0
            if ($null -ne $jsonValueGroup) { $jsonValueCount = $jsonValueGroup.Count }
            if ($null -ne $dbValueGroup) { $dbValueCount = $dbValueGroup.Count }
            $common = [Math]::Min($jsonValueCount, $dbValueCount)
            $matched += $common
            for ($i = $common; $i -lt $jsonValueCount; $i++) { $jsonUnmatched.Add($jsonValueGroup[$i]) }
            for ($i = $common; $i -lt $dbValueCount; $i++) { $dbUnmatched.Add($dbValueGroup[$i]) }
        }
        $diffCount = [Math]::Max($jsonUnmatched.Count, $dbUnmatched.Count)
        $valueDiffCount += $diffCount
        for ($i = 0; $i -lt $diffCount; $i++) {
            $jsonRecord = $null
            $dbRecord = $null
            if ($i -lt $jsonUnmatched.Count) { $jsonRecord = $jsonUnmatched[$i] }
            if ($i -lt $dbUnmatched.Count) { $dbRecord = $dbUnmatched[$i] }
            $valueDiff.Add([PSCustomObject]@{
                JsonLocator = $(if ($null -eq $jsonRecord) { $null } else { [string]$jsonRecord.Locator })
                JsonLocatorType = $(if ($null -eq $jsonRecord) { $null } else { [string]$jsonRecord.LocatorType })
                DbLocator = $(if ($null -eq $dbRecord) { $null } else { [string]$dbRecord.Locator })
                DbLocatorType = $(if ($null -eq $dbRecord) { $null } else { [string]$dbRecord.LocatorType })
                KeyHash = ConvertTo-ReconKeyHash $key
                JsonValueHash = $(if ($null -eq $jsonRecord) { $null } else { ConvertTo-ReconKeyHash $jsonRecord.ValueKey })
                DbValueHash = $(if ($null -eq $dbRecord) { $null } else { ConvertTo-ReconKeyHash $dbRecord.ValueKey })
                JsonStatus = $(if ($null -eq $jsonRecord) { $null } else { [string]$jsonRecord.Status })
                DbStatus = $(if ($null -eq $dbRecord) { $null } else { [string]$dbRecord.Status })
            })
        }
    }
    $readErrors = 0
    foreach ($record in $jsonList) { if ($record.Error -or [string]::IsNullOrEmpty([string]$record.Key)) { $readErrors++ } }
    foreach ($record in $dbList) { if ($record.Error -or [string]::IsNullOrEmpty([string]$record.Key)) { $readErrors++ } }
    return [PSCustomObject]@{
        JsonCount = $jsonList.Count
        DbCount = $dbList.Count
        Matched = $matched
        JsonOnly = $jsonOnly.Count
        DbOnly = $dbOnly.Count
        ValueDiff = $valueDiffCount
        ReadErrors = $readErrors
        JsonOnlyItems = $jsonOnly.ToArray()
        DbOnlyItems = $dbOnly.ToArray()
        ValueDiffItems = $valueDiff.ToArray()
    }
}
