$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$dashboardPath = Join-Path $repoRoot 'Core/DashboardGUI.ps1'
$tokens = $null
$errors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($dashboardPath, [ref]$tokens, [ref]$errors)
if ($errors.Count -gt 0) { throw $errors[0].Message }
$dashboardText = Get-Content -LiteralPath $dashboardPath -Raw
$pass = 0
$fail = 0

function Check-BuildDialog($Name, $Condition) {
    if ($Condition) {
        $script:pass++
        Write-Host "PASS: $Name"
    } else {
        $script:fail++
        Write-Host "FAIL: $Name"
    }
}

foreach ($name in @('New-BuildContentDialog', 'Show-BuildDialog', 'Show-MaterialDialog')) {
    Check-BuildDialog ("Fungsi dialog ${name} tersedia") ($dashboardText.Contains("function ${name}"))
}

$constructionControls = @('btnBuildT21', 'btnBuildT45', 'btnBuildT90', 'btnBuildT120', 'lblBuildStatus', 'lblWorkersInfo', 'btnBuildHire', 'btnBuildAddWorker')
$constructionSeparated = $true
foreach ($name in $constructionControls) {
    $needle = '$panelBuildControls.Controls.Add($' + $name + ')'
    if (-not $dashboardText.Contains($needle)) { $constructionSeparated = $false }
}
Check-BuildDialog 'Kontrol membangun dipindah ke panel dialog' $constructionSeparated

$materialControls = @('lblMatTitle', 'rbQty100', 'rbQty500', 'rbQty1000', 'lblMatHebel', 'btnBuyHebel', 'lblMatSemen', 'btnBuySemen', 'lblMatPasir', 'btnBuyPasir')
$materialSeparated = $true
foreach ($name in $materialControls) {
    $needle = '$panelMaterialControls.Controls.Add($' + $name + ')'
    if (-not $dashboardText.Contains($needle)) { $materialSeparated = $false }
}
Check-BuildDialog 'Kontrol bahan dipindah ke panel dialog terpisah' $materialSeparated

$mainPanelLeak = $false
foreach ($name in @($constructionControls + $materialControls)) {
    $needle = '$panelBuild.Controls.Add($' + $name + ')'
    if ($dashboardText.Contains($needle)) { $mainPanelLeak = $true }
}
Check-BuildDialog 'Kontrol dialog tidak lagi langsung berada di panel utama' (-not $mainPanelLeak)

Check-BuildDialog 'Tombol pembuka dialog membangun terpasang' ($dashboardText.Contains('$btnOpenBuildDialog.Add_Click({ Show-BuildDialog })'))
Check-BuildDialog 'Tombol pembuka dialog bahan terpasang' ($dashboardText.Contains('$btnOpenMaterialDialog.Add_Click({ Show-MaterialDialog })'))
Check-BuildDialog 'Tabel proses naik ke posisi baru' ($dashboardText.Contains('$lvBuilds.Location = New-Object System.Drawing.Point(20, 187)'))
Check-BuildDialog 'Tabel selesai naik ke posisi baru' ($dashboardText.Contains('$lvBuildsDone.Location = New-Object System.Drawing.Point(20, 349)'))
Check-BuildDialog 'Tombol aksi tabel ikut naik' ($dashboardText.Contains('"Jual Terpilih" 20 495') -and $dashboardText.Contains('"Sewakan" 460 495'))
Check-BuildDialog 'Handler pembangunan lama dipertahankan' ($dashboardText.Contains('$btnBuildT21.Add_Click({ Build-House "Type 21" })') -and $dashboardText.Contains('$btnBuildHire.Add_Click({ Hire-Worker })'))
Check-BuildDialog 'Handler pembelian bahan lama dipertahankan' ($dashboardText.Contains('$btnBuyHebel.Add_Click({') -and $dashboardText.Contains('$btnBuySemen.Add_Click({') -and $dashboardText.Contains('$btnBuyPasir.Add_Click({'))
Check-BuildDialog 'Dialog memakai guard UI modal' ($dashboardText.Contains('$dlg.ShowDialog($form)') -and $dashboardText.Contains('$Global:UIDialogOpen = $true'))
Check-BuildDialog 'Guard modal dipulihkan setelah dialog nested' ($dashboardText.Contains('$previousDialogOpen = [bool]$Global:UIDialogOpen') -and $dashboardText.Contains('$Global:UIDialogOpen = $previousDialogOpen'))

if ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT) {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    $functionAst = $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'New-BuildContentDialog' }, $true) | Select-Object -First 1
    Invoke-Expression $functionAst.Extent.Text
    $ColorPanel = [System.Drawing.Color]::FromArgb(36, 36, 42)
    $ColorText = [System.Drawing.Color]::FromArgb(220, 220, 225)
    $content = New-Object System.Windows.Forms.Panel
    $button = New-Object System.Windows.Forms.Button
    $content.Controls.Add($button)
    $dlg = New-BuildContentDialog 'Test Dialog' 320 120 $content
    Check-BuildDialog 'WinForms memindahkan konten ke form dialog' ($dlg.Controls.Contains($content) -and $button.Parent -eq $content)
    $dlg.Controls.Remove($content)
    $dlg.Dispose()
} else {
    Write-Host 'SKIP: Pemeriksaan WinForms runtime hanya dijalankan di Windows.'
}

Write-Host ("BUILD_DIALOG SMOKE RESULT: {0}/{1} PASS" -f $pass, ($pass + $fail))
if ($fail -gt 0) { exit 1 }
