# Db.ps1 - Fondasi SQLite untuk semua fase migrasi (Fase 0)
# Driver: System.Data.SQLite 1.0.119.0 (mixed-mode bundle, netFx46, SQLite 3.50.2)
#   - Lib\SQLite\x64\System.Data.SQLite.dll  (PowerShell 64-bit)
#   - Lib\SQLite\x86\System.Data.SQLite.dll  (PowerShell 32-bit)
# Aturan desain (berlaku semua fase migrasi):
#   1. SATU koneksi per proses; MarketEngine tetap single-owner tabelnya.
#   2. WAL + busy_timeout -> baca bisa paralel, tulis antre aman.
#   3. Semua query pakai parameter (@nama) - tanpa string concat.
#   4. PS 5.1 aman: tanpa member-enumeration, tanpa operator baru.

$script:DbAssemblyLoaded = $false

# Muat DLL sesuai arsitektur proses. Idempotent - aman dipanggil berulang.
function Import-DbAssembly {
    if ($script:DbAssemblyLoaded) { return $true }
    $archDir = "x86"
    if ([Environment]::Is64BitProcess) { $archDir = "x64" }
    $dllPath = Join-Path $PSScriptRoot ("..\Lib\SQLite\" + $archDir + "\System.Data.SQLite.dll")
    if (-not (Test-Path $dllPath)) {
        throw ("DLL SQLite tidak ditemukan: " + $dllPath)
    }
    try {
        $null = [System.Reflection.Assembly]::LoadFrom($dllPath)
        # Paksa resolve tipe sekarang agar gagal cepat & jelas
        $null = [System.Data.SQLite.SQLiteConnection]
        $script:DbAssemblyLoaded = $true
        return $true
    } catch {
        throw ("Gagal memuat System.Data.SQLite.dll (" + $archDir + "): " + $_.Exception.Message)
    }
}

# Buka koneksi + pragmas aman. Return: SQLiteConnection (simpan di variabel proses).
function Open-Db {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [int]$BusyTimeoutMs = 5000
    )
    Import-DbAssembly | Out-Null
    $dir = Split-Path -Parent $Path
    if ($dir -and -not (Test-Path $dir)) { try { New-Item -ItemType Directory -Path $dir | Out-Null } catch {} }
    $conn = New-Object System.Data.SQLite.SQLiteConnection
    $conn.ConnectionString = "Data Source=$Path;Version=3;Foreign Keys=True;"
    $conn.Open()
    # WAL: pembaca paralel + tulis tidak memblokir pembaca; busy_timeout (PRAGMA) utk antre tulis.
    $null = Invoke-DbExec -Connection $conn -Sql "PRAGMA journal_mode=WAL;"
    $null = Invoke-DbExec -Connection $conn -Sql ("PRAGMA busy_timeout=" + $BusyTimeoutMs + ";")
    return $conn
}

function Close-Db {
    param([Parameter(Mandatory = $true)]$Connection)
    try { if ($Connection -and $Connection.State -ne [System.Data.ConnectionState]::Closed) { $Connection.Close() } } catch {}
    try { if ($Connection) { $Connection.Dispose() } } catch {}
}

# Bangun SQLiteParameter dari hashtable (aman dari injection, dukung $null).
function ConvertTo-DbParameters {
    param([System.Data.SQLite.SQLiteCommand]$Cmd, [hashtable]$Params)
    if ($null -eq $Params) { return }
    foreach ($k in $Params.Keys) {
        $name = [string]$k
        if (-not $name.StartsWith("@")) { $name = "@" + $name }
        $val = $Params[$k]
        if ($null -eq $val) { $val = [DBNull]::Value }
        $null = $Cmd.Parameters.AddWithValue($name, $val)
    }
}

# Jalankan non-query (CREATE/INSERT/UPDATE/DELETE/PRAGMA). Return: jumlah baris terdampak (-1 utk PRAGMA).
function Invoke-DbExec {
    param(
        [Parameter(Mandatory = $true)]$Connection,
        [Parameter(Mandatory = $true)][string]$Sql,
        [hashtable]$Params = $null
    )
    $cmd = $Connection.CreateCommand()
    try {
        $cmd.CommandText = $Sql
        $cmd.CommandTimeout = 10
        ConvertTo-DbParameters -Cmd $cmd -Params $Params
        return $cmd.ExecuteNonQuery()
    } finally {
        $cmd.Dispose()
    }
}

# Query skalar (SELECT COUNT(*) dll). Return: nilai pertama baris pertama (atau $null).
function Invoke-DbScalar {
    param(
        [Parameter(Mandatory = $true)]$Connection,
        [Parameter(Mandatory = $true)][string]$Sql,
        [hashtable]$Params = $null
    )
    $cmd = $Connection.CreateCommand()
    try {
        $cmd.CommandText = $Sql
        $cmd.CommandTimeout = 10
        ConvertTo-DbParameters -Cmd $cmd -Params $Params
        $result = $cmd.ExecuteScalar()
        if ($result -is [DBNull]) { return $null }
        return $result
    } finally {
        $cmd.Dispose()
    }
}

# Query baris. Return: @(PSCustomObject) - properti = nama kolom. Hasil kosong = @().
function Invoke-DbQuery {
    param(
        [Parameter(Mandatory = $true)]$Connection,
        [Parameter(Mandatory = $true)][string]$Sql,
        [hashtable]$Params = $null
    )
    # List+Add + [pscustomobject][ordered]: $array += itu O(n^2) di PS 5.1 dan Add-Member
    # per sel sangat lambat - 1000 baris bisa makan 1-2 detik per query (x31 ticker per tick).
    $rows = New-Object System.Collections.Generic.List[object]
    $cmd = $Connection.CreateCommand()
    try {
        $cmd.CommandText = $Sql
        $cmd.CommandTimeout = 10
        ConvertTo-DbParameters -Cmd $cmd -Params $Params
        $reader = $cmd.ExecuteReader()
        try {
            while ($reader.Read()) {
                $od = [ordered]@{}
                for ($i = 0; $i -lt $reader.FieldCount; $i++) {
                    $colVal = $reader.GetValue($i)
                    if ($colVal -is [DBNull]) { $colVal = $null }
                    $od[$reader.GetName($i)] = $colVal
                }
                $rows.Add([pscustomobject]$od)
            }
        } finally {
            $reader.Dispose()
        }
        return $rows.ToArray()
    } finally {
        $cmd.Dispose()
    }
}

# Transaksi ACID: $Body dijalankan dalam satu transaksi; error -> rollback + rethrow.
# Pemakaian:
#   Invoke-DbTransaction -Connection $db -Body {
#       param($txDb)
#       Invoke-DbExec -Connection $txDb -Sql "INSERT ..." -Params @{ ... }
#   }
function Invoke-DbTransaction {
    param(
        [Parameter(Mandatory = $true)]$Connection,
        [Parameter(Mandatory = $true)][scriptblock]$Body
    )
    $tx = $Connection.BeginTransaction()
    try {
        & $Body $Connection
        $tx.Commit()
        return $true
    } catch {
        try { $tx.Rollback() } catch {}
        throw
    } finally {
        $tx.Dispose()
    }
}
