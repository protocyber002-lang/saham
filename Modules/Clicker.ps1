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

function Get-ClickerConfigDiagnostic {
    param([double]$Base = 10.0, [double]$Multiplier = 1.15, [double]$PerLevel = 0.2)

    $isOverride = ([Math]::Abs($Base - 10.0) -gt 0.000001) -or `
        ([Math]::Abs($Multiplier - 1.15) -gt 0.000001) -or `
        ([Math]::Abs($PerLevel - 0.2) -gt 0.000001)
    $text = ("efektif: base={0} | mul={1} | auto/level={2}" -f $Base, $Multiplier, $PerLevel)
    if ($isOverride) { $text = "OVERRIDE work_config.json`n" + $text }
    return [PSCustomObject]@{ Text = $text; IsOverride = $isOverride }
}
