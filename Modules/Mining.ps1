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

function Get-HebelFactoryPackage($entry) {
    if ([string](Get-EntryField $entry 'Jenis') -ne 'PABRIK') { return $null }
    $product = [string](Get-EntryField $entry 'Produk')
    if ($product -eq 'Hebel' -or $product -eq 'Pabrik Hebel' -or $product -eq 'Paket untuk Pabrik Hebel') { return Get-MiningPackageById 'HEBEL' }
    return $null
}

function Get-MiningBusinessPackage($entry) {
    $factoryPackage = Get-HebelFactoryPackage $entry
    if ($null -ne $factoryPackage) { return $factoryPackage }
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

function Get-MiningBusinessByPackageId([string]$packageId) {
    foreach ($entry in @(Get-GoodsBusinesses)) {
        if ([string](Get-EntryField $entry 'Jenis') -ne 'TAMBANG') { continue }
        $package = Get-MiningBusinessPackage $entry
        if ($null -ne $package -and $package.Id -eq $packageId) { return $entry }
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

function Get-MiningStageIndices($entry) {
    $package = Get-MiningBusinessPackage $entry
    $jenis = [string](Get-EntryField $entry 'Jenis')
    if ($null -ne $package -and $package.Id -eq 'HEBEL') {
        if ($jenis -eq 'TAMBANG') { return @(0) }
        if ($jenis -eq 'PABRIK') { return @(1, 2) }
    }
    return @(0, 1, 2)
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

function Initialize-HebelFactoryBusiness($entry) {
    $package = Get-HebelFactoryPackage $entry
    if ($null -eq $package) { return $false }
    $changed = $false
    if ([string](Get-EntryField $entry 'Paket') -ne $package.Id) {
        Set-MiningEntryField $entry 'Paket' $package.Id
        $changed = $true
    }
    if ([string]::IsNullOrWhiteSpace([string](Get-EntryField $entry 'RantaiPasok'))) {
        Set-MiningEntryField $entry 'RantaiPasok' $package.Chain
        $changed = $true
    }
    if ($null -eq (Get-EntryField $entry 'Warehouse')) {
        Set-MiningEntryField $entry 'Warehouse' 0.0
        $changed = $true
    }
    $capacity = [double](Get-Cfg 'Mining_WarehouseCapacity' 500.0)
    if ([double](Get-EntryField $entry 'Capacity') -ne $capacity) {
        Set-MiningEntryField $entry 'Capacity' $capacity
        $changed = $true
    }
    $storedStages = Get-EntryField $entry 'Stages'
    $stages = @()
    if ($null -ne $storedStages) { $stages = @($storedStages) }
    $isNew = ($stages.Count -eq 0)
    if ($isNew) { $stages = @(New-MiningStages $package) }
    while ($stages.Count -lt 3) {
        $stages += [pscustomobject]@{ Name = $package.StageNames[$stages.Count]; Level = 1 }
        $changed = $true
    }
    if ($isNew) {
        $miningEntry = Get-MiningBusinessByPackageId $package.Id
        if ($null -ne $miningEntry) {
            $sourceStages = @(Get-EntryField $miningEntry 'Stages')
            for ($i = 1; $i -lt 3; $i++) {
                if ($i -lt $sourceStages.Count) {
                    $level = [int](Get-EntryField $sourceStages[$i] 'Level')
                    if ($level -lt 1) { $level = 1 }
                    $stages[$i] = [pscustomobject]@{
                        Name = [string](Get-EntryField $sourceStages[$i] 'Name')
                        Level = $level
                    }
                }
            }
        }
        $changed = $true
    }
    Set-MiningEntryField $entry 'Stages' $stages
    if ($null -eq (Get-EntryField $entry 'AutoEnabled')) {
        Set-MiningEntryField $entry 'AutoEnabled' $false
        $changed = $true
    }
    return $changed
}

function Add-MiningProduction($entry,[int]$stageIndex) {
    $state = Get-MiningBusinessState $entry
    $stageIndices = @(Get-MiningStageIndices $entry)
    if (-not ($stageIndices -contains $stageIndex)) { return 0.0 }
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
    if ($null -ne (Get-HebelFactoryPackage $entry)) { $null = Initialize-HebelFactoryBusiness $entry }
    $produced = Add-MiningProduction $entry $stageIndex
    if ($produced -le 0) {
        [System.Windows.Forms.MessageBox]::Show("Gudang penuh atau stage tidak valid.") | Out-Null
        return $false
    }
    Save-MiningBusiness $entry
    if ($null -ne (Get-HebelFactoryPackage $entry)) { Update-HebelFactoryUi $entry }
    else { Update-MiningUi $entry }
    return $true
}

function Invoke-MiningUpgrade([string]$key,[int]$stageIndex) {
    $entry = Get-MiningBusinessByKey $key
    if ($null -eq $entry) { return $false }
    if ($null -ne (Get-HebelFactoryPackage $entry)) { $null = Initialize-HebelFactoryBusiness $entry }
    $state = Get-MiningBusinessState $entry
    $stageIndices = @(Get-MiningStageIndices $entry)
    if (-not ($stageIndices -contains $stageIndex)) { return $false }
    if ($stageIndex -lt 0 -or $stageIndex -ge $state.Stages.Count) { return $false }
    $stage = $state.Stages[$stageIndex]
    $cost = [double]$stage.UpgradeCost
    $money = [double]$Global:GameState.Player.Money
    if ($money -lt $cost) {
        [System.Windows.Forms.MessageBox]::Show(("Cash kurang untuk upgrade. Butuh Rp {0:N0}." -f $cost)) | Out-Null
        return $false
    }
    $isFactory = ($null -ne (Get-HebelFactoryPackage $entry))
    $category = 'UpgradeTambang'
    if ($isFactory) { $category = 'UpgradePabrik' }
    Add-PlayerMoney (-$cost) $category ("$key $($stage.Name) Lv.$($stage.Level + 1)")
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
    if ($isFactory) { Update-HebelFactoryUi $entry }
    else { Update-MiningUi $entry }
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
    $stageIndices = @(Get-MiningStageIndices $entry)
    $ready = $true
    foreach ($stageIndex in $stageIndices) { if ($state.Stages[$stageIndex].Level -lt $required) { $ready = $false } }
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
        foreach ($stageIndex in @(Get-MiningStageIndices $entry)) { $null = Add-MiningProduction $entry $stageIndex }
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
    $stageIndices = @(Get-MiningStageIndices $entry)
    for ($i = 0; $i -lt 3; $i++) {
        $stageLabel = $Global:MiningStageLabels[$i]
        $produceButton = $Global:MiningProduceButtons[$i]
        $upgradeButton = $Global:MiningUpgradeButtons[$i]
        if (-not ($stageIndices -contains $i)) {
            $stageLabel.Visible = $false
            $produceButton.Visible = $false
            $upgradeButton.Visible = $false
            $produceButton.Enabled = $false
            $upgradeButton.Enabled = $false
            continue
        }
        $stage = $state.Stages[$i]
        $stageLabel.Visible = $true
        $produceButton.Visible = $true
        $upgradeButton.Visible = $true
        $stageLabel.Text = ("{0}. {1} (Lv.{2}) : {3:N0} {4}/klik" -f ($i + 1), $stage.Name, $stage.Level, $stage.Output, $package.Unit)
        $produceButton.Text = $stage.Action
        $produceButton.Enabled = ($state.Warehouse -lt $state.Capacity)
        $upgradeButton.Text = ("UPGRADE: Rp {0:N0}" -f $stage.UpgradeCost)
        $upgradeButton.Enabled = ($money -ge $stage.UpgradeCost)
        Set-MenuButtonFont $produceButton
        Set-MenuButtonFont $upgradeButton
    }
    $bottomY = 180 + ($stageIndices.Count * 90)
    $labelY = $bottomY + 55
    $controls.AutomationButton.Location = New-Object System.Drawing.Point(20, $bottomY)
    $controls.SellButton.Location = New-Object System.Drawing.Point(360, $bottomY)
    $controls.AutomationLabel.Location = New-Object System.Drawing.Point(20, $labelY)
    $required = [int](Get-Cfg 'Mining_AutoRequiredLevel' 5)
    $ready = $true
    foreach ($stageIndex in $stageIndices) { if ($state.Stages[$stageIndex].Level -lt $required) { $ready = $false } }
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

function Update-HebelFactoryUi($entry) {
    if ($null -eq $entry -or $null -eq $Global:FactoryControls -or $null -eq $Global:FactoryStageLabels -or $Global:FactoryStageLabels.Count -lt 2 -or $Global:FactoryProduceButtons.Count -lt 2 -or $Global:FactoryUpgradeButtons.Count -lt 2) { return }
    $package = Get-HebelFactoryPackage $entry
    if ($null -eq $package) { return }
    $controls = $Global:FactoryControls
    $state = Get-MiningBusinessState $entry
    $key = Get-MiningBusinessKey $entry
    $Global:FactoryCurrentKey = $key
    $money = [double]$Global:GameState.Player.Money
    $controls.Title.Text = $package.Factory.ToUpper() + ' (AKTIF)'
    $controls.Status.Text = ("Saldo: Rp {0:N0} | Gudang pabrik: {1:N0} / {2:N0} {3}" -f $money, $state.Warehouse, $state.Capacity, $package.Unit)
    $code = [string](Get-EntryField $entry 'KodeBadanUsaha')
    if ($code -eq '') { $code = '-' }
    $controls.Meta.Text = ("Kode: {0} | Buka: {1}" -f $code, (Get-GoodsBusinessDateText $entry))
    $controls.Chain.Text = $package.Chain
    $stageIndices = @(Get-MiningStageIndices $entry)
    if ($stageIndices.Count -lt 2) { return }
    for ($row = 0; $row -lt 2; $row++) {
        $stageIndex = $stageIndices[$row]
        $stage = $state.Stages[$stageIndex]
        $stageLabel = $Global:FactoryStageLabels[$row]
        $produceButton = $Global:FactoryProduceButtons[$row]
        $upgradeButton = $Global:FactoryUpgradeButtons[$row]
        $stageLabel.Visible = $true
        $produceButton.Visible = $true
        $upgradeButton.Visible = $true
        $stageLabel.Text = ("{0}. {1} (Lv.{2}) : {3:N0} {4}/klik" -f ($stageIndex + 1), $stage.Name, $stage.Level, $stage.Output, $package.Unit)
        $produceButton.Text = $stage.Action
        $produceButton.Enabled = ($state.Warehouse -lt $state.Capacity)
        $upgradeButton.Text = ("UPGRADE: Rp {0:N0}" -f $stage.UpgradeCost)
        $upgradeButton.Enabled = ($money -ge $stage.UpgradeCost)
        Set-MenuButtonFont $produceButton
        Set-MenuButtonFont $upgradeButton
    }
}
