# Rencana: Ekonomi Saham Lanjutan / Fase C-1 (trades, bias tren, IPO, dividen)

Status: **TERIMPLEMENTASI (Fase C-1 v1)**.
Menindaklanjuti rencana Fase C: sisi ekonomi saham setelah pasar rumah (C-2).

## Prinsip arsitektur (sama dengan C-2)

- **MarketEngine = pemilik tunggal** `Data\stocks.json` + `Data\companies.json`.
- Aksi profil lewat **antrian** (pola queue.json), GUI/TUI/web hanya menulis
  permintaan + membaca. Semua tulis atomik via `Storage.ps1` (`Write-JsonSafe`)
  dan RMW lintas-proses via `Invoke-WithFileLock`.
- Modul bersama baru: `Modules/StockEconomy.ps1` (dot-source oleh MarketEngine
  dan DashboardGUI).

## Komponen

### 1. Log transaksi `Data\trades.json`
- Setiap eksekusi trade saham (GUI beli/jual; web beli lewat jalur yang sama)
  menambah baris: `{ Ticker, Side: "BELI"|"JUAL", Qty, Price, Trader, Sec, Time }`
  (`Sec` = epoch detik utk perhitungan jendela; `Time` = ISO utk log).
- Ditulis via `Send-TradeLog` (locked append, maks 500 baris, terlama dibuang).

### 2. Bias tren + anti-pompa (MarketEngine)
- Tiap tick ME menghitung **bias per ticker** dari trades dalam jendela
  `Saham_BiasWindowSec` (default 900 dtk): `net = ΣBeli − ΣJual`.
- Bias per tick (% harga) = `sign(net) * min(1, |net| / Saham_BiasSkalaLembar) *
  Saham_BiasMaxPctPerTick` (default maks ±0.004%/tick — kecil, hanya menggeser
  peluang arah, tidak menentukan harga).
- **Anti-pompa** (berlapis):
  1. Bias **0** jika trader berbeda dalam jendela < `Saham_BiasMinTrader`
     (default 2) — satu profil tidak bisa memompa sendirian.
  2. Jendela waktu: trade lama meluruh otomatis.
  3. Saturasi: bias dipatok maksimum meski volume raksasa.
- Pengaturan hot-reload dari `work_config.json` (stempel mtime, pola C-2).

### 3. IPO pemain — `Data\companies.json`
- Profil bisa **mendaftarkan perusahaan** (satu-satunya cara lahirnya saham
  baru selain admin): tombol "IPO" di panel saham DashboardGUI → form (Nama,
  Ticker 3–6 [A-Z0-9], Lembar 100–100000, Harga papan) → antrian
  `Data\ipo_requests.json` `{ Action: "IPO", Profile, Ticker, Name, Shares,
  Harga }`.
- ME memvalidasi lalu menambahkan saham baru ke `stocks.json` dengan penanda
  `IsPlayer = true`, `Owner`, `DivPool`, `DivPaid` + mencatat perusahaan di
  `companies.json` `{ Ticker, Name, Owner, ListedAt, HargaPapan, Lembar,
  DivPaid, Status: "AKTIF" }` + pengumuman.
- Aturan: **1 IPO per profil** (dicek dari companies.json), ticker unik di
  seluruh pasar. IPO v1 **gratis** (biaya papan menyusul bila perlu).
- Batasan v1: IPO hanya via DashboardGUI; penjual-an lembar IPO kembali ke
  pemilik belum ada (saham diperdagangkan normal seperti saham lain).

### 4. Dividen
- Pembelian saham pemain dikenakan **fee dividen** `Saham_DividenPct` (default
  5%) dari nilai beli — total bayar = `price*qty*(1+fee)`. Fee masuk
  `Data\dividend_pool.json` (`{ Ticker, Nominal }`, locked append).
- ME mengakumulasi pool ke `DivPool` saham tsb; tiap `Saham_DividenIntervalSec`
  (default 60 dtk) pool dibayarkan ke pemilik: baris payout
  `{ Id, Owner, Ticker, Nominal, Time, Status: "Menunggu" }` di
  `Data\dividend_payouts.json` + `DivPaid` tercatat.
- **GUI pemilik memproses payout** (pemilik file profilnya sendiri, pola C-2):
  money += Nominal, stats `DividenIncome`, tandai `Lunas` di bawah file lock;
  ME membersihkan baris `Lunas`. Jual saham pemain tidak dikenakan fee di v1.

### 5. Imun vote hapus 51%
- Saham `IsPlayer` **tidak bisa dihapus** lewat vote 51%: ME menolak +
  pengumuman; endpoint web `/api/stock_vote` juga menolak (403).
- Penghapusan saham pemain menyusul lewat mekanisme terpisah (mis. delisting
  oleh pemilik) — di luar C-1 v1.

## Pengaturan baru (kunci flat, editor AdminGUI grup "Ekonomi Saham")

| Kunci | Default | Arti |
|---|---|---|
| `Saham_BiasWindowSec` | 900 | Jendela trade utk bias tren (detik) |
| `Saham_BiasMinTrader` | 2 | Min profil berbeda agar bias aktif |
| `Saham_BiasSkalaLembar` | 500 | Net lembar utk bias maksimum |
| `Saham_BiasMaxPctPerTick` | 0.004 | Bias maks per tick (% harga) |
| `Saham_DividenPct` | 5 | Fee dividen dari nilai beli saham IPO (%) |
| `Saham_DividenIntervalSec` | 60 | Interval pembagian dividen (detik) |

## File baru / diubah

- **Baru**: `Modules/StockEconomy.ps1`, `docs/RENCANA-EKONOMI-SAHAM.md`.
- **Diubah**: `Core/MarketEngine.ps1` (dot-source, bias di loop harga, IPO,
  dividen, imun vote, muat ulang field IsPlayer/Owner/DivPool/DivPaid),
  `Core/DashboardGUI.ps1` (tombol + form IPO, fee + log trade, proses payout
  dividen di timer), `Core/Config.ps1`, `Core/AdminGUI.ps1`,
  `Core/Server.ps1` (vote tolak saham pemain), `.gitignore`.

## Skenario uji manual (Windows, ± 5 menit)

1. Jalankan ServerGUI + DashboardGUI + MarketEngine + AdminGUI.
2. AdminGUI → grup "Ekonomi Saham": set `Saham_DividenIntervalSec = 30` (tes cepat).
3. DashboardGUI → tombol "IPO": daftarkan perusahaan (mis. Ticker `TST1`,
   1000 lembar, harga 100). ≤ beberapa detik saham `TST1` muncul di daftar,
   pengumuman muncul, `Data\companies.json` terisi.
4. Coba IPO lagi dgn profil sama → ditolak "1 IPO per profil".
5. Profil lain (atau profil sama via web) beli `TST1` → total bayar = harga + 5%,
   `Data\trades.json` bertambah, pool dividen terisi.
6. Tunggu interval dividen → konsol penjual menampilkan "[SAHAM] Dividen ...",
   uang bertambah, payout ditandai Lunas dan dibersihkan ME.
7. Coba vote hapus `TST1` via web → ditolak (imun).
8. Beli satu saham non-IPO dgn 2 profil berbeda → lihat di `Data\market.log`
   / grafik: arah tren cenderung mengikuti tekanan beli (bias kecil).
