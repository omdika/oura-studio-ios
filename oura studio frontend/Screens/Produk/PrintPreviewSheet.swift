import SwiftUI
import CoreBluetooth
import CoreImage.CIFilterBuiltins

struct PrintPreviewSheet: View {
    @Environment(\.dismiss) var dismiss
    @EnvironmentObject var tsplPrinterService: TSPLPrinterService

    let productName: String
    let sizes: [ProductSizeDetail]

    @AppStorage("labelWidth") private var labelWidth: Double = 33.0
    @AppStorage("labelHeight") private var labelHeight: Double = 15.0
    @AppStorage("labelGap") private var labelGap: Double = 2.0
    @AppStorage("printerName") private var printerName: String = ""
    @AppStorage("labelIncludePrice") private var labelIncludePrice: Bool = false

    // Intercept harga event (logika sama dengan ProdukDetailView / ProdukListView / TambahPenjualanSheet,
    // tidak ada logic baru). Satu sumber kebenaran di UserDefaults via @AppStorage kunci yang sama.
    @AppStorage("eventPriceAdjustmentActive") private var isEventActive: Bool = false
    @AppStorage("eventPriceAdjustmentScrunchie") private var eventAdjustmentScrunchie: Double = 0.0
    @AppStorage("eventPriceAdjustmentPouch") private var eventAdjustmentPouch: Double = 0.0
    @AppStorage("eventPriceAdjustmentAll") private var eventAdjustmentAll: Double = 0.0

    /// Penyesuaian harga event untuk suatu ukuran (logic yang sudah ada di EventPriceAdjustmentHelper).
    /// Digunakan baik oleh printLabels (harga yang dicetak) maupun ThermalLabelPreviewCard (preview on-screen).
    private func eventAdjustment(for size: ProductSizeDetail) -> Double {
        EventPriceAdjustmentHelper.adjustment(
            forCategory: size.productCategory,
            sizeLabel: size.sizeLabel,
            isActive: isEventActive,
            scrunchie: eventAdjustmentScrunchie,
            pouch: eventAdjustmentPouch,
            all: eventAdjustmentAll)
    }

    @State private var selectedSizeId: UUID?
    @State private var quantity: Int = 1
    @State private var errorMsg: String?
    @State private var isShowingPrinterSelection = false

    private var selectedSize: ProductSizeDetail? {
        sizes.first(where: { $0.id == selectedSizeId })
    }

    init(productName: String, sizes: [ProductSizeDetail]) {
        self.productName = productName
        self.sizes = sizes.filter { !$0.isArchived }
        let activeSizes = sizes.filter { !$0.isArchived }
        self._selectedSizeId = State(initialValue: activeSizes.first?.id)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(header: Text("Preview Label (33x15mm)")) {
                    if let size = selectedSize {
                        ThermalLabelPreviewCard(size: size, qrImage: makeQRImage(for: size))
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 4)
                    } else {
                        Text("Silakan pilih varian ukuran terlebih dahulu.")
                            .font(.system(size: 13))
                            .foregroundColor(.gray)
                    }
                }
                
                Section(header: Text("Pilih Ukuran & Varian")) {
                    Picker("Varian", selection: $selectedSizeId) {
                        Text("Pilih varian...").tag(nil as UUID?)
                        ForEach(sizes) { size in
                            Text(size.displayLabel).tag(size.id as UUID?)
                        }
                    }
                    .pickerStyle(.menu)
                }

                Section(header: Text("Koneksi Printer Bluetooth")) {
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
                            isShowingPrinterSelection = true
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
                        Text("Silakan hubungkan printer thermal Anda terlebih dahulu untuk mencetak.")
                            .font(.system(size: 11))
                            .foregroundStyle(OuraTheme.Colors.warningText)
                    }
                }

                Section(header: Text("Konfigurasi Label (Pengaturan)")) {
                    Toggle("Sertakan Harga", isOn: $labelIncludePrice)
                        .tint(OuraTheme.Colors.accent)
                    HStack {
                        Text("Lebar Label").foregroundStyle(.gray)
                        Spacer()
                        Text("\(labelWidth, specifier: "%.1f") mm")
                    }
                    HStack {
                        Text("Tinggi Label").foregroundStyle(.gray)
                        Spacer()
                        Text("\(labelHeight, specifier: "%.1f") mm")
                    }
                    HStack {
                        Text("Jarak Label (Gap)").foregroundStyle(.gray)
                        Spacer()
                        Text("\(labelGap, specifier: "%.1f") mm")
                    }
                }

                Section(header: Text("Jumlah Cetak")) {
                    Stepper(value: $quantity, in: 1...100) {
                        Text("Jumlah: \(quantity) label")
                            .font(.system(size: 14, weight: .medium))
                    }
                }

                if let err = errorMsg {
                    Section {
                        Text(err)
                            .font(.system(size: 13))
                            .foregroundStyle(OuraTheme.Colors.dangerText)
                    }
                    .listRowBackground(OuraTheme.Colors.dangerBg)
                }
            }
            .navigationTitle("Cetak Label QR")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Batal") { dismiss() }
                        .foregroundStyle(OuraTheme.Colors.accent)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Cetak") {
                        printLabels()
                    }
                    .disabled(tsplPrinterService.connectedPeripheral == nil || tsplPrinterService.writableCharacteristic == nil || selectedSizeId == nil || quantity <= 0)
                    .foregroundStyle(tsplPrinterService.connectedPeripheral != nil && selectedSizeId != nil ? OuraTheme.Colors.accent : OuraTheme.Colors.textDisabled)
                }
            }
            .sheet(isPresented: $isShowingPrinterSelection) {
                PrinterSelectionView()
                    .environmentObject(tsplPrinterService)
            }
        }
    }

    private func makeQRImage(for size: ProductSizeDetail) -> UIImage? {
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        // v3.69: payload label v2 (oura2 + harga) bila "Sertakan Harga" ON.
        filter.message = Data(QRProductCache.qrPayload(
            sizeId: size.id, sellingPrice: size.sellingPrice,
            includePrice: labelIncludePrice).utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        guard let cgImg = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgImg)
    }

    private func printLabels() {
        errorMsg = nil
        guard let size = selectedSize else {
            errorMsg = "Pilih varian ukuran terlebih dahulu."
            return
        }
        guard tsplPrinterService.connectedPeripheral != nil, tsplPrinterService.writableCharacteristic != nil else {
            errorMsg = "Printer tidak terhubung atau karakteristik tulis tidak ditemukan."
            return
        }

        // Harga yang dicetak ke label QR termal = harga asli (size.sellingPrice) + intercept
        // harga event (EventPriceAdjustmentHelper). Event ikut dicetak ke label QR termal.
        let priceForLabel: Double? = labelIncludePrice ? ((size.sellingPrice ?? 0) + eventAdjustment(for: size)) : nil
        tsplPrinterService.printLabel(
            // v3.69: payload label v2 (oura2 + harga) bila "Sertakan Harga" ON.
            qrData: QRProductCache.qrPayload(
                sizeId: size.id, sellingPrice: size.sellingPrice,
                includePrice: labelIncludePrice),
            content: TSPLPrinterService.ThermalLabelContent(
                sku: size.productSku,
                productName: size.productName,
                fabricVariantName: size.fabricVariantName,
                sizeLabel: size.sizeLabel,
                sellingPrice: priceForLabel
            ),
            width: labelWidth,
            height: labelHeight,
            gap: labelGap,
            quantity: quantity
        )
        dismiss()
    }
}

// MARK: - Visual Preview Card for 33x15mm Thermal Label
struct ThermalLabelPreviewCard: View {
    let size: ProductSizeDetail
    let qrImage: UIImage?
    @AppStorage("labelIncludePrice") private var labelIncludePrice: Bool = false

    // Intercept harga event (logika sama dengan ProdukDetailView / ProdukListView / TambahPenjualanSheet,
    // tidak ada logic baru). Satu sumber kebenaran di UserDefaults via @AppStorage kunci yang sama.
    @AppStorage("eventPriceAdjustmentActive") private var isEventActive: Bool = false
    @AppStorage("eventPriceAdjustmentScrunchie") private var eventAdjustmentScrunchie: Double = 0.0
    @AppStorage("eventPriceAdjustmentPouch") private var eventAdjustmentPouch: Double = 0.0
    @AppStorage("eventPriceAdjustmentAll") private var eventAdjustmentAll: Double = 0.0

    /// Penyesuaian harga event untuk ukuran ini (logic yang sudah ada di EventPriceAdjustmentHelper).
    private var eventAdjustment: Double {
        EventPriceAdjustmentHelper.adjustment(
            forCategory: size.productCategory,
            sizeLabel: size.sizeLabel,
            isActive: isEventActive,
            scrunchie: eventAdjustmentScrunchie,
            pouch: eventAdjustmentPouch,
            all: eventAdjustmentAll)
    }

    var body: some View {
        HStack(spacing: 12) {
            // Left: QR Code (ukuran tidak diubah)
            if let img = qrImage {
                Image(uiImage: img)
                    .interpolation(.none)
                    .resizable()
                    .frame(width: 50, height: 50)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
            } else {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color.gray.opacity(0.1))
                    .frame(width: 50, height: 50)
                    .overlay(Image(systemName: "qrcode").foregroundColor(.gray))
            }

            // Right: Caption TERSTRUKTUR seperti hasil cetak thermal —
            // SKU besar, nama/varian sekecil mungkin, Harga (opsional) di atas Size, Size jelas.
            VStack(alignment: .leading, spacing: 1) {
                Text(size.productSku)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(OuraTheme.Colors.textPrimary)
                    .lineLimit(1)
                Text(size.productName)
                    .font(.system(size: 8))
                    .foregroundStyle(OuraTheme.Colors.textSecondary)
                    .lineLimit(2)
                if let fabric = size.fabricVariantName, !fabric.isEmpty {
                    Text(fabric)
                        .font(.system(size: 8))
                        .foregroundStyle(OuraTheme.Colors.textTertiary)
                        .lineLimit(1)
                }
                if labelIncludePrice, let price = size.sellingPrice, price > 0 {
                    // Harga yang ditampilkan di preview = harga asli + intercept event, konsisten
                    // dengan yang akan dicetak ke label QR termal.
                    let displayPrice = price + eventAdjustment
                    Text(TSPLPrinterService.formatRupiah(displayPrice))
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(OuraTheme.Colors.textPrimary)
                        .lineLimit(1)
                    if isEventActive, eventAdjustment > 0 {
                        Text("Event +\(eventAdjustment.rupiahFormatted)")
                            .font(.system(size: 8))
                            .foregroundStyle(OuraTheme.Colors.accent)
                            .lineLimit(1)
                    }
                }
                Text(size.sizeLabel)
                    .font(.system(size: 10, weight: .semibold))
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
    }
}
