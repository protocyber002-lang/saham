function Resolve-ClickerUpgradeMultiplier {
    param([double]$Multiplier)

    if ([double]::IsNaN($Multiplier) -or [double]::IsInfinity($Multiplier) -or $Multiplier -le 0 -or $Multiplier -gt 1.15) {
        return 1.15
    }
    return $Multiplier
}

function Get-ClickerUpgradeCost {
    param([int]$Level, [double]$Base, [double]$Multiplier)

    if ($Level -lt 1) { $Level = 1 }
    if ([double]::IsNaN($Base) -or [double]::IsInfinity($Base) -or $Base -le 0) { $Base = 10.0 }
    $Multiplier = Resolve-ClickerUpgradeMultiplier $Multiplier
    return $Base * [Math]::Pow($Multiplier, [Math]::Max(0, $Level - 1))
}

function Get-ClickerAutoRate {
    param([int]$Level, [double]$PerLevel)

    if ($Level -lt 0) { $Level = 0 }
    return [double]$Level * $PerLevel
}

function Get-ClickerBatchGain {
    param([double]$AutoRate, [double]$Seconds, [double]$Multiplier = 1.0)

    if ($AutoRate -le 0 -or $Seconds -le 0) { return 0.0 }
    return $AutoRate * $Seconds * $Multiplier
}

function Get-ClickerStockBuffSnapshot {
    param($Flags, [DateTime]$NowUtc = [DateTime]::UtcNow)

    $untilUtc = [DateTime]::MinValue
    $multiplier = 1.0
    if ($null -ne $Flags) {
        $untilValue = $null
        $multiplierValue = $null
        if ($Flags -is [System.Collections.IDictionary]) {
            $untilValue = $Flags['StockBuffUntil']
            $multiplierValue = $Flags['StockBuffMult']
        } else {
            $untilProperty = $Flags.PSObject.Properties['StockBuffUntil']
            $multiplierProperty = $Flags.PSObject.Properties['StockBuffMult']
            if ($null -ne $untilProperty) { $untilValue = $untilProperty.Value }
            if ($null -ne $multiplierProperty) { $multiplierValue = $multiplierProperty.Value }
        }
        if ($null -ne $untilValue) {
            try {
                $until = [DateTime]::Parse([string]$untilValue, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
                if ($NowUtc -lt $until) {
                    $untilUtc = $until
                    if ($null -ne $multiplierValue) { $multiplier = [double]$multiplierValue }
                }
            } catch { }
        }
    }
    return [PSCustomObject]@{ BuffUntilUtc = $untilUtc; BuffMultiplier = $multiplier }
}

function Get-ClickerIntervalGain {
    param(
        [double]$AutoRate,
        [DateTime]$StartUtc,
        [DateTime]$EndUtc,
        [DateTime]$BuffUntilUtc = [DateTime]::MinValue,
        [double]$BuffMultiplier = 1.0
    )

    $seconds = ($EndUtc - $StartUtc).TotalSeconds
    if ($AutoRate -le 0 -or $seconds -le 0) { return 0.0 }
    $buffSeconds = 0.0
    if ($BuffUntilUtc -gt $StartUtc) {
        $buffEnd = $EndUtc
        if ($BuffUntilUtc -lt $buffEnd) { $buffEnd = $BuffUntilUtc }
        if ($buffEnd -gt $StartUtc) { $buffSeconds = ($buffEnd - $StartUtc).TotalSeconds }
    }
    $normalSeconds = $seconds - $buffSeconds
    return $AutoRate * ($normalSeconds + ($buffSeconds * $BuffMultiplier))
}

function Get-ClickerIncomeSnapshot {
    param($GameState, [DateTime]$NowUtc = [DateTime]::UtcNow)

    $rate = 0.0
    $flags = $null
    if ($null -ne $GameState) {
        try { $rate = [double]$GameState.Sectors.Clicker.AutoRate } catch { }
        try { $flags = $GameState.Flags } catch { }
    }
    $buff = Get-ClickerStockBuffSnapshot -Flags $flags -NowUtc $NowUtc
    return [PSCustomObject]@{
        AutoRate = $rate
        BuffUntilUtc = $buff.BuffUntilUtc
        BuffMultiplier = $buff.BuffMultiplier
        TimestampUtc = $NowUtc
    }
}

function Get-ClickerConfigDiagnostic {
    param([double]$Base = 10.0, [double]$Multiplier = 1.15, [double]$PerLevel = 0.2)

    $effectiveMultiplier = Resolve-ClickerUpgradeMultiplier $Multiplier
    $wasClamped = ($Multiplier -ne $effectiveMultiplier)
    $isOverride = $wasClamped -or ([Math]::Abs($Base - 10.0) -gt 0.000001) -or `
        ([Math]::Abs($Multiplier - 1.15) -gt 0.000001) -or `
        ([Math]::Abs($PerLevel - 0.2) -gt 0.000001)
    $text = ("efektif: base={0} | mul={1} | auto/level={2}" -f $Base, $effectiveMultiplier, $PerLevel)
    if ($wasClamped) { $text = "OVERRIDE work_config.json (mul dibatasi ke 1.15)`n" + $text }
    elseif ($isOverride) { $text = "OVERRIDE work_config.json`n" + $text }
    return [PSCustomObject]@{ Text = $text; IsOverride = $isOverride; WasClamped = $wasClamped }
}
