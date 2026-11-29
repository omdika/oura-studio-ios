import SwiftUI
import CoreImage.CIFilterBuiltins

/// Layar Cetak Label Harga (free-form) di tab Lainnya → segment "Cetak Label".
/// Label cetak berukuran termal (33×15mm default): QR Code kiri, Nama di atas, Harga di bawah.
/// Riwayat cetak disimpan lokal (UserDefaults JSON) agar bisa digunakan kembali.
struct PrintLabelHargaView: View {
    @EnvironmentObject private var tsplPrinterService: TSPLPrinterService

    @AppStorage("labelWidth") private var labelWidth: Double = 33.0
    @AppStorage("labelHeight") private var labelHeight: Double = 15.0
    @AppStorage("labelGap") private var labelGap: Double = 2.0

    @StateObject private var historyStore: PrintLabelHistoryStore = .shared
    @State private var showClearAlert = false

    // Form input
    @State private var nama: String = ""
    @State private var harga: Double? = nil
    @State private var qty: Int = 1
    @State private var errorMsg: String?

    var body: some View {
        Form {
            // MARK: Section Input Label
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Nama Label")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(OuraTheme.Colors.textSecondary)
                        TextField("contoh: scrunchie xl", text: $nama)
                            .font(.system(size: 15))
                            .foregroundStyle(OuraTheme.Colors.textPrimary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 11)
                            .background(OuraTheme.Colors.surfaceSheet)
                            .clipShape(RoundedRectangle(cornerRadius: OuraTheme.Radius.medium))
                            .overlay(
                                RoundedRectangle(cornerRadius: OuraTheme.Radius.medium)
                                    .stroke(OuraTheme.Colors.border, lineWidth: 1)
                            )
                    }

                    CurrencyInputField(label: "Harga", value: $harga)

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Jumlah Pcs")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(OuraTheme.Colors.textSecondary)
                            Spacer()
                            Text("\(qty) pcs")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(OuraTheme.Colors.accent)
                        }
                        Stepper("", value: $qty, in: 1...100)
                            .labelsHidden()
                    }
                }
            } header: {
                OuraSectionHeader(title: "Input Label")
            }

            // MARK: Section Preview Label
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        // Kiri: QR Code
                        if let img = makeQRImage() {
                            Image(uiImage: img)
                                .interpolation(.none)
                                .resizable()
                                .frame(width: 52, height: 52)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                        } else {
                            RoundedRectangle(cornerRadius: 6)
                                .fill(Color.gray.opacity(0.1))
                                .frame(width: 52, height: 52)
                                .overlay(Image(systemName: "qrcode").foregroundColor(.gray).font(.system(size: 18)))
                        }

                        // Kanan: Nama di atas, Harga di bawah
                        VStack(alignment: .leading, spacing: 4) {
                            Text(nama.isEmpty ? "-" : nama)
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(OuraTheme.Colors.textPrimary)
                                .lineLimit(2)
                            Text("Rp \(TSPLPrinterService.formatRupiah(harga ?? 0))")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(OuraTheme.Colors.accent)
                                .lineLimit(1)
                        }
                        Spacer()
                    }
                    .padding(10)
                    .background(OuraTheme.Colors.surfaceSheet)
                    .cornerRadius(8)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(OuraTheme.Colors.border, lineWidth: 1)
                    )

                    Text("Pratinjau cetak label termal (QR-code size). Nama tampil di atas, harga di bawah.")
                        .font(.system(size: 11))
                        .foregroundStyle(OuraTheme.Colors.textTertiary)
                }
            } header: {
                OuraSectionHeader(title: "Preview Label (33×15mm)")
            }

            // MARK: Section Koneksi Printer
            Section {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(tsplPrinterService.connectedPeripheral?.name ?? "Tidak Terhubung")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(tsplPrinterService.connectedPeripheral != nil ? OuraTheme.Colors.greenAccent : OuraTheme.Colors.textTertiary)
                        Text(tsplPrinterService.connectionStatus)
                            .font(.system(size: 12))
                            .foregroundStyle(.gray)
                    }
                    Spacer()
                    Button {
                        showPrinterSelection = true
                    } label: {
                        Text(tsplPrinterService.connectedPeripheral != nil ? "Ubah Printer" : "Pilih Printer")
                            .font(.system(size: 13, weight: .semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(OuraTheme.Colors.accentLight)
                            .foregroundColor(OuraTheme.Colors.accent)
                            .cornerRadius(6)
                    }
                    .buttonStyle(.plain)
                }

                if tsplPrinterService.connectedPeripheral == nil {
                    Text("Hubungkan printer thermal terlebih dahulu agar tombol Cetak aktif.")
                        .font(.system(size: 11))
                        .foregroundStyle(OuraTheme.Colors.warningText)
                }
            } header: {
                OuraSectionHeader(title: "Koneksi Printer Bluetooth")
            }

            // MARK: Section Aksi Cetak
            Section {
                HStack {
                    Spacer()
                    OuraPrimaryButton(
                        title: "Cetak \(qty) Label",
                        action: printLabels
                    )
                    .disabled(!canPrint)
                    Spacer()
                }

                if let err = errorMsg {
                    Text(err)
                        .font(.system(size: 13))
                        .foregroundStyle(OuraTheme.Colors.dangerText)
                        .frame(maxWidth: .infinity, alignment: .center)
                }
            }

            // MARK: Section Riwayat Cetak
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Riwayat Cetak Label (\(historyStore.items.count))")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(OuraTheme.Colors.textSecondary)
                        Spacer()
                    }

                    if historyStore.items.isEmpty {
                        Text("Belum ada riwayat cetak. Cetak label untuk menyimpan riwayat di local device.")
                            .font(.system(size: 13))
                            .foregroundStyle(OuraTheme.Colors.textTertiary)
                    } else {
                        ForEach(historyStore.items, id: \.id) { item in
                            Button {
                                reuseItem(item)
                            } label: {
                                HStack(spacing: 10) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.nama)
                                            .font(.system(size: 14, weight: .medium))
                                            .foregroundStyle(OuraTheme.Colors.textPrimary)
                                            .lineLimit(1)
                                        Text("Rp \(TSPLPrinterService.formatRupiah(item.harga))  ·  \(item.qty) pcs  ·  \(formatTanggal(item.tanggal))")
                                            .font(.system(size: 12))
                                            .foregroundStyle(OuraTheme.Colors.textSecondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(OuraTheme.Colors.textTertiary)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .padding(.vertical, 2)
                        }
                        .onDelete(perform: historyStore.remove)

                        Button {
                            showClearAlert = true
                        } label: {
                            Text("Hapus Semua Riwayat")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(OuraTheme.Colors.dangerText)
                                .frame(maxWidth: .infinity, alignment: .center)
                        }
                    }
                }
                .listRowInsets(EdgeInsets.zero)
            } header: {
                OuraSectionHeader(title: "Riwayat Cetak Label")
            }
        }
        .alert("Hapus semua riwayat cetak?", isPresented: $showClearAlert) {
            Button("Hapus Semua", role: .destructive) { historyStore.removeAll() }
            Button("Batal", role: .cancel) {}
        } message: {
            Text("Riwayat cetak label yang dihapus tidak dapat dikembalikan.")
        }
        .sheet(isPresented: $showPrinterSelection) {
            PrinterSelectionView()
                .environmentObject(tsplPrinterService)
        }
    }

    @State private var showPrinterSelection = false

    /// Validasi sebelum cetak boleh dilakukan.
    private var canPrint: Bool {
        !nama.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        && (harga ?? 0) > 0
        && qty >= 1
        && tsplPrinterService.connectedPeripheral != nil
        && tsplPrinterService.writableCharacteristic != nil
    }

    /// Jalankan cetak + simpan riwayat ke local device.
    private func printLabels() {
        errorMsg = nil
        guard !nama.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorMsg = "Nama label belum diisi."
            return
        }
        guard let harga = harga, harga > 0 else {
            errorMsg = "Harga harus lebih besar dari 0."
            return
        }
        guard tsplPrinterService.connectedPeripheral != nil, tsplPrinterService.writableCharacteristic != nil else {
            errorMsg = "Printer Bluetooth belum terhubung."
            return
        }

        tsplPrinterService.printPriceLabel(
            nama: nama.trimmingCharacters(in: .whitespacesAndNewlines),
            harga: harga,
            width: labelWidth,
            height: labelHeight,
            gap: labelGap,
            quantity: qty
        )

        let item = PrintLabelHistoryItem(
            id: UUID(),
            nama: nama.trimmingCharacters(in: .whitespacesAndNewlines),
            harga: harga,
            qty: qty,
            tanggal: Date()
        )
        historyStore.add(item)
    }

    /// Isi ulang form dari satu riwayat agar dapat dicetak kembali.
    private func reuseItem(_ item: PrintLabelHistoryItem) {
        nama = item.nama
        harga = item.harga
        qty = item.qty
        errorMsg = nil
    }

    private func formatTanggal(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "id_ID")
        f.dateStyle = .medium
        f.timeStyle = .short
        return f.string(from: date)
    }

    private func makeQRImage() -> UIImage? {
        let namaClean = TSPLPrinterService.sanitizeForTSPL(nama)
        guard !namaClean.isEmpty else { return nil }
        let hargaInt = Int(harga ?? 0)
        let qrData = "\(namaClean)|\(hargaInt)"

        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(qrData.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        guard let cgImg = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgImg)
    }
}
