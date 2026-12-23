function Get-MiningPackages {
    $packages = @()
    $packages += [pscustomobject]@{
        Id = 'PASIR_FILTER'; Name = 'Pasir untuk Pabrik Filter Pasir'; ShortName = 'TAMBANG PASIR FILTER'
        Material = 'Pasir'; Factory = 'Pabrik Filter Pasir'; CostKey = 'Mining_PasirFilterOpenCost'
        UnitPriceKey = 'PasirPrice'; DefaultUnitPrice = 15000.0; Unit = 'Ton'
        StageNames = @('Pengerukan', 'Pencucian', 'Pengayakan'); ActionNames = @('+ PRODUKSI', '+ CUCI', '+ AYAK')
        Chain = 'Tambang Pasir -> Pabrik Filter Pasir -> Toko Bangunan -> Developer Bangunan'
    }
    $packages += [pscustomobject]@{
        Id = 'HEBEL'; Name = 'Paket untuk Pabrik Hebel'; ShortName = 'TAMBANG HEBEL'
        Material = 'Bahan Hebel'; Factory = 'Pabrik Hebel'; CostKey = 'Mining_HebelOpenCost'
        UnitPriceKey = 'HebelPrice'; DefaultUnitPrice = 300.0; Unit = 'Unit'
        StageNames = @('Penambangan', 'Pencampuran', 'Pencetakan'); ActionNames = @('+ PRODUKSI', '+ CAMPUR', '+ CETAK')
        Chain = 'Tambang Bahan Hebel -> Pabrik Hebel -> Toko Bangunan -> Developer Bangunan'
    }
    $packages += [pscustomobject]@{
        Id = 'BAJA_BETON'; Name = 'Paket untuk Pabrik Baja Beton'; ShortName = 'TAMBANG BAJA BETON'
        Material = 'Bijih Baja'; Factory = 'Pabrik Baja Beton'; CostKey = 'Mining_BajaBetonOpenCost'
        UnitPriceKey = 'BajaBetonPrice'; DefaultUnitPrice = 50000.0; Unit = 'Ton'
        StageNames = @('Penambangan', 'Peleburan', 'Pembentukan'); ActionNames = @('+ PRODUKSI', '+ LEBUR', '+ BENTUK')
        Chain = 'Tambang Bijih Baja -> Pabrik Baja Beton -> Toko Bangunan -> Developer Bangunan'
    }
    $packages += [pscustomobject]@{
        Id = 'SEMEN'; Name = 'Paket untuk Pabrik Semen'; ShortName = 'TAMBANG SEMEN'
        Material = 'Bahan Semen'; Factory = 'Pabrik Semen'; CostKey = 'Mining_SemenOpenCost'
        UnitPriceKey = 'SemenPrice'; DefaultUnitPrice = 2000.0; Unit = 'Sak'
        StageNames = @('Penambangan', 'Penggilingan', 'Pengemasan'); ActionNames = @('+ PRODUKSI', '+ GILING', '+ KEMAS')
        Chain = 'Tambang Bahan Semen -> Pabrik Semen -> Toko Bangunan -> Developer Bangunan'
    }
    return $packages
}

function Get-MiningPackageById([string]$id) {
    foreach ($p in @(Get-MiningPackages)) { if ($p.Id -eq $id) { return $p } }
    return $null
}

function Get-MiningPackageByProduct([string]$produk) {
    foreach ($p in @(Get-MiningPackages)) {
        if ($p.Id -eq $produk -or $p.Name -eq $produk -or $p.ShortName -eq $produk -or $p.Material -eq $produk) { return $p }
    }
    return $null
}

function Get-MiningBusinessPackage($entry) {
    $id = [string](Get-EntryField $entry 'Paket')
    if ($id -ne '') {
        $package = Get-MiningPackageById $id
        if ($null -ne $package) { return $package }
    }
    $product = [string](Get-EntryField $entry 'Produk')
    $package = Get-MiningPackageByProduct $product
    if ($null -ne $package) { return $package }
    $packages = @(Get-MiningPackages)
    return $packages[0]
}

function Get-MiningBusinessKey($entry) {
    $code = [string](Get-EntryField $entry 'KodeBadanUsaha')
    if ($code -ne '') { return $code }
    return [string](Get-EntryField $entry 'Nama')
}

function Get-MiningBusinessByKey([string]$key) {
    if ([string]::IsNullOrWhiteSpace($key)) { return $null }
    foreach ($entry in @(Get-GoodsBusinesses)) {
        if ((Get-MiningBusinessKey $entry) -eq $key) { return $entry }
    }
    return $null
}

function Set-MiningEntryField($entry,[string]$name,$value) {
    if ($entry -is [System.Collections.IDictionary]) { $entry[$name] = $value }
    else { $entry | Add-Member -MemberType NoteProperty -Name $name -Value $value -Force }
}

function New-MiningStages($package) {
    $stages = @()
    for ($i = 0; $i -lt 3; $i++) {
        $stages += [pscustomobject]@{ Name = $package.StageNames[$i]; Level = 1 }
    }
    return $stages
}

function Get-MiningUpgradeCost($package,[int]$index,[int]$level) {
    $openCost = [double](Get-Cfg $package.CostKey 1000000.0)
    $pct = [double](Get-Cfg 'Mining_UpgradeCostPct' 5.0)
    $level = [Math]::Max(1, $level)
    $factor = (1.0 + ($index * 0.5)) * $level
    return [Math]::Round($openCost * ($pct / 100.0) * $factor, 0)
}

function Get-MiningStages($entry,$package) {
    $stored = Get-EntryField $entry 'Stages'
    $storedArray = @()
    if ($null -ne $stored) { $storedArray = @($stored) }
    $result = @()
    for ($i = 0; $i -lt 3; $i++) {
        $level = 1
        $name = $package.StageNames[$i]
        if ($i -lt $storedArray.Count) {
            $stage = $storedArray[$i]
            $storedLevel = [int](Get-EntryField $stage 'Level')
            if ($storedLevel -gt 0) { $level = $storedLevel }
            $storedName = [string](Get-EntryField $stage 'Name')
            if ($storedName -ne '') { $name = $storedName }
        }
        $output = [double](Get-Cfg 'Mining_BaseOutput' 10.0) * $level
        $result += [pscustomobject]@{
            Name = $name; Level = $level; Output = $output
            UpgradeCost = (Get-MiningUpgradeCost $package $i $level)
            Action = $package.ActionNames[$i]
        }
    }
    return $result
}

function Get-MiningBusinessState($entry) {
    $package = Get-MiningBusinessPackage $entry
    $warehouse = [double](Get-EntryField $entry 'Warehouse')
    if ($warehouse -lt 0) { $warehouse = 0.0 }
    $capacity = [double](Get-Cfg 'Mining_WarehouseCapacity' 500.0)
    if ($capacity -lt 1) { $capacity = 500.0 }
    $stages = @(Get-MiningStages $entry $package)
    return [pscustomobject]@{
        Entry = $entry; Package = $package; Warehouse = $warehouse; Capacity = $capacity
        Stages = $stages
        AutoEnabled = [bool](Get-EntryField $entry 'AutoEnabled')
    }
}

function Get-MiningUnitPrice($package) {
    return [double](Get-Cfg $package.UnitPriceKey $package.DefaultUnitPrice)
}

function Get-MiningAutoCost($package) {
    $openCost = [double](Get-Cfg $package.CostKey 1000000.0)
    $pct = [double](Get-Cfg 'Mining_AutoCostPct' 10.0)
    return [Math]::Round($openCost * ($pct / 100.0), 0)
}

function Save-MiningBusiness($entry) {
    $package = Get-MiningBusinessPackage $entry
    Set-MiningEntryField $entry 'Paket' $package.Id
    Set-MiningEntryField $entry 'RantaiPasok' $package.Chain
    if ($null -eq (Get-EntryField $entry 'Warehouse')) { Set-MiningEntryField $entry 'Warehouse' 0.0 }
    Set-MiningEntryField $entry 'Capacity' ([double](Get-Cfg 'Mining_WarehouseCapacity' 500.0))
    if ($null -eq (Get-EntryField $entry 'Stages')) {
        $newStages = @(New-MiningStages $package)
        Set-MiningEntryField $entry 'Stages' $newStages
    }
    if ($null -eq (Get-EntryField $entry 'AutoEnabled')) { Set-MiningEntryField $entry 'AutoEnabled' $false }
    $key = Get-MiningBusinessKey $entry
    $list = @(Get-GoodsBusinesses)
    $found = $false
    for ($i = 0; $i -lt $list.Count; $i++) {
        if ((Get-MiningBusinessKey $list[$i]) -eq $key) {
            $list[$i] = $entry
            $found = $true
            break
        }
    }
    if (-not $found) { $list += $entry }
    Set-GoodsBusinesses $list
    Save-GameData
}

function Add-MiningProduction($entry,[int]$stageIndex) {
    $state = Get-MiningBusinessState $entry
    if ($stageIndex -lt 0 -or $stageIndex -ge $state.Stages.Count) { return 0.0 }
    $space = $state.Capacity - $state.Warehouse
    if ($space -le 0) { return 0.0 }
    $amount = [Math]::Min([double]$state.Stages[$stageIndex].Output, $space)
    if ($amount -le 0) { return 0.0 }
    Set-MiningEntryField $entry 'Warehouse' ($state.Warehouse + $amount)
    return $amount
}

function Invoke-MiningProduction([string]$key,[int]$stageIndex) {
    $entry = Get-MiningBusinessByKey $key
    if ($null -eq $entry) { return $false }
    $produced = Add-MiningProduction $entry $stageIndex
    if ($produced -le 0) {
        [System.Windows.Forms.MessageBox]::Show("Gudang penuh atau stage tidak valid.") | Out-Null
        return $false
    }
    Save-MiningBusiness $entry
    Update-MiningUi $entry
    return $true
}

function Invoke-MiningUpgrade([string]$key,[int]$stageIndex) {
    $entry = Get-MiningBusinessByKey $key
    if ($null -eq $entry) { return $false }
    $state = Get-MiningBusinessState $entry
    if ($stageIndex -lt 0 -or $stageIndex -ge $state.Stages.Count) { return $false }
    $stage = $state.Stages[$stageIndex]
    $cost = [double]$stage.UpgradeCost
    $money = [double]$Global:GameState.Player.Money
    if ($money -lt $cost) {
        [System.Windows.Forms.MessageBox]::Show(("Cash kurang untuk upgrade. Butuh Rp {0:N0}." -f $cost)) | Out-Null
        return $false
    }
    Add-PlayerMoney (-$cost) "UpgradeTambang" ("$key $($stage.Name) Lv.$($stage.Level + 1)")
    $storedStages = Get-EntryField $entry 'Stages'
    $stages = @()
    if ($null -ne $storedStages) { $stages = @($storedStages) }
    if ($stages.Count -eq 0) { $stages = @(New-MiningStages $state.Package) }
    while ($stages.Count -lt 3) {
        $stages += [pscustomobject]@{ Name = $state.Package.StageNames[$stages.Count]; Level = 1 }
    }
    $stageObject = $stages[$stageIndex]
    $level = [int](Get-EntryField $stageObject 'Level')
    if ($level -lt 1) { $level = 1 }
    Set-MiningEntryField $stageObject 'Level' ($level + 1)
    Set-MiningEntryField $entry 'Stages' $stages
    Save-MiningBusiness $entry
    Update-MiningUi $entry
    return $true
}

function Invoke-MiningSell([string]$key) {
    $entry = Get-MiningBusinessByKey $key
    if ($null -eq $entry) { return $false }
    $state = Get-MiningBusinessState $entry
    if ($state.Warehouse -le 0) { return $false }
    $unitPrice = Get-MiningUnitPrice $state.Package
    $proceeds = [Math]::Round($state.Warehouse * $unitPrice, 2)
    Add-PlayerMoney $proceeds "JualHasilTambang" ("$key jual $($state.Warehouse) $($state.Package.Unit)")
    Set-MiningEntryField $entry 'Warehouse' 0.0
    Save-MiningBusiness $entry
    Update-MiningUi $entry
    [System.Windows.Forms.MessageBox]::Show(("Hasil tambang terjual. Pemasukan Rp {0:N2}." -f $proceeds)) | Out-Null
    return $true
}

function Invoke-MiningAutomation([string]$key) {
    $entry = Get-MiningBusinessByKey $key
    if ($null -eq $entry) { return $false }
    $state = Get-MiningBusinessState $entry
    if ($state.AutoEnabled) {
        [System.Windows.Forms.MessageBox]::Show("Otomatisasi sudah aktif.") | Out-Null
        return $false
    }
    $required = [int](Get-Cfg 'Mining_AutoRequiredLevel' 5)
    $ready = $true
    foreach ($stage in $state.Stages) { if ($stage.Level -lt $required) { $ready = $false } }
    if (-not $ready) {
        [System.Windows.Forms.MessageBox]::Show(("Semua stage harus minimal Lv.{0} untuk otomatisasi." -f $required)) | Out-Null
        return $false
    }
    $cost = Get-MiningAutoCost $state.Package
    $money = [double]$Global:GameState.Player.Money
    if ($money -lt $cost) {
        [System.Windows.Forms.MessageBox]::Show(("Cash kurang untuk otomatisasi. Butuh Rp {0:N0}." -f $cost)) | Out-Null
        return $false
    }
    Add-PlayerMoney (-$cost) "OtomatisasiTambang" ("$key Mandor/Conveyor")
    $interval = [double](Get-Cfg 'Mining_AutoIntervalSec' 5.0)
    if ($interval -le 0) { $interval = 5.0 }
    Set-MiningEntryField $entry 'AutoEnabled' $true
    Set-MiningEntryField $entry 'AutoNextUtc' ([DateTime]::UtcNow.AddSeconds($interval).ToString('o'))
    Save-MiningBusiness $entry
    Update-MiningUi $entry
    return $true
}

function Invoke-MiningAutomationTick {
    $now = [DateTime]::UtcNow
    $interval = [double](Get-Cfg 'Mining_AutoIntervalSec' 5.0)
    if ($interval -le 0) { $interval = 5.0 }
    foreach ($entry in @(Get-GoodsBusinesses)) {
        if ([string](Get-EntryField $entry 'Jenis') -ne 'TAMBANG') { continue }
        if (-not [bool](Get-EntryField $entry 'AutoEnabled')) { continue }
        $next = [DateTime]::MinValue
        try {
            $next = [DateTime]::Parse([string](Get-EntryField $entry 'AutoNextUtc'), [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
        } catch { }
        if ($next -gt $now) { continue }
        for ($i = 0; $i -lt 3; $i++) { $null = Add-MiningProduction $entry $i }
        Set-MiningEntryField $entry 'AutoNextUtc' $now.AddSeconds($interval).ToString('o')
        Save-MiningBusiness $entry
        if ($Global:MiningCurrentKey -eq (Get-MiningBusinessKey $entry)) { Update-MiningUi $entry }
    }
}

function Update-MiningUi($entry) {
    if ($null -eq $entry -or $null -eq $Global:MiningControls -or $null -eq $Global:MiningStageLabels -or $Global:MiningStageLabels.Count -lt 3) { return }
    $controls = $Global:MiningControls
    $state = Get-MiningBusinessState $entry
    $package = $state.Package
    $key = Get-MiningBusinessKey $entry
    $Global:MiningCurrentKey = $key
    $money = [double]$Global:GameState.Player.Money
    $controls.Title.Text = $package.ShortName + ' (AKTIF)'
    $controls.Status.Text = ("Saldo: Rp {0:N0} | Gudang: {1:N0} / {2:N0} {3}" -f $money, $state.Warehouse, $state.Capacity, $package.Unit)
    $code = [string](Get-EntryField $entry 'KodeBadanUsaha')
    if ($code -eq '') { $code = '-' }
    $controls.Meta.Text = ("Kode: {0} | Buka: {1}" -f $code, (Get-GoodsBusinessDateText $entry))
    $controls.Chain.Text = $package.Chain
    for ($i = 0; $i -lt 3; $i++) {
        $stage = $state.Stages[$i]
        $Global:MiningStageLabels[$i].Text = ("{0}. {1} (Lv.{2}) : {3:N0} {4}/klik" -f ($i + 1), $stage.Name, $stage.Level, $stage.Output, $package.Unit)
        $Global:MiningProduceButtons[$i].Text = $stage.Action
        $Global:MiningProduceButtons[$i].Enabled = ($state.Warehouse -lt $state.Capacity)
        $Global:MiningUpgradeButtons[$i].Text = ("UPGRADE: Rp {0:N0}" -f $stage.UpgradeCost)
        $Global:MiningUpgradeButtons[$i].Enabled = ($money -ge $stage.UpgradeCost)
        Set-MenuButtonFont $Global:MiningProduceButtons[$i]
        Set-MenuButtonFont $Global:MiningUpgradeButtons[$i]
    }
    $required = [int](Get-Cfg 'Mining_AutoRequiredLevel' 5)
    $ready = $true
    foreach ($stage in $state.Stages) { if ($stage.Level -lt $required) { $ready = $false } }
    $autoCost = Get-MiningAutoCost $package
    if ($state.AutoEnabled) {
        $controls.AutomationButton.Text = 'OTOMATISASI AKTIF (Mandor/Conveyor)'
        $controls.AutomationButton.Enabled = $false
        $controls.AutomationLabel.Text = 'Mandor/Conveyor berjalan otomatis.'
    } else {
        $controls.AutomationButton.Text = ("BUKA OTOMATISASI: Rp {0:N0}" -f $autoCost)
        $controls.AutomationButton.Enabled = ($ready -and $money -ge $autoCost)
        $controls.AutomationLabel.Text = ("Butuh semua stage Lv.{0} | biaya Rp {1:N0}" -f $required, $autoCost)
    }
    $saleValue = [Math]::Round($state.Warehouse * (Get-MiningUnitPrice $package), 2)
    $controls.SellButton.Text = ("JUAL HASIL: Rp {0:N0}" -f $saleValue)
    $controls.SellButton.Enabled = ($state.Warehouse -gt 0)
    Set-MenuButtonFont $controls.AutomationButton
    Set-MenuButtonFont $controls.SellButton
}
