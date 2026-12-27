# Smoke-Db.ps1 - Uji fondasi SQLite (Fase 0) di mesin nyata.
# Jalankan di Windows PowerShell 5.1 (utama) dan boleh juga pwsh 7:
#   powershell -NoProfile -ExecutionPolicy Bypass -File Tests\Smoke-Db.ps1
# Harus keluar: SMOKE RESULT: 14/14 PASS (exit code 0).

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$smokeRoot = Join-Path ([IO.Path]::GetTempPath()) ("saham-db-smoke-" + [Guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $smokeRoot -Force

$pass = 0
$fail = 0
function Check($name, $cond) {
    if ($cond) {
        Write-Host ("PASS: " + $name) -ForegroundColor Green
        $script:pass++
    } else {
        Write-Host ("FAIL: " + $name) -ForegroundColor Red
        $script:fail++
    }
}

Write-Host ("PowerShell: " + $PSVersionTable.PSVersion.ToString() + " | Proses 64-bit: " + [Environment]::Is64BitProcess)

# 1. Muat DLL sesuai arsitektur
try {
    . (Join-Path $repoRoot "Modules\Db.ps1")
    $null = Import-DbAssembly
    Check "1. DLL System.Data.SQLite dimuat (arsitektur cocok)" $true
} catch {
    Check ("1. DLL System.Data.SQLite dimuat - GAGAL: " + $_.Exception.Message) $false
    Write-Host "SMOKE RESULT: $pass/$($pass + $fail) PASS" -ForegroundColor Yellow
    exit 1
}

# DB uji terpisah - tidak menyentuh data game
$dbPath = Join-Path $smokeRoot 'sqlite_smoke_test.db'
if (Test-Path $dbPath) { Remove-Item $dbPath -Force -ErrorAction SilentlyContinue }
foreach ($extra in @("$dbPath-wal", "$dbPath-shm")) { if (Test-Path $extra) { Remove-Item $extra -Force -ErrorAction SilentlyContinue } }

# 2. Buka koneksi + WAL
$db = $null
try {
    $db = Open-Db -Path $dbPath
    Check "2. Koneksi dibuka" ($null -ne $db -and $db.State -eq [System.Data.ConnectionState]::Open)
} catch {
    Check ("2. Koneksi dibuka - GAGAL: " + $_.Exception.Message) $false
    Write-Host "SMOKE RESULT: $pass/$($pass + $fail) PASS" -ForegroundColor Yellow
    exit 1
}

try {
    # 3. Journal mode WAL
    $jm = [string](Invoke-DbScalar -Connection $db -Sql "PRAGMA journal_mode;")
    Check "3. journal_mode = wal" ($jm -ieq "wal")

    # 4. CREATE TABLE
    $null = Invoke-DbExec -Connection $db -Sql "CREATE TABLE IF NOT EXISTS smoke_test (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, val REAL NOT NULL, ts TEXT NOT NULL);"
    Check "4. CREATE TABLE" $true

    # 5. INSERT dengan parameter
    $n = Invoke-DbExec -Connection $db -Sql "INSERT INTO smoke_test (name, val, ts) VALUES (@name, @val, @ts);" -Params @{ name = "BAKRIE"; val = 15000.42; ts = [DateTime]::Now.ToString("o") }
    Check "5. INSERT berparameter (1 baris)" ($n -eq 1)

    # 6. Query balik + tipe
    $rows = @(Invoke-DbQuery -Connection $db -Sql "SELECT id, name, val, ts FROM smoke_test WHERE name = @name;" -Params @{ name = "BAKRIE" })
    Check "6. SELECT balik 1 baris" ($rows.Count -eq 1)
    Check "6b. Nilai & tipe benar" ($rows[0].name -eq "BAKRIE" -and [Math]::Abs([double]$rows[0].val - 15000.42) -lt 0.001 -and -not [string]::IsNullOrEmpty([string]$rows[0].ts))

    # 7. Transaksi: 500 insert atomik + waktu
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $null = Invoke-DbTransaction -Connection $db -Body {
        param($txDb)
        for ($i = 0; $i -lt 500; $i++) {
            $null = Invoke-DbExec -Connection $txDb -Sql "INSERT INTO smoke_test (name, val, ts) VALUES (@name, @val, @ts);" -Params @{ name = "bulk"; val = [double]$i; ts = [DateTime]::Now.ToString("o") }
        }
    }
    $sw.Stop()
    $cnt = [int](Invoke-DbScalar -Connection $db -Sql "SELECT COUNT(*) FROM smoke_test;")
    Check "7. Transaksi 500 insert atomik (total $cnt baris, $($sw.ElapsedMilliseconds) ms)" ($cnt -eq 501)

    # 8. Rollback: insert lalu error -> data tidak bertambah
    $rolledBack = $true
    try {
        Invoke-DbTransaction -Connection $db -Body {
            param($txDb)
            $null = Invoke-DbExec -Connection $txDb -Sql "INSERT INTO smoke_test (name, val, ts) VALUES ('rollback', 1, 'x');"
            throw "simulasi error"
        }
        $rolledBack = $false
    } catch {}
    $cnt2 = [int](Invoke-DbScalar -Connection $db -Sql "SELECT COUNT(*) FROM smoke_test;")
    Check "8. ROLLBACK bekerja (count tetap $cnt2)" ($rolledBack -and $cnt2 -eq 501)

    # 9. UPDATE + SCALAR
    $null = Invoke-DbExec -Connection $db -Sql "UPDATE smoke_test SET val = @v WHERE name = @n;" -Params @{ v = 16000.5; n = "BAKRIE" }
    $v = [double](Invoke-DbScalar -Connection $db -Sql "SELECT val FROM smoke_test WHERE name = @n;" -Params @{ n = "BAKRIE" })
    Check "9. UPDATE + scalar" ([Math]::Abs($v - 16000.5) -lt 0.001)

    # 10. Query hasil kosong = @() tanpa error
    $empty = @(Invoke-DbQuery -Connection $db -Sql "SELECT * FROM smoke_test WHERE name = @n;" -Params @{ n = "TIDAK_ADA" })
    Check "10. Query kosong -> @() tanpa error" ($empty.Count -eq 0)
} finally {
    Close-Db -Connection $db
    Check "11. Koneksi ditutup" $true
    Start-Sleep -Milliseconds 200
    if (Test-Path $dbPath) { Remove-Item $dbPath -Force -ErrorAction SilentlyContinue }
    foreach ($extra in @("$dbPath-wal", "$dbPath-shm")) { if (Test-Path $extra) { Remove-Item $extra -Force -ErrorAction SilentlyContinue } }
}

# 12. Ketahanan: file DB korup -> Open-Db melempar error (tertangani, tidak crash proses)
$corruptPath = Join-Path $smokeRoot 'sqlite_smoke_corrupt.db'
foreach ($extra in @("$corruptPath-wal", "$corruptPath-shm")) { if (Test-Path $extra) { Remove-Item $extra -Force -ErrorAction SilentlyContinue } }
[System.IO.File]::WriteAllText($corruptPath, "INIBUKANDATABASEFILESQLITESAMAHOHXXX")
$threw = $false
try { $null = Open-Db -Path $corruptPath } catch { $threw = $true }
Check "12. DB korup -> Open-Db melempar error (tertangani)" $threw

# 13. Close-Db pada objek koneksi sembarangan aman (tidak melempar)
$nullSafe = $true
try { Close-Db -Connection (New-Object PSObject) } catch { $nullSafe = $false }
Check "13. Close-Db koneksi dummy aman (tidak melempar)" $nullSafe
if (Test-Path $corruptPath) { Remove-Item $corruptPath -Force -ErrorAction SilentlyContinue }
foreach ($extra in @("$corruptPath-wal", "$corruptPath-shm")) { if (Test-Path $extra) { Remove-Item $extra -Force -ErrorAction SilentlyContinue } }

Remove-Item -LiteralPath $smokeRoot -Recurse -Force -ErrorAction SilentlyContinue
$total = $pass + $fail
Write-Host ""
Write-Host ("SMOKE RESULT: $pass/$total PASS") -ForegroundColor $(if ($fail -eq 0) { "Green" } else { "Red" })
exit $fail
