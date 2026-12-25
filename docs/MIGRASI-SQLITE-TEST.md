# Urutan Test Migrasi JSON ke SQLite

Status: rencana pengujian untuk Fase 0–7. Fase 0 sudah memiliki tool audit dan smoke test; Fase 1–7 masih harus diimplementasikan satu per satu. Setiap fase sebaiknya dikirim dalam PR terpisah.

## Aturan umum

1. Jangan melakukan uji tulis langsung pada `Data` produksi. Gunakan salinan di folder temporary atau environment test.
2. Tutup game sebelum backup, migrasi profil, cutover, atau rollback.
3. Simpan bukti berupa exit code, ringkasan laporan, jumlah record, dan log error. Jangan membagikan saldo atau data profil individu.
4. Setiap fase harus memiliki backup, rekonsiliasi, dan prosedur rollback yang dapat dibuktikan.
5. Test yang belum tersedia ditandai **akan dibuat pada fase terkait**; jangan dianggap sudah lulus hanya karena dokumentasi ini ada.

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
7. Catat baseline dan putuskan setiap drift: diterima dengan alasan, diperbaiki, atau menjadi gate Fase 1.

Bukti yang sudah tersedia di sandbox: parser dan smoke test Fase 0 lulus pada data tiruan. Audit data nyata, backup, restore, dan SQLite Windows masih wajib dilakukan di mesin pengguna.

**Gate Fase 0:** baseline tersimpan, backup dan restore terbukti, drift telah ditinjau.

## Fase 1 — Hardening SQLite dan dual-write

Tujuan: SQLite aman digunakan sebagai mirror tanpa mengubah sumber kebenaran JSON secara mendadak.

1. Jalankan `Tests/Smoke-Db.ps1` pada database temporary.
2. Uji pembuatan schema dan migrasi versi berulang; menjalankan ulang harus idempoten.
3. Uji WAL, `busy_timeout`, pembaca paralel, dan penulisan yang antre.
4. Uji fallback JSON-only ketika database tidak ada, corrupt, atau tidak dapat dibuka.
5. Uji dual-write untuk setiap mirror yang diimplementasikan: announcements, trades, stock history, ledger, dividend payouts, receipts, serta mirror lain sesuai scope fase.
6. Bandingkan JSON dan SQLite berdasarkan key/count; uji retry tidak membuat duplikat.
7. Lakukan failure injection pada penulisan dan pastikan transaksi rollback serta game tetap berjalan dengan fallback.
8. Jalankan smoke GUI dan uji performa pada data berukuran realistis.

**Gate Fase 1:** tidak ada duplikat/kehilangan data, fallback berfungsi, rekonsiliasi lulus, rollback terbukti.

## Fase 2 — Backfill data append-only

Tujuan: memindahkan data yang hanya bertambah tanpa mengganggu alur pasar.

1. Pilih satu dataset append-only pada salinan data; jangan backfill banyak dataset sekaligus.
2. Jalankan backfill dan ulangi dengan input yang sama; hasil akhir harus sama dan tidak ada duplikat.
3. Rekonsiliasi count, key, timestamp, dan rentang data JSON versus SQLite.
4. Uji retention dan normalisasi timestamp UTC/lokal.
5. Jalankan `Tests/Smoke-Chart.ps1` dan `Tests/Smoke-ChartGui.ps1` bila history ikut bermigrasi.
6. Uji grafik besar dan kartu saham dengan data segar, data lama, dan history kosong.
7. Uji rollback/backfill ulang dari backup.

**Gate Fase 2:** backfill idempoten, rekonsiliasi nol selisih yang tidak dijelaskan, grafik tetap tampil.

## Fase 3 — Data pasar dan referensi

Tujuan: memindahkan data pasar dengan MarketEngine tetap menjadi single-writer.

1. Uji bahwa GUI, TUI, dan web tidak menulis langsung reference data yang dimiliki MarketEngine.
2. Migrasikan `stocks`, `companies`, IPO/delisting, dan dividend pool pada salinan data.
3. Uji dua profil atau lebih yang melakukan trade secara bersamaan; tidak boleh ada lost update.
4. Rekonsiliasi harga, kepemilikan perusahaan, dividen, dan history dengan sumber JSON.
5. Uji kegagalan MarketEngine dan pastikan permintaan/profile tetap aman serta dapat diproses ulang.
6. Ulangi smoke chart dan smoke ekonomi saham setelah cutover mirror.

**Gate Fase 3:** single-writer terbukti, tidak ada lost update, data pasar rekonsiliasi.

## Fase 4 — Queue, request, house, dan devices

Tujuan: memindahkan alur antrean tanpa kehilangan permintaan.

1. Uji urutan queue, status transition, retry, dan idempotency.
2. Uji IPO request, stock request/vote, house market/request, work config, dan devices sesuai scope.
3. Uji integrasi Server/API dengan DashboardGUI dan TUI untuk request online dan offline.
4. Uji dua request bersamaan serta crash di tengah proses; tidak boleh ada request hilang atau terproses dua kali.
5. Uji rollback ke JSON dan proses ulang antrean dari backup.

**Gate Fase 4:** setiap request mempunyai status akhir yang jelas dan aman diproses ulang.

## Fase 5 — Profil pemain

Tujuan: memigrasikan profil satu per satu dengan rekonsiliasi keuangan.

1. Pilih satu profil test dan buat backup sebelum menyentuh salinan.
2. Migrasikan satu profil; bandingkan `Player.Money`, holdings, level, playtime, dan metadata tanpa menampilkan nilai sensitif di log bersama.
3. Rekonsiliasi `profile_mirror` dan ledger per profil.
4. Uji isolasi dua profil serta profile lock GUI/TUI/web.
5. Uji save, load, restart, dan restore profil yang dimigrasikan.
6. Ulangi hanya untuk profil berikutnya setelah profil pertama lulus; jangan bulk-migrate produksi.

**Gate Fase 5:** setiap profil mempunyai rekonsiliasi keuangan dan restore yang lulus.

## Fase 6 — Metadata bisnis, pabrik, toko, dan tambang

Tujuan: menormalkan metadata yang masih tersimpan sebagai JSON di dalam profil.

1. Uji normalisasi `GoodsBusinesses` pada salinan profil, termasuk entri lama.
2. Verifikasi paket, tahap produksi, warehouse/capacity, automatisasi, kode badan usaha, tanggal, produk, dan rantai pasok.
3. Uji panel aktif TAMBANG, PABRIK, dan TOKO: usaha yang sudah dibuka menampilkan aktivitas, bukan formulir buka usaha.
4. Uji tombol produksi, upgrade, automatisasi, dan jual hasil beserta teks serta fungsi tombol.
5. Uji kategori ledger untuk buka usaha, upgrade, automatisasi, dan penjualan hasil.
6. Uji rollback metadata dan save/load ulang profil.

**Gate Fase 6:** metadata lama terbaca, panel aktif benar, seluruh aksi bisnis dan ledger lulus.

## Fase 7 — Cutover dan retirement JSON

Tujuan: beralih ke SQLite secara terkontrol tanpa kehilangan kemampuan rollback.

1. Aktifkan feature flag hanya pada environment test/salinan data.
2. Bandingkan seluruh dataset JSON versus SQLite sebelum cutover.
3. Uji rollback ke backup JSON dan buktikan game tetap dapat dijalankan.
4. Lakukan cutover dengan game berhenti setelah backup final.
5. Pantau log dan rekonsiliasi selama soak period; jangan menghapus JSON selama periode ini.
6. Arsipkan JSON hanya setelah semua gate lulus; lakukan restore drill terakhir.
7. Jalankan seluruh smoke test relevan sebagai regression final.

**Gate Fase 7:** cutover dan rollback sama-sama terbukti, data lengkap, dan JSON hanya diarsipkan setelah soak period.

## Bukti minimal per PR fase

| Fase | Bukti wajib |
|---|---|
| 0 | Laporan audit, backup, restore drill, daftar drift |
| 1 | Schema/idempotency, concurrency, fallback, dual-write reconciliation |
| 2 | Backfill idempotent, count/key reconciliation, chart smoke |
| 3 | Single-writer test, concurrent trade test, market reconciliation |
| 4 | Queue/request retry, crash recovery, API/GUI integration |
| 5 | Per-profile financial reconciliation, lock, save/load/restore |
| 6 | Metadata normalization, active-panel UI test, business ledger test |
| 7 | Feature-flag cutover, JSON rollback, soak report, final regression |
