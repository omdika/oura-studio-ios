# Oura Studios — Product & Engineering Handoff

Custom iOS inventory app for a self-production accessories business (scrunchies, etc.).
Core problem this app solves: **accurate HPP (COGS) calculation when raw fabric is cut into multiple product sizes with different fabric types**, plus sales, stock, and margin tracking.

### 📚 Document Map & Sub-contracts

To keep context windows lean and token-efficient for developers and AI agents, the detailed specifications have been split into domain-specific contracts:

1. 📱 **[UI Spec & Screens Flow (Design & Frontend)](ui_spec.md)**
   - Bottom navigation structure & 5 main tab specifications.
   - Screen flows (Login SSO, Bahan purchases, Resep multi-fabric, Cutting Optimizer step-by-step, Products & Sales screens).
2. 🔌 **[Database Schema & API Contract (Backend & Integration)](api_contract.md)**
   - Complete PostgreSQL/Supabase database tables, types, and constraints.
   - Exact REST API endpoints, request/response payload examples, and JWT token verification steps.
   - Completeness audit log (create, edit, delete logic per resource).
3. 📈 **[Open Decisions & Implementation Status (Product & QA)](implementation_status.md)**
   - Architecture milestones status checklist.
   - Historical regression bug fixes.
   - Seed data configurations & live backend Cloud Run connection parameters.

---

## Revision History (Latest 4)

| Version | Date | Changed by | Summary |
|---|---|---|---|
| v3.98 | 2026-12-26 | Frontend | **PLANNED: Intercept Harga Event pada Cetak Label QR (Detail Produk & Generator QR).** `PrintPreviewSheet` (digunakan baik halaman detil produk `ProdukDetailView` baris 312 maupun generator QR via `QRPrintPreviewSheet`) diubah: saat toggle "Sertakan Harga" ON, harga yang dicetak ke label QR termal 33×15mm = `size.sellingPrice + eventAdjustment` (harga asli ditambah penyesuaian harga event via `EventPriceAdjustmentHelper.adjustment(...)`, logika yang sama dengan `ProdukListView`/`ProdukDetailView`/`TambahPenjualanSheet`, tidak ada logika baru; 4 `@AppStorage` event dipakai agar satu sumber kebenaran + re-render). Preview on-screen (`ThermalLabelPreviewCard`) menampilkan harga gabungan yang sama ditambah caption `Event +<nominal>`. Event ikut dicetak sebagai bagian dari nominal harga di label QR termal. QR payload tidak diubah (harga payload tetap `sellingPrice` dasar). Frontend-only, tanpa backend. Rincian spesifikasi: `doc/versions/v3.98.md`. |
| v3.97 | 2026-12-20 | Brainstorm / Frontend | **PLANNED: Toggle Sembunyikan Total Penjualan Hari Ini di Beranda.** Tambah toggle hide (icon mata) pada nilai `Pendapatan Hari Ini` (`todayRevenue`) di `BerandaView` (`salesCard`). Saat ON, nominal diganti teks ter-disembunyikan; stat lain (transaksi, item terjual, margin) tetap terlihat. Konfigurasi tersimpan di local device via `@AppStorage` / `UserDefaults` (key `oura.dashboard.hideTodayRevenue`, default `false`). Frontend-only, tanpa perubahan backend. Rincian spesifikasi: `doc/versions/v3.97.md`. |
| v3.96 | 2026-12-09 | Fullstack / Brainstorm | **PLANNED: Fitur Produk Bundling (Paket Produk).** Produk bisa ditandai sebagai bundling yang berisi beberapa produk (ProductSize) yang sudah ada, masing-masing dengan qty per paket, ditambah kolom biaya pengemasan (`packaging_cost`). Bundling tampil di daftar produk (badge "Paket"), bisa dicetak QR codenya seperti produk biasa, dan saat dipindai/dipilih di kasir (catat penjualan), sistem mencatat penjualan setiap anggota paket serta langsung mengurangi stok masing-masing anggota (stok divalidasi untuk semua anggota sebelum commit, atomic). Pendekatan additive (tabel baru + kolom baru), tidak breaking. Rincian spesifikasi: `doc/versions/v3.96.md`. |
| v3.95 | 2026-12-02 | Brainstorm / Frontend+Backend | **PLANNED: Fitur Retur Produk di Kasir POS.** Prosedur retur/koreksi transaksi penjualan (misal kasir salah input produk atau harga) sebagai nota retur baru yang terhubung ke invoice asli, dengan audit trail, validasi qty retur, opsi restock stok, refund ke metode pembayaran asli, approval manajer (PIN) untuk nominal besar, dan pemisahan laporan retur dari penjualan bersih. Harga jual **tidak dikunci dari katalog** — kasir boleh mengetik harga bebas (input biasanya dilakukan langsung oleh owner), dengan validasi harga ≥ 0 dan opsional peringatan jika menyimpang dari katalog tanpa memblokir penyimpanan. Tidak ada kode implementasi di versi ini. Rincian spesifikasi: `doc/versions/v3.95.md`. |
| v3.94 | 2026-11-30 | Frontend | **PLANNED: Perbaikan Resolusi Kategori & Label Penyesuaian Harga Event di Halaman Produk Detail & Varian Detail.** Memastikan kategori produk (pouch/scrunchie/all) ter-resolve secara akurat dengan pass-through `product.category` dan normalisasi string di `ProdukDetailView`, `SizeGroupRow`, `ProdukVariantRow`, dan `ProdukSizeDetailView`, serta menambahkan keterangan transparan di bawah harga bahwa harga tersebut mencakup penyesuaian harga event. Rincian spesifikasi: `doc/versions/v3.94.md`. |
| v3.93 | 2026-11-30 | Frontend | **PLANNED: Tombol Cetak QR Code Label di Scan Produk (Scan QR Produk) dengan Modal Dialog Jumlah Pcs & Opsi Sertakan Harga.** Tambah tombol "Cetak QR Code Label" di bottom sheet hasil scan produk (`QRScannerSheet.swift`) yang membuka modal `PrintPreviewSheet` (re-used dari halaman detail produk), serta tambahkan toggle "Sertakan Harga" (`labelIncludePrice`) langsung di dalam modal agar pengguna bisa menyertakan/mengecualikan harga, mengatur jumlah pcs cetak, dan mencetak ke printer thermal Bluetooth. Frontend-only, tanpa backend. Rincian spesifikasi: `doc/versions/v3.93.md`. |
| v3.92 | 2026-11-30 | Frontend | **PLANNED: Intercept Harga Event per Kategori Produk (Scrunchie / Pouch / All).** Pisahkan 1 field penyesuaian harga event menjadi 3 field sesuai kategori produk (`scrunchie`, `pouch`, dan `all` untuk produk non-keduanya) di `EventPriceAdjustmentView`. Semua nilai disimpan di `@AppStorage` lokal, tanpa perubahan backend. Intercept diterapkan di `ProdukListView`, `ProdukDetailView`, dan `TambahPenjualanSheet` (QR scanner + Product Picker) dengan resolusi kategori lewat lookup `Product` by `productId`. Rincian spesifikasi: `doc/versions/v3.92.md`. |
| v3.91 | 2026-11-29 | Frontend | **PLANNED: Fitur Cetak Label Harga (Print Label Harga).** Tab Lainnya → segment baru "Cetak Label" dengan field Nama + Harga (nama atas, harga bawah), QR-code ukuran label termal 33×15mm, opsi jumlah pcs, cetak ke printer thermal Bluetooth (TSPL), serta simpan riwayat cetak ke local device (UserDefaults JSON) untuk dicetak ulang. Tanpa perubahan backend. Rincian spesifikasi: `doc/versions/v3.91.md`. |
| v3.90 | 2026-11-27 | Frontend / Fullstack | **PLANNED: Indikator Progress Item Stok Opname (Sudah vs Belum Dicek)**. Spesifikasi: `doc/versions/v3.90.md`. |
| v3.89 | 2026-11-27 | Fullstack | **PLANNED: Fitur Stok Opname (Physical Inventory Count).** Scan QR untuk hitung stok fisik produk yang letaknya acak, dukung produk baru/terlewat dengan jalur cepat inline, hitung variansi vs stok sistem, reconciliation sebelum kompak, dan tulis penyesuaian ke `stock_ledger` (`reason='adjustment'`) yang append-only. Backend: tabel `stock_opname_session`/`stock_opname_item` + endpoint CRUD sesi & complete. Frontend: layar List/Scanner/Cart/NewProduct/Reconcile/Result, reuse `QRScannerSheet` & `canSave`. Rincian spesifikasi: `doc/versions/v3.89.md`. |
| v3.88 | 2026-11-26 | Frontend | **CHOSEN: Optimasi Tampilan Filter Kategori Produk List.** Tambah chip "All" sebagai opsi yang terlihat & bisa diklik (sebelumnya hanya internal default, tidak ada UI untuk kembali ke "All" setelah memilih Pouch/Scrunchie), serta kompakkan tampilan filter kategori (hapus ouraCard tebal, kurangi padding & spacing, chip font lebih kecil) agar lebih proporsional dan hemat ruang vertikal di `ProdukListView`; perilaku filter server-side `?category=` v3.87 tetap. Rincian spesifikasi: `doc/versions/v3.88.md`. |
| v3.87 | 2026-11-26 | Frontend+Backend | **IMPLEMENTED: Filter Kategori + Jumlah Size per Varian di Produk List.** Tambah filter kategori (pouch / scrunchie / all default) via `ChipSingleSelect` di `ProdukListView` yang berefek ke komponen total (Total Produk, Total Varian, Total Stok, Stok Kosong) dan list produk, serta tampilkan distribusi jumlah size per varian (XS–XXL + Free Size) di atas list. Backend `GET /products?category=` dan `GET /products/stats?category=` baru support filter kategori (kolom `product.category` sudah ada via migration `b5d06862784d`); filter server-side agar pagination tetap normal, tidak perlu load-all client-side. Rincian spesifikasi: `doc/versions/v3.87.md`. |
| v3.86 | 2026-11-25 | Frontend | **CHOSEN: Fix "Tidak Ada Apa-Apa" Saat Simpan Struk PDF di Detil Penjualan.** `shareReceiptPDF()` di `EditPenjualanSheet` (`PenjualanListView.swift`) tidak pernah mempresent `UIActivityViewController` karena resolusi `rootViewController` via `connectedScenes.first?.windows.first?.rootViewController` bisa nil (app baru launch, background, multitasking) → silent failure. Perbaiki dengan resolusi presenting view controller yang lebih robust (cari semua window dari connectedScenes + fallback keyWindow), jalankan di `@MainActor`, sanitisasi nama file `invoiceNo`, dan bungkus seluruh alur dalam do/catch dengan error message informatif. Frontend-only, tanpa backend. Rincian spesifikasi: `doc/versions/v3.86.md`. |
| v3.84 | 2026-11-15 | Frontend | **CHOSEN: Best practice format struk penjualan dengan diskon.** Baris item cetak harga aktual per pcs (`unitPrice`) + subtotal sebelum diskon (`unitPrice × qty`); diskon hanya sebagai baris terpisah di bagian bawah (antara Total Belanja dan Total Bayar). Memperbaiki `ReceiptGenerator.swift` + `ReceiptPDFGenerator.swift` yang sebelumnya menampilkan `effectivePrice` / `lineRevenue` (sudah pasca-diskon) di baris item. Frontend-only, tanpa backend. Rincian spesifikasi: `doc/versions/v3.84.md`. |
| v3.85 | 2026-11-22 | Frontend | **PLANNED: Best Practice Server-Side Search + Pagination untuk Picker Produk.** `TambahPenjualanSheet.ProductPickerSheet` kirim parameter `search` ke backend `GET /product-sizes?search=` dengan debounce 300–400ms, atau `loadSizes()` pakai pagination loop. Hasil search dari server, tidak dari memori lokal 500 size pertama. Backend di `backend/doc/versions/v3.86.md`. Frontend-only, tanpa migrasi. Rincian spesifikasi: `doc/versions/v3.85.md`. |
| v3.83 | 2026-11-08 | Frontend+Backend | **PLANNED: Sinkronkan Total Pendapatan Penjualan vs Laporan Penjualan.** Backend `GET /sales-orders` (`list_sales_orders` di `sales.py`) abaikan `limit=50` saat parameter `from`/`to` (daterange) aktif → gunakan `.all()` agar semua order dalam periode dihitung di frontend. Tanpa daterange, tetap pakai pagination default. Frontend `APIService.getSalesOrders` + `PenjualanListView.totalRevenue` sudah benar, nol edit Swift. Nol migrasi. Rincian spesifikasi: `doc/versions/v3.83.md`. |
| v3.82 | 2026-11-07 | Frontend | **CHOSEN: Opsi A (frontend-only) Fix Tidak Bisa Edit Metode Pembayaran di "Catat Penjualan".** `.onTapGesture` pada content Form di `TambahPenjualanSheet` menangkap tap Picker Pembayaran sehingga layar pilihan pembayaran (Cash/QRIS/Transfer/Marketplace) tidak terbuka. Hapus `.onTapGesture` Form, pertahankan `.scrollDismissesKeyboard(.interactively)` untuk menutup keyboard saat scroll. Tanpa perubahan backend. Rincian spesifikasi: `doc/versions/v3.82.md`. |
| v3.81 | 2026-11-05 | Frontend+Backend | **PLANNED: Pisah API Statistik + Pagination List Produk + Server-Side Search.** Backend tambah `GET /products/stats` (total produk, varian, stok, stok kosong, nilai modal, potensi omset) terpisah dari `GET /products`; `GET /products` support `?search=` server-side. Frontend: statistik dimuat parallel dengan halaman 1 via `getProductStats()` + `getProducts(page:limit:search:)`, tampil instan tanpa menunggu list penuh; list dipaginasi (`loadMoreProducts` pada 5 baris akhir); pencarian via backend `?search=` (hapus `fetchAllProducts` load-all-then-filter). Nol migrasi. Rincian spesifikasi: `doc/versions/v3.81.md`. |
| v3.80 | 2026-11-04 | Frontend | **IMPLEMENTED: Search Produk di Ekspor XLSX Shopee (Mode Pilih Produk) + Perbaikan Keyboard.** Tambah textbox search di `ShopeeBulkUploadSheet` (hanya mode "Pilih Produk Tertentu") untuk mencari produk by name atau SKU (client-side, case-insensitive). Selection persists saat difilter; tombol "Pilih Semua/Kosongkan" hanya mempengaruhi produk terlihat (terfilter); ringkasan tetap hitung total semua produk. **Perbaikan bug:** seluruh konten dibungkus `ScrollView` dengan `.ignoresSafeArea(.keyboard)` + `.scrollDismissesKeyboard(.interactively)` agar list tidak tertutup keyboard; ditambahkan tap gesture untuk menutup keyboard saat tap di luar field. Tidak perlu perubahan backend. Rincian spesifikasi: `doc/versions/v3.80.md`. |
| v3.79 | 2026-11-02 | Frontend | **IMPLEMENTED: Opsi Pilih Produk di Ekspor XLSX Shopee (Halaman Produk).** Tambah mode "Ekspor Semua (scrunchie+pouch)" vs "Pilih Produk Tertentu" di `ShopeeBulkUploadSheet`; mode pilihan menampilkan daftar semua produk non-archived dengan checkbox, tombol unduh nonaktif hingga ≥1 produk terpilih, dan mengirim daftar ID produk ke backend `GET /products/shopee-bulk-upload?product_ids=` agar file Excel hasil unduh sudah difilter. Perlu perubahan backend router produk. Tanpa perubahan database. Rincian spesifikasi: `doc/versions/v3.79.md`. |
| v3.78 | 2026-11-01 | Frontend | **CHOSEN: Opsi A (frontend-only) Fix Server Error Saat Edit Metode Pembayaran (SalesOrder).** Backend `PATCH /sales-orders/{id}` hanya support update `status`, tidak ada dukungan untuk `customer_name` / `payment_method` — frontend mengirim body dengan field yang tidak dikenal causing 422/500 "Server error". Keputusan: nonaktifkan edit pembayaran/nama pelanggan di frontend saat order sudah paid (desain existing "by design, not supported"), alur alternatif batalkan lalu buat order baru. Tanpa perubahan backend. Rincian spesifikasi: `doc/versions/v3.78.md`. |
| v3.77 | 2026-10-29 | Frontend | **IMPLEMENTED: Fix Pull-to-Refresh + Search-Triggered Reload + Stok Varian Tidak Update di ProdukListView.** (1) `.refreshable` dipindah ke `ScrollView` body level (scroll container terluar di dalam `ZStack`) agar gesture tarik-ke-bawah mencapai refresh control. (2) Pencarian nama/SKU via `onChange(of: searchText)` fetch semua halaman backend lalu filter client-side. (3) Rantai `onProductChanged` dari `ProdukSizeDetailView` → `ProdukSizeGroupView` → `ProdukDetailView` → `ProductGroupRow` → `ProdukListView` (`requestReload()`), sehingga edit stok di detail varian otomatis memuat ulang list saat kembali. Tanpa perubahan backend. `xcodebuild` sukses. Rincian: `doc/versions/v3.77.md`. |
| v3.76 | 2026-10-29 | Frontend | **IMPLEMENTED: Fix Pull-to-Refresh Tidak Jalan di ProdukDetailView.** `ProdukDetailView` (`Screens/Produk/ProdukDetailView.swift`) pakai `ScrollView` tanpa modifier `.refreshable` — data hanya muat sekali via `.task` pada appear. Tambah `.refreshable { await loadSizes(); await loadGallery() }` di root `ScrollView`, data lama tidak dikosongkan saat error (pola v3.72), tanpa perubahan backend. `xcodebuild` sukses. Rincian: `doc/versions/v3.76.md`. |
| v3.75 | 2026-10-20 | Fullstack | **PLANNED: Optimasi Pemuatan Katalog Generator QR (Cache-First + Slim + Filter Ringan).** QR Generator baca snapshot `QRCatalogStore` (di-warm ProdukListView) → tampil instan, refresh background 1× `GET /product-sizes/slim` (bukan `/products` + full sizes); toggle/rentang tanggal hanya reload `stock-ledger`; QR image pakai shared `CIContext` + cache; fallback backend lama. Backend (additive, nol migrasi): `product_id` di `ProductSizeScanOut`, `with_total=false`, `Cache-Control`, GZip. Rincian spesifikasi: `doc/versions/v3.75.md`. |
| v3.74 | 2026-10-18 | Frontend | **IMPLEMENTED: Pisah Alur "Tambah Produk Baru" vs "Tambah Stok dari Resep".** FAB tab Produk jadi Menu 2 aksi ("Buat Produk Baru" → `TambahProdukBaruSheet`, "Tambah Stok dari Resep" → `ResepStockPickerSheet`); form produk jadi instan (materials lazy-load saat masuk step resep), list resep dipindah ke layar sendiri dengan state loading/empty/error + retry (menghapus layout shift & N+1 yang tampak flaky). Frontend-only, tanpa backend. Rincian: `doc/versions/v3.74.md`. |
| v3.73 | 2026-10-17 | Frontend | **IMPLEMENTED: Default Harga Jual Varian Scrunchie Saat Edit.** Saat `startEdit()` di `ProdukSizeDetailView`, jika `selling_price` varian nil/0 DAN kategori produk `scrunchie`, field "Harga Jual" auto-isi default per size (XS 10.000 · S 12.000 · M 15.000 · L 18.000 · XL 23.000 · XXL 30.000) agar siap disimpan tanpa input ulang. Kategori di-pass dari `ProdukSizeGroupView` + fallback resolve by SKU. Hardcoded map `ScrunchieDefaultPrice`, frontend-only tanpa backend baru. `xcodebuild` sukses. Rincian: `doc/versions/v3.73.md`. |
| v3.72 | 2026-10-11 | Frontend | **IMPLEMENTED: Fix Pull & Reload Penjualan.** Empty/error state jadi `ScrollView` (spinner pull selalu muncul), `load(silent:)` + `errorMsg` + retry tanpa wipe data lama (`try? ?? []` dihapus), judul `.inline` agar tak menimpa filter, indikator silent-reload + banner error non-blocking. `xcodebuild` sukses. Rincian: `doc/versions/v3.72.md`. |
| v3.71 | 2026-10-11 | Frontend | **IMPLEMENTED: Tap Stok Habis → Detail Varian Ukuran.** Kartu dashboard + row sheet "Stok Habis" tappable → resolve `GET /product-sizes/{id}` → push `ProdukSizeDetailView` di stack Beranda (sheet dismiss dulu + delay 300ms). Guard double-tap, spinner per-item, banner error non-blocking. Tanpa backend. `xcodebuild` sukses. Rincian: `doc/versions/v3.71.md`. |
| v3.70 | 2026-10-11 | Frontend | **IMPLEMENTED: Instant Dashboard (Cache-First + Habis Saja + Smart Reload).** Cache `DashboardSummary` tampil instan + revalidasi background, stok dashboard hanya qty==0 max 5 + sheet Lihat Semua, pull-to-refresh + auto-reload stale >60s + sentinel scroll-bawah debounced. Opsi B backend-slim sebagai PENDING. Rincian: `doc/versions/v3.70.md`. |
| v3.69 | 2026-10-10 | Fullstack | **IMPLEMENTED: Slim Scan-Resolve + QR v2 Embedded.** Backend: `GET /product-sizes/scan-resolve?ids=` (2 query, envelope `{items,missing_ids}`) + `GET /product-sizes/slim`, nol migrasi, menunggu `fastapi deploy`. Frontend: `revalidateSmart` batch-dulu-fallback-N×, preload slim-dulu, payload label `oura2` via toggle Sertakan Harga, badge "dari label", `Release.xcconfig` → fastapicloud. Rincian: `doc/versions/v3.69.md`. |
| v3.68 | 2026-10-08 | Frontend | **IMPLEMENTED: Instant Scan Cache untuk Catat Penjualan QR.** `QRProductCache` baru (preload `GET /product-sizes?limit=500`, lookup lokal, parser `oura:`/`oura2:`); `QRScannerSheet` cache-first (kamera tetap aktif di cart mode) + revalidasi background + verifikasi stok pra-checkout; `xcodebuild` sukses. Rincian spesifikasi: `doc/versions/v3.68.md`. |
| v3.67 | 2026-10-05 | Frontend | **IMPLEMENTED: Fix List Produk Macet di 40 + Cover List Mati.** `loadMoreProducts` fetch-bulk-dulu-baru-append atomik (trigger last-row tak lagi termakan `isLoadingMore`); `Product.coverImageURL` `let`→`var` (Swift skip `let`-with-default saat decode); trigger prefetch 5 baris terakhir; `defer` reset `isLoadingMore`. Rincian spesifikasi: `doc/versions/v3.67.md`. |
| v3.66 | 2026-10-06 | Frontend | **IMPLEMENTED: Bunuh Burst Paralel Tab Produk (40 Request → 2).** Bulk sequential + cover dari list; `xcodebuild` sukses. Rincian spesifikasi: `doc/versions/v3.66.md`. |
| v3.65 | 2026-10-04 | Frontend | **IMPLEMENTED: Search by SKU di Picker Catat Penjualan + Tampil SKU.** Filter `ProductPickerSheet` tambah `productSku` (partial, case-insensitive, nama tetap jalan); header grup jadi `NAMA • SKU`; grup key by SKU; frontend-only tanpa backend. Rincian spesifikasi: `doc/versions/v3.65.md`. |
| v3.64 | 2026-10-04 | Frontend | **IMPLEMENTED: Opsi Diskon × Qty Global di Pengaturan (Default Flat, Local Device).** Setting global `discountMultiplyByQty` (AppStorage, default false) di section Pengaturan Penjualan; caption `× qty` di field Diskon saat ON; berlaku di TambahPenjualanSheet + ScanToSellSheet; konversi flat→per-pcs (`discount/qty`) saat kirim agar backend tetap benar. Supersede v3.63 (toggle per-item dibatalkan). Rincian spesifikasi: `doc/versions/v3.64.md`. |
| v3.62 | 2026-10-01 | Fullstack | **IMPLEMENTED: Galeri Utama Produk + Foto Wakil Per-Size ala Shopee.** Tabel baru `product_image` (cover + max 9), wakil tunggal per-size (`is_shopee_selected`), isi kolom gambar template existing tanpa ubah struktur (baris 1 penuh, baris 2+ cover+image_1 = wakil size), sort XS→XXL, endpoint JSON `shopee-payload`. Rincian spesifikasi: `doc/versions/v3.62.md`. |
| v3.61 | 2026-09-26 | Frontend | **IMPLEMENTED: Sertakan Harga di Label QR (Toggle + Posisi di Atas Size).** Menambahkan opsi "Sertakan Harga" (radio Ya/Tidak) di Generator QR dan di Pengaturan Printer Thermal (tersinkron via AppStorage), mencetak harga di atas caption size pada label thermal 33×15mm & PDF A4. Rincian spesifikasi: `doc/versions/v3.61.md`. |
| v3.60 | 2026-09-19 | Frontend | **PLANNED: Total Nilai Stok di Halaman Produk (Nilai Modal + Potensi Omset).** Menambahkan banner full-width di bawah 3 card ringkasan ProdukListView yang menampilkan Nilai Modal (stok × HPP efektif, fallback harga jual) dan Potensi Omset (stok × harga jual), menghormati search & filter tanggal, frontend-only tanpa perubahan backend. Rincian spesifikasi: `doc/versions/v3.60.md`. |
| v3.59 | 2026-09-16 | Frontend | **IMPLEMENTED: Fitur Cetak Resi Penjualan (Thermal Bluetooth & PDF).** Menambahkan opsi cetak struk otomatis setelah simpan penjualan dan tombol cetak/simpan PDF di halaman detail penjualan, mendukung printer thermal Bluetooth (TSPL) dan kertas 57mm, dilengkapi QR code sosmed. Rincian spesifikasi: `doc/versions/v3.59.md`. |
| v3.58 | 2026-09-15 | Fullstack | **SPECIFIED: Intercept Harga Event (Temporary Price Adjustment).** Menambahkan fungsionalitas untuk menyesuaikan harga jual produk secara sementara untuk event tertentu melalui pengaturan, yang akan mempengaruhi tampilan harga di daftar produk dan harga yang tersimpan saat pencatatan penjualan. Rincian spesifikasi: `doc/versions/v3.58.md`. |
| v3.57 | 2026-09-14 | Fullstack | **PLANNED: Perbaikan JSON Decoding Error Saat Load Resep.** Memperbaiki kesalahan decoding `typeMismatch expected Array<Any> at []` dengan mengarahkan pemanggilan internal `/products` ke helper `getProducts()` yang menangani objek paginasi dengan benar. Rincian spesifikasi: `doc/versions/v3.57.md`. |
| v3.56 | 2026-09-14 | Fullstack | **PLANNED: Perbaikan Performa Load Data Produk.** Mengimplementasikan pagination (lazy loading) di ProdukListView untuk endpoint produk dan ukuran, serta mengoptimasi performa backend dan ukuran payload data. Rincian spesifikasi: `doc/versions/v3.56.md`. |
| v3.54 | 2026-09-13 | Frontend | **PLANNED: Summary Penjualan (Total Omset, Total Pcs, Total Transaksi) & Flag Dibatalkan.** Menambahkan 3 card ringkasan di bawah DateRange field pada PenjualanListView untuk menampilkan Total Pendapatan, Total Pcs Terjual, dan Total Transaksi. Transaksi berstatus `cancelled` diabaikan dari perhitungan statistik namun tetap muncul di daftar penjualan dengan visual flag "Dibatalkan" yang jelas. Rincian spesifikasi: `doc/versions/v3.54.md`. |
| v3.53 | 2026-09-13 | Frontend | **IN_PROGRESS: Export JSON Laporan Penjualan untuk Analisa AI.** Menambahkan tombol "Export JSON untuk AI" di SalesReportDetailView yang men-compose data dari 3 endpoint existing (sales-orders, reports/sales, reports/sales-by-product) menjadi satu file JSON self-contained berisi export_info, summary agregat (revenue/COGS/profit/breakdown per payment method/daily trend/top products), dan seluruh raw orders dengan detail item (HPP, margin, diskon). Client-side composition, zero backend changes. Rincian spesifikasi: `doc/versions/v3.53.md`. |
| v3.52 | 2026-09-12 | Frontend | **PLANNED: Direct TSPL Thermal Label Printing.** Implementasi pencetakan label QR Code secara langsung ke printer thermal roll via CoreBluetooth menggunakan perintah TSPL, dengan dimensi label 33x15mm dan gap 2mm yang dapat dikonfigurasi. Rincian spesifikasi: `doc/versions/v3.52.md`. |
| v3.51 | 2026-09-07 | Fullstack | **REFINED/PLANNED: Shopee Bulk Upload Excel Generator.** Redesain alur ekspor menggunakan mekanisme duplikasi file master template resmi Shopee (`Shopee_mass_upload_2026-09-07_basic_template.xlsx`) dan menyunting mulai baris 7 di sheet 'Template' agar lolos verifikasi parser internal Shopee Seller Centre. Rincian spesifikasi: `doc/versions/v3.51.md`. |
| v3.50 | 2026-09-05 | Fullstack | **PLANNED: Multi-Image Upload ke GCS per Ukuran.** Menyusun rencana arsitektur FastAPI Proxy secure upload ke Google Cloud Storage, skema tabel `product_size_image` (1-to-many), mekanisme kompresi biner dinamis client-side di bawah 1.8 MB (JPEG), dan integrasi PhotosPicker di ProdukSizeDetailView. Rincian spesifikasi: `doc/versions/v3.50.md`. |
| v3.49 | 2026-09-04 | Fullstack | **IMPLEMENTED: Integrasi Native Google Sign-In SDK.** Merombak metode login Google SSO dari ASWebAuthenticationSession dengan menggunakan Google Sign-In SDK resmi untuk iOS secara native, mengaktifkan flow otentikasi aman melalui GIDSignIn, dan menyalurkan openURL callback langsung ke SDK. Rincian spesifikasi: `doc/versions/v3.49.md`. |
| v3.48 | 2026-09-03 | Fullstack | **IMPLEMENTED: Integrasi Login Google SSO.** Mengintegrasikan login Google Single Sign-In (SSO) secara native dengan memuat Google Client ID dari Info.plist secara dinamis, mengonfigurasi Reversed Client ID sebagai skema URL kustom, mengarahkan callback Google langsung kembali ke aplikasi tanpa static web intermediary, dan menambahkan unit pengujian verifikasi konfigurasi. Rincian spesifikasi: `doc/versions/v3.48.md`. |
| v3.47 | 2026-08-31 | SDET | **IMPLEMENTED: Otomatisasi API Integration & Network Contract Test.** Mengimplementasikan skrip pengujian integrasi live (`APIIntegrationTests.swift`) yang memvalidasi kontrak API live backend (`https://ourastudiobackendseoul-763614853578.asia-northeast3.run.app/api/v1`) untuk model data `Material` dan `ProductSize`. Rincian spesifikasi: `doc/versions/v3.47.md`. |
| v3.46 | 2026-08-30 | Frontend | **IMPLEMENTED: Expand List Item Penjualan di Daftar Penjualan.** Menambahkan opsi expand down (akordeon) di baris daftar penjualan untuk menampilkan rincian item produk yang dibeli secara kompak (nama produk, ukuran, qty, harga, diskon, subtotal) dengan indentasi estetik, sementara seluruh area baris tetap dapat diklik untuk membuka detail transaksi lengkap. Rincian spesifikasi: `doc/versions/v3.46.md`. |

> **Note:** Untuk melihat daftar histori revisi v1.0 s.d v3.44 secara lengkap, silakan merujuk ke folder `doc/versions/`.

---

## 0. Tech Stack (confirmed)

- **Frontend:** Native iOS — Swift + SwiftUI, standard Xcode project.
- **Sync model:** **Multi-device sync required** — this is not a single-device/local-only app.
- **Backend:** Python + **FastAPI** (with **SQLAlchemy** ORM, **Alembic** migrations, **Pydantic** validation).
- **Database: Supabase** (PostgreSQL compatible, connected via connection string `SUPABASE_DB_URL`).
- **Auth:** **Google Sign-In (OAuth 2.0)** on the iOS client, JWT bearer tokens on every backend endpoint. No self-registration or password storage on our server. Verified emails must match `AUTHORIZED_OWNER_EMAIL`.

---

## 1. Core Concepts (read this before designing/building anything)

### 1.1 Entities and their relationship

```
Material (kain, benang, hardware)
   └─ bought as MaterialPurchase (batch, has cost, width, length)
        └─ consumed via PatternSpec (recipe: how much material a SKU+size+material-type needs)
             └─ realized in CuttingLayout (optimizer output: how a specific purchase gets cut)
                  └─ becomes ProductionBatch (actual units produced, actual HPP)
                       └─ added to StockLedger (finished goods stock)
                            └─ sold via SalesOrder (deducts stock, records margin)
```

### 1.2 Why HPP isn't a fixed number per SKU

Fabric consumption depends on **(SKU, size, fabric type)** — satin and waffle need different cut dimensions for the same finished size because of stretch behavior. So `PatternSpec` is keyed by all three, not just SKU+size.

Fabric cost per piece depends on **how the cutting layout nests on the specific fabric roll/piece width** — not on cm² alone. Two patterns with the same area can have very different cost-per-piece depending on how well they tile against the fabric's width. So HPP for fabric is computed **per purchase batch + per layout**, not as a flat rate.

### 1.3 Cost classification (drives how precisely each is tracked)

| Class | Examples | Tracking method |
|---|---|---|
| `direct_precise` | Fabric, hardware (clips, rings) | Tracked per unit via PatternSpec + CuttingLayout |
| `direct_pooled` | Thread, needles, glue | NOT tracked per color/unit. Pooled cost ÷ estimated yield = flat rate per finished unit |
| `labor` | Maker's time | Rate/minute × estimated minutes per size (from PatternSpec) |
| `overhead` | Packaging, electricity, platform fees | Flat rate per unit or % of price |

### 1.4 HPP formula per unit

```
HPP(sku, size) =
    fabric_cost_per_piece(from CuttingLayout of the batch used)
  + pooled_material_rate (thread etc., flat rate, updated periodically)
  + hardware_cost (direct, from PatternSpec qty × Material unit cost)
  + labor_minutes(sku,size) × labor_rate_per_minute
  + overhead_per_unit
```

### 1.5 Cutting optimizer (nesting problem)

Given: a fabric purchase's dimensions (width × length), and a set of candidate PatternSpecs.
Goal: compute one or more candidate **CuttingLayouts** — combinations of {size, qty, orientation} — and their resulting waste % and cost-per-piece.
Approach: **two-phase shelf-packing heuristic** — runs as a pure function server-side or on-device; no ML needed. Produces three output strategies (minWaste, maxQty, maxProfit) in a single pass.

**Phase 1 — per-candidate pre-computation:**
For each candidate PatternSpec × MaterialPurchase pair, compute both orientations:
- Normal: `cols = floor(rollWidth / cutWidth)`, `rowHeight = cutLength`
- Rotated *(if rotation allowed)*: `cols = floor(rollWidth / cutLength)`, `rowHeight = cutWidth`
- Primary orientation = whichever yields more total pieces on the full roll (`cols × rows`)
- Alternative = the other orientation (stored for Phase 2 fallback)
- `minRows = ceil(minQty / primaryCols)` — rows needed to satisfy `minQty` using the primary orientation
- **`bestMinLen` = `min(normalMinRows × cutLength, rotMinRows × cutWidth)`** — the minimum roll length needed to satisfy `minQty` using *whichever orientation is more compact*.

**Phase 2 — sequential greedy allocation (run separately for each output strategy):**
For each candidate in submission order:
1. `futureMinLength = sum(bestMinLen for all not-yet-processed candidates)`
2. `available = max(0, remainingLength − futureMinLength)`
3. Try primary orientation: `maxRows = floor(available / primaryRowHeight)`
4. **If `maxRows = 0` and alt orientation exists** → try alt: `maxRows = floor(available / altRowHeight)`. If it fits, switch to alt for this candidate (use altCols, altRowHeight for the rest of the calculation).
5. If `maxRows = 0` in both orientations → skip (can't fit even 1 row).
6. `finalRows = minRows + extraRows`
   - minWaste / maxQty: `extraRows = maxRows − minRows` (use all available space)
   - maxProfit: `extraRows = floor((maxRows − minRows) × 0.9)` (hold back ~10% to preserve fabric value)
7. Emit item: `qty = usedCols × finalRows`, `fabricLengthUsedCm = finalRows × usedRowHeight`, `costPerPiece = (totalPurchaseCost / rollLength) × usedRowHeight / usedCols`
8. `remainingLength -= fabricLengthUsedCm`

**Critical: why `bestMinLen` ≠ `primaryMinRows × primaryRowHeight`**
If a candidate's primary orientation has a large rowHeight (e.g. cutLength ≈ full roll length), using `primaryMinRows × primaryRowHeight` as the reservation amount would reserve nearly 100% of the roll for that candidate's future minimum — starving every candidate processed before it. `bestMinLen` uses the more compact orientation's rowHeight, which may be much smaller.

**Why the orientation fallback matters (worked example):**
Roll 200cm wide × 100cm long. M piece: cutLength=100, cutWidth=22 (rotation allowed). L piece: cutLength=120, cutWidth=25.
- M primary=normal (9 pcs on full roll, rowH=100), alt=rotated (8 pcs, rowH=22), `bestMinLen=22`
- L primary=rotated (4 pcs, rowH=25 — normal doesn't fit: 120>100), `bestMinLen=25`
- Processing M: reserve 25cm for L → `available=75cm` → primary (rowH=100): `floor(75/100)=0` → **fallback to alt (rowH=22): `floor(75/22)=3 rows` → 6 pcs, uses 66cm**
- Processing L: remaining=34cm → primary (rowH=25): `floor(34/25)=1 row` → 1 pcs
- Result: **M=6, L=1** (both min=1 constraints satisfied, waste=9cm). Without the fallback: M=0, L=4 (M's minimum silently violated).

This runs server-side (or on-device) as a pure function.
**Important:** the optimizer's output is a **suggestion**. The actual cut always gets user-confirmed/edited after physical cutting (fabric defects, human error), and that confirmed data — not the suggestion — is what the final HPP and stock entry are based on.

### 1.6 Pricing formula (for the "price advisor" feature)

```
selling_price = HPP ÷ (1 − target_margin − marketplace_fee_pct − promo_allocation_pct)
```

Margin vs markup:
- Margin = (price − HPP) / price
- Markup = (price − HPP) / HPP
