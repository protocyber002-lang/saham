# Urutan Test Fase 0 — Migrasi JSON ke SQLite

Status: dokumen ini khusus untuk Fase 0. Untuk Fase 1 dan seterusnya, urutan test akan disusun setelah PR untuk fase tersebut diberikan.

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
