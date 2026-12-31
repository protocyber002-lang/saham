function Get-ClickerUpgradeCost {
    param([int]$Level, [double]$Base, [double]$Multiplier)

    if ($Level -lt 1) { $Level = 1 }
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
