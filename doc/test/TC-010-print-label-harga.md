# Test Case: TC-010 - Cetak Label Harga (Print Label Harga)

## 1. Objective & Scope
*   **Goal:** Memverifikasi fitur cetak label harga free-form di tab Lainnya: input nama + harga (nama atas, harga bawah), QR-code ukuran label, opsi jumlah pcs, cetak ke printer thermal, serta simpan & reuse riwayat cetak di local device.
*   **Target Module:** Frontend iOS — `Screens/Lainnya/PrintLabelHargaView.swift`, `Services/TSPLPrinterService.swift` (printPriceLabel), `Core/PrintLabelHistoryStore.swift`.
*   **Test Type:** Sanity UI Test + Local Storage Verification (Frontend-only, tanpa backend).

## 2. Pre-requisites & Setup (State Injection)
*   App sudah login (JWT valid di Keychain), berada di `MainTabView` tab `Lainnya`.
*   Printer thermal Bluetooth boleh dalam keadaan terhubung atau terputus (uji kedua skenario).
*   `PrintLabelHistoryStore` kosong (clear UserDefaults key `"printLabelHistory"` sebelum uji).

## 3. Step-by-Step Execution Flow

### TC-010.1: Buka layar Cetak Label Harga
1.  Buka tab **Lainnya** di bottom navigation.
2.  Tap segment picker → pilih **"Cetak Label"**.
3.  **Verify UI Transitions:** Layar `PrintLabelHargaView` terbuka, judul nav "Cetak Label Harga", menampilkan section Input Label, Preview Label, Koneksi Printer, Aksi Cetak, Riwayat Cetak Label.
4.  **Assertion:** Tidak crash. Form nama kosong, harga kosong, qty = 1, tombol Cetak disabled.

### TC-010.2: Input & validasi form
1.  Kosongkan nama & harga → tombol Cetak tetap disabled.
2.  Isi nama = "scrunchie xl", harga = 14000 → tombol Cetak enabled **hanya jika** printer terhubung; jika printer belum terhubung, tombol Cetak tetap disabled dan peringatan printer ditampilkan.
3.  Isi harga = 0 atau negatif → tombol Cetak disabled (validasi harga > 0).
4.  Ubah qty pcs = 5 via stepper → label berubah menjadi "Jumlah pcs: 5".
5.  **Assertion:** Semua validasi berjalan sesuai `canPrint` di spesifikasi v3.91.

### TC-010.3: Preview label (nama atas, harga bawah, QR kiri)
1.  Dengan nama "scrunchie xl" dan harga 14000, lihat kartu preview.
2.  **Verify UI Transitions:** QR code image ditampilkan di sisi kiri kartu.
3.  **Assertion:** Di sisi kanan QR, baris pertama menampilkan nama **"scrunchie xl"** (bold, di atas), baris kedua menampilkan harga **"Rp 14.000"** (bold, di bawah nama). Urutan: nama di atas, harga di bawah.

### TC-010.4: Cetak label ke printer thermal
1.  Pastikan printer Bluetooth terhubung (`connectedPeripheral != nil`).
2.  Isi nama "scrunchie xl", harga 14000, qty 3.
3.  Tap tombol **"Cetak 3 Label"**.
4.  **Verify UI Transitions:** `connectionStatus` berubah menjadi "Printing…" → "Print command sent". Tombol Cetak tidak crash.
5.  **Assertion:** `tsplPrinterService.printPriceLabel` dipesan dengan `quantity: 3`; TSPL mengandung `SIZE`, `GAP`, `QRCODE` (data berisi `nama|harga`), TEXT nama di atas, TEXT harga di bawah, `PRINT 3,1`.

### TC-010.5: Simpan riwayat cetak ke local device
1.  Setelah cetak berhasil, buka section **Riwayat Cetak Label**.
2.  **Assertion:** Muncul 1 item riwayat: nama "scrunchie xl", harga "Rp 14.000", qty "3 pcs", tanggal terformat (dd MMM yyyy, HH:mm).
3.  Tutup dan buka kembali aplikasi (atau pindah tab lalu kembali) → riwayat tetap tersimpan (persist via UserDefaults).
4.  **Assertion:** Data riwayat tetap ada setelah restart (local device storage works).

### TC-010.6: Reuse riwayat (cetak ulang)
1.  Tap row riwayat "scrunchie xl" / "Rp 14.000".
2.  **Verify UI Transitions:** Form diisi ulang otomatis (nama = "scrunchie xl", harga = 14000, qty = 3), layar scroll ke atas ke section input.
3.  **Assertion:** Pengguna dapat langsung tap "Cetak" untuk mencetak ulang tanpa menikgetik ulang.

### TC-010.7: Hapus riwayat
1.  Swipe-delete pada satu row riwayat → item hilang dari list.
2.  Tap tombol "Hapus Semua Riwayat" → konfirmasi → list riwayat kosong.
3.  **Assertion:** `PrintLabelHistoryStore.items` kosong setelah hapus semua.

### TC-010.8: Batasan riwayat (max 50 item)
1.  Simpan >50 riwayat cetak (simulasi).
2.  **Assertion:** Item terlama otomatis terhapus agar total ≤ 50 (maxItems batasan store).

## 4. Assertion & Verification Criteria (Definitive Checks)
*   **Local Storage Asserts:** Key `"printLabelHistory"` di UserDefaults tersimpan sebagai JSON array of `PrintLabelHistoryItem`; persist across app launch; max 50 items.
*   **UI / State Asserts:** Tombol Cetak disabled saat nama kosong, harga ≤ 0, qty < 1, atau printer belum terhubung. Preview selalu menunjukkan nama di atas dan harga di bawah.
*   **Printer / TSPL Asserts:** `printPriceLabel` menghasilkan TSPL dengan QR kiri + nama (baris 1) + harga (baris 2) kanan QR; `PRINT <qty>,1`; tidak crash bila printer terputus (hanya update connectionStatus + errorMsg).
*   **Reuse Asserts:** Tap row riwayat mengisi ulang form secara benar (nama, harga, qty).
