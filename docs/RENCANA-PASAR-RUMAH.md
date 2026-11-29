# Rencana: Pasar Rumah Ekonomi Nyata (Listing + Pembeli)

Status: **TERIMPLEMENTASI (Fase C-2)**.
Disepakati di diskusi setelah PR #52 (satu pengelola stocks.json).

Catatan implementasi:
- Pengaturan disimpan sebagai kunci flat `PasarRumah_*` + `TempoPasar` di
  work_config.json agar kompatibel dengan editor AdminGUI yang sudah ada.
- Pembeli random dan pembeli profil sama-sama berakhir di payout
  (Status `TERJUAL`/`MenungguPayout`) yang diproses GUI penjual; listing
  dibersihkan MarketEngine setelah lunas (+ rumah sudah diambil pembeli).
- NPC listing-ulang (markup) dan jalur web/TUI menyusul; lelang tetap terpisah.

## Alur inti

```
[Jual terpilih] di Developer Bangunan
        |
        v
Status rumah: "DIJUAL" (bukan langsung uang masuk)
Rumah muncul di PASAR RUMAH dgn harga minta
        |
        +-- Pembeli PROFIL (ayah2, dst.)
        |       -> cash masuk ke pembuat rumah (payout)
        |       -> rumah pindah ke "Rumah Milik (Sewa)" milik pembeli
        |
        +-- Pembeli RANDOM (kalau terlalu lama tak dibeli)
                +-- harga minta turun bertahap makin lama makin menggoda
                +-- pembeli tercatat dgn nama terbaca di baris pasar rumah
                +-- NPC memegang rumahnya (belum tentu dijual lagi)
```

Inti: **jual = memasang iklan**, bukan mencetak uang.

## Prinsip arsitektur (dipakai dari pelajaran PR #49-#52)

- **MarketEngine = pemilik tunggal `Data\house_market.json`** — dia menjalankan
  simulasi pembeli random, penurunan harga, dan eksekusi penjualan.
- **Aksi profil lewat antrian permintaan** `Data\house_requests.json`
  (pola yang sudah terbukti dari queue.json): `pasang jual`, `tarik iklan`,
  `beli rumah <Id>`. GUI/TUI/web hanya menulis permintaan + membaca pasar.
- Pembeli random tetap jalan **walau tidak ada profil yang sedang buka game**.
- Semua tulis atomik; `.gitignore` mencakup file data runtime.

## Model data listing

```
{ Id, Type, Cost, Facilities,
  HargaAwal, HargaSekarang,        # turun bertahap
  ListedAt, ListedBy,              # profil penjual
  Status: "DIJUAL" | "TERJUAL" | "MenungguPayout",
  Pembeli: { Jenis: "profil"|"random", Nama: "ayah2"|"Bpk. Rahmat", Waktu } }
```

Kolom baru tabel Pasar Rumah: **Pembeli** (nama terbaca) dan **Status**.

## Pembeli random

- Peluang per jam proporsional dengan diskon terhadap nilai wajar rumah.
- Tiap jam tak laku: `HargaSekarang` turun (default 2%) sampai lantai (default 60% HargaAwal).
- Nama NPC dari kumpulan nama Indonesia yang bisa dibaca:
  "Bpk. Rahmat", "Bu Sari", "Keluarga Wijaya", "PT Nusantara Propertindo", dst.
- Setelah dibeli NPC: rumah keluar dari pasar, dimiliki NPC.
- Opsi fase lanjutan: NPC kadang memasang ulang rumah dengan markup (pasar second-hand).

## Pembeli profil & payout lintas-profil

1. Pembeli (GUI miliknya sendiri) memvalidasi cash -> kirim permintaan beli.
2. ME eksekusi: `Status = TERJUAL`, `Pembeli = <profil>`, `Status = MenungguPayout`.
3. Payout ditunggu: GUI penjual (pemilik file profilnya sendiri) melihat
   `MenungguPayout` atas namanya -> memasukkan cash sendiri + menandai lunas.
   Penjual offline -> payout menunggu di file pasar, **tidak pernah hilang**.
4. GUI pembeli melihat `TERJUAL` untuknya -> rumah masuk "Rumah Milik (Sewa)"
   (Renting, fasilitas kosong, sewa mulai berjalan).

Pajak jual 10% tetap dipotong dari payout; Keuntungan tetap dibanding Cost.

## Pengaturan (di work_config.json - bisa diatur dari AdminGUI, hot-reload 3 dtk)

```json
"PasarRumah": {
  "DecayPersenPerJam": 2.0,
  "DecayLantaiPersen": 60.0,
  "PeluangBeliDiskon": 0.5,
  "PeluangBeliPenuh": 0.05,
  "PajakJualPersen": 10.0,
  "NpcListingUlang": false
},
"TempoPasar": 1.0
```

`TempoPasar` mengalikan semua interval pasar: `60` = 1 jam pasar = 1 menit nyata
(untuk pengujian cepat); `1` = tempo normal. Diubah via AdminGUI, tanpa restart.

## Log yang wajib muncul (untuk uji sambil menonton)

```
[PASAR] Harga rumah a3f1 turun 2% -> Rp 1.180.000 (jam ke-3)
[PASAR] Rumah a3f1 dibeli Bpk. Rahmat (random) Rp 1.156.400
[PASAR] Rumah b7c2 dibeli ayah2 (profil) - MenungguPayout utk ayah1
[PASAR] Payout Rp 1.040.760 masuk ke profil ayah1 - lunas
```

## Skenario uji 5 menit

1. Pasang jual rumah dgn harga wajar -> tunggu (TempoPasar cepat) -> pembeli random
   muncul dgn nama terbaca -> cash pembuat tetap 0 sampai payout masuk.
2. Pasang jual rumah kedua -> beli via profil lain (ayah2) -> payout masuk ke
   pembuat -> rumah muncul di "Rumah Milik (Sewa)" ayah2.
3. Ubah `TempoPasar` di AdminGUI -> tempo berubah dalam <=3 detik (hot-reload).

## Keputusan yang masih terbuka (boleh ditentukan saat implementasi)

1. NPC listing-ulang dgn markup: sekarang atau nanti (default `false`).
2. Lelang (fitur ada) digabung ke listing ini atau tetap terpisah.

## Peta rencana besar (acuan)

- **Fase A** - `Modules/Storage.ps1`: Write-JsonSafe / Read-JsonSafe /
  Invoke-WithFileLock (atomik + retry + rotasi .bak + kunci TTL), migrasi bertahap,
  validasi skema + nomor versi format.
- **Fase B** - Pendaftaran profil hanya via TUI; web hanya login/pairing;
  tab "Profil" di AdminGUI (hormati profile lock).
- **Fase C** - Ekonomi saham: order flow (`Data\trades.json`) -> bias trend ME +
  anti-pompa; IPO pemain (`Data\companies.json`, fair value dari bisnis nyata);
  dividen; saham pemain imun vote 51%; 1 IPO per profil.
  **Dokumen ini = bagian Fase C-2** (pasar rumah).
- **Fase D** - Penasihat (advisor) read-only: panel Saran di Dashboard Utama,
  checklist Langkah Awal, perluasan TUI/web.
