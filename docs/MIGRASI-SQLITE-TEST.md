# Urutan Test Migrasi JSON ke SQLite

Status: Fase 0 sudah terdokumentasi. Fase 1 menambahkan hardening dual-write dan reconciliation read-only; fase berikutnya tetap memerlukan PR dan gate masing-masing.

## Aturan umum

1. Jangan melakukan uji tulis langsung pada `Data` produksi. Gunakan salinan di folder temporary atau environment test.
2. Tutup game sebelum backup, migrasi profil, cutover, atau rollback.
3. Simpan bukti berupa exit code, ringkasan laporan, jumlah record, dan log error. Jangan membagikan saldo atau data profil individu.
4. Setiap fase harus memiliki backup, rekonsiliasi, dan prosedur rollback yang dapat dibuktikan.

## Fase 0 — Audit, inventory, baseline, dan backup

Tujuan: mengetahui isi JSON/SQLite sebelum ada perubahan data.

1. Jalankan parser PowerShell untuk `Tools/Audit-Migration.ps1` dan `Tests/Smoke-MigrationAudit.ps1`.
2. Jalankan `Tests/Smoke-MigrationAudit.ps1` pada data tiruan.
   - Inventory profil, saham, history, dan file JSON sesuai fixture.
   - Tidak ada `game.db` baru.
   - Data hilang tanpa `-AllowMissingData` menghasilkan exit `2`.
   - `-AllowMissingData` menghasilkan exit `0`.
   - `-OutputPath` yang sudah ada ditolak dan isi file tidak berubah.
3. Pada mesin Windows dengan game berhenti, jalankan audit read-only pada data nyata:
   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File Tools\Audit-Migration.ps1
   ```
   Gunakan `-OutputPath` dengan nama laporan baru jika laporan JSON diperlukan.
4. Tinjau inventory semua file JSON, profil, tabel SQLite, count, sumber history, warning, dan drift. Exit `0` berarti audit selesai tanpa drift; exit `1` berarti drift; exit `2` berarti audit belum lengkap.
5. Buat backup penuh folder `Data` setelah game berhenti.
6. Restore backup ke folder terpisah, bukan menimpa data asli. Jalankan audit terhadap salinan restore untuk membuktikan backup dapat dibaca.
7. Catat baseline dan putuskan setiap drift: diterima dengan alasan, diperbaiki, atau menjadi gate sebelum Fase 1.

Bukti yang sudah tersedia di sandbox: parser dan smoke test Fase 0 lulus pada data tiruan. Audit data nyata, backup, restore, dan SQLite Windows masih wajib dilakukan di mesin pengguna.

**Gate Fase 0:** baseline tersimpan, backup dan restore terbukti, drift telah ditinjau.

## Alur untuk fase berikutnya

1. Buat implementasi dan PR untuk fase berikutnya.
2. Setelah PR fase tersebut diberikan, susun urutan test khusus untuk fase itu.
3. Gunakan hasil Fase 0 sebagai baseline, bukan sebagai bukti bahwa test fase berikutnya sudah lulus.

## Fase 1 — Hardening dual-write dan reconciliation

Tujuan Fase 1 adalah membuat penulisan announcements dan trades aman tanpa mengubah JSON menjadi bukan sumber kebenaran. SQLite tetap mirror. Fase ini tidak melakukan backfill produksi, menghapus record, atau mengubah saldo.

Perubahan utama:

- `MirrorKey` nullable ditambahkan ke `announcements` dan `trades` melalui schema migration v9, beserta unique index. Baris lama tetap ada dengan `MirrorKey = NULL`.
- Penulisan JSON announcements dan trades memakai file lock, validasi array, cap retensi, dan penulisan atomik.
- Mirror hanya dipanggil setelah JSON berhasil ditulis. Mirror tetap silent-fail; jika SQLite gagal, JSON tetap tersimpan dan drift terlihat pada reconciliation.
- Retry dengan `MirrorKey` dan payload yang sama tidak membuat duplikat. Payload yang berbeda dengan kunci yang sama ditolak.
- `Tests/Smoke-DataStore.ps1` dan `Tests/Smoke-Db.ps1` memakai database temporary, bukan `Data\game.db` produksi.

### 1. Update dan smoke test terisolasi

Jalankan dari root repository Windows setelah PR Fase 1 digabung:

```powershell
cd D:\powershell\ClickTycoonIdle
git checkout main
git pull origin main

powershell -NoProfile -ExecutionPolicy Bypass -File Tests\Smoke-Db.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File Tests\Smoke-DataStore.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File Tests\Smoke-DualWrite.ps1
```

Hasil yang diharapkan:

```text
SMOKE RESULT: 14/14 PASS
SMOKE RESULT: 25/25 PASS
DUAL_WRITE SMOKE RESULT: 20/20 PASS
```

Setiap perintah harus menghasilkan exit code `0`. Smoke test menggunakan folder temporary; jangan mengganti path test ke `Data` produksi. Jalankan juga regresi Fase 0:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File Tests\Smoke-MigrationAudit.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File Tests\Smoke-MigrationSnapshots.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File Tests\Smoke-MigrationReconcile.ps1
```

Hasil yang diharapkan adalah `2/2 PASS`, `2/2 PASS`, dan `11/11 PASS`, masing-masing dengan exit code `0`.

### 2. Backup wajib sebelum menyentuh data nyata

Tutup semua instance game dan AdminGUI. Pastikan tidak ada proses yang masih membuka `Data\game.db`, `game.db-wal`, atau `game.db-shm`. Buat backup penuh folder `Data` ke folder di luar repository, lalu restore ke folder terpisah dan verifikasi hash serta `PRAGMA integrity_check` dalam mode read-only.

**Backup: BELUM dilakukan oleh tool ini. Tutup game dan backup Data sebelum Fase 1.** Fase 1 tidak membuat backup otomatis dan selalu melaporkan `BackupPerformed = $false`.

Jangan melanjutkan ke penulisan produksi jika backup atau restore belum terverifikasi.

### 3. Reconciliation read-only

Schema v9 diterapkan oleh `Get-GameDb` saat game atau test host dibuka. Uji penerapan itu terlebih dahulu pada restore copy, bukan dengan membuka game produksi hanya untuk migrasi. Untuk rollout produksi, lakukan setelah backup/restore terverifikasi, tutup game setelahnya, buat backup baru, lalu jalankan reconciliation read-only. Gunakan path laporan baru di luar folder `Data`:

```powershell
$root = 'D:\powershell\ClickTycoonIdle'
$report = "D:\powershell\MigrationReports\dual-write-$(Get-Date -Format 'yyyyMMdd-HHmmss-fff').json"
powershell -NoProfile -ExecutionPolicy Bypass -File Tools\Reconcile-DualWrite.ps1 -RootPath $root -OutputPath $report
$LASTEXITCODE
```

Interpretasi exit code:

- `0`: announcements dan trades cocok (`OK`).
- `1`: ada `REVIEW` atau `RETENTION_CANDIDATE`; tinjau laporan secara lokal. Jangan menghapus JSON/DB otomatis.
- `2`: fatal/read error, JSON atau SQLite tidak dapat dibaca, integrity check gagal, atau path laporan tidak valid.

Laporan memakai count, hash, status, dan technical locator; tidak menampilkan pesan, trader, nominal, nama profil, atau timestamp record mentah. `JsonOnly` adalah kandidat mirror gap. `DbOnly` perlu dinilai terhadap cap retensi. `ValueDiff` berarti MirrorKey yang sama memiliki payload berbeda. `DuplicateMirrorKeys` menunjukkan idempotency perlu ditinjau.

### 4. Gate dan rollback Fase 1

Gate Fase 1 baru terpenuhi jika smoke test lulus, backup/restore terverifikasi, schema v9 tercatat, dan reconciliation telah ditinjau. Fase 1 tidak melakukan backfill; JSON-only dan DB-only tetap menjadi input review untuk Fase 2.

Jika hasil tidak sesuai, hentikan rollout dan restore backup ke folder terpisah untuk verifikasi. Jangan menghapus `game.db-wal`, `game.db-shm`, record JSON, atau record SQLite sebagai prosedur rollback. Gunakan backup yang sudah terverifikasi dan ulangi reconciliation read-only sebelum keputusan berikutnya.

## Shutdown graceful Core hidden

Restart Center v1.8 menggunakan stop request beridentitas untuk MarketEngine hidden:

- `Data\market_engine.pid` berisi `PID|StartTimeTicks`.
- Stop request disimpan per instance sebagai `Data\market_engine.stop.PID.StartTimeTicks`; request dari identity lama tidak dapat menghentikan instance baru.
- Restart Center menulis request hanya setelah identity sidecar dan `StartTime` proses cocok. Penulisan memakai temporary file dan penggantian atomik.
- MarketEngine memeriksa request setiap loop. Server Web API memakai `BeginGetContext` dengan wait maksimal 500 ms, lalu menutup listener dan koneksi DB melalui `finally`.
- MarketEngine menunggu Web API maksimal 5 detik, menutup DB, membersihkan sidecar hanya untuk identity yang cocok, dan melepaskan singleton lock terakhir.

Jalankan smoke test terisolasi dari root repository:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File Tests\Smoke-MarketEngineShutdown.ps1
```

Hasil yang diharapkan: `MARKET_ENGINE_SHUTDOWN SMOKE RESULT: 8/8 PASS` dan exit code `0`. Test memakai folder temporary dan tidak menyentuh `Data` produksi.

**Batas upgrade:** proses MarketEngine yang sudah berjalan dengan kode lama tidak dapat mengenali mekanisme stop request baru. Lakukan satu restart ke build yang memuat kode ini; setelah itu tombol **Matikan** pada Core hidden memakai stop request. Jangan menghapus `game.db-wal` atau `game.db-shm`, dan jangan menjalankan backup selama proses masih memegang file tersebut.

### Script mandiri untuk Core hidden

Script berikut dapat digunakan tanpa membuka Restart Center. `-RootPath` adalah root repository/game, dan `-TimeoutSec` adalah batas tunggu maksimal:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File Tools\Stop-MarketEngine.ps1 `
  -RootPath 'D:\powershell\ClickTycoonIdle' `
  -TimeoutSec 15
$LASTEXITCODE
```

Script memvalidasi `market_engine.pid` dan `StartTime` proses sebelum menulis stop request. Setelah proses berhenti, script membersihkan stop request dan sidecar hanya untuk identity yang cocok. Script tidak membuka DB, tidak force-kill, dan tidak menghapus WAL/SHM. Script ini memerlukan MarketEngine yang sudah memuat mekanisme stop request; proses lama akan menghasilkan timeout/`STILL_RUNNING`.

Interpretasi hasil:

- `0` dan `STOPPED_CLEAN`: MarketEngine terkonfirmasi berhenti dan control file bersih.
- `1` dan `STILL_RUNNING` atau `REVIEW`: proses masih hidup, timeout, identity berubah, atau cleanup perlu ditinjau; tidak ada tindakan paksa.
- `2`: sidecar/PID/identity tidak valid, proses tidak dapat diverifikasi, atau penulisan kontrol gagal.

`STOPPED_CLEAN` hanya berlaku untuk MarketEngine, bukan bukti bahwa semua komponen game telah berhenti atau backup sudah aman. Backup tetap memerlukan game berhenti total dan verifikasi backup/restore.

Jalankan smoke test script mandiri:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File Tests\Smoke-StopMarketEngine.ps1
```

Hasil yang diharapkan: `STOP_MARKET_ENGINE SMOKE RESULT: 5/5 PASS` dan exit code `0`.

## Perbaikan keamanan SQLite items 1–4

Perbaikan ini memastikan:

- Mirror profil SQLite dipanggil hanya setelah penulisan JSON profil berhasil.
- `stocks.json` tetap menyimpan `History` sebagai fallback, walaupun mirror candle ke SQLite aktif.
- Force-stop dan restart membatalkan aksi jika PID, `StartTime`, command line, atau sidecar MarketEngine tidak cocok.
- JSON memakai lock per file, temporary file unik, replace atomik, dan fallback `.bak` untuk primary missing, kosong, korup, atau tidak dapat dibaca.

### Update dan verifikasi di Windows

Jalankan dari root repository setelah PR digabung:

```powershell
cd D:\powershell\ClickTycoonIdle
git checkout main
git pull origin main

powershell -NoProfile -ExecutionPolicy Bypass -File Tests\Smoke-Storage.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File Tests\Smoke-SqliteSafety.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File Tests\Smoke-DualWrite.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File Tests\Smoke-MarketEngineShutdown.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File Tests\Smoke-StopMarketEngine.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File Tests\Smoke-DataStore.ps1
```

Hasil yang diharapkan:

```text
STORAGE SMOKE RESULT: 7/7 PASS
SQLITE_SAFETY SMOKE RESULT: 7/7 PASS
DUAL_WRITE SMOKE RESULT: 20/20 PASS
MARKET_ENGINE_SHUTDOWN SMOKE RESULT: 8/8 PASS
STOP_MARKET_ENGINE SMOKE RESULT: 5/5 PASS
SMOKE RESULT: 25/25 PASS
```

Setiap perintah harus ber-exit code `0`. `Smoke-DataStore.ps1` memerlukan provider SQLite Windows; sandbox Linux tidak dapat membuktikan hasil tersebut. Semua test memakai temporary directory, bukan `Data` produksi.

Setelah verifikasi lulus, hentikan game dengan mekanisme graceful yang tersedia. Jangan force-kill, jangan hapus `game.db-wal` atau `game.db-shm`, dan jangan buat backup selama proses masih memegang file database. Backup dan restore tetap harus diverifikasi sebelum cutover atau Fase 2.
