import SwiftUI

/// Sheet untuk membuat/mengubah produk menjadi bundling (paket produk).
/// 3 section bertahap: Identitas Paket → Pilih Anggota → Ringkasan Paket.
struct TambahProdukBundlingSheet: View {
    @EnvironmentObject private var api: APIService
    @Environment(\.dismiss) private var dismiss

    /// Produk yang akan dijadikan bundling (dari ProdukDetailView).
    let product: Product
    /// Dipanggil setelah bundling berhasil disimpan.
    var onSaved: (() -> Void)? = nil

    // MARK: Section 1 — Identitas Paket
    @State private var paketName: String = ""
    @State private var paketSKU: String = ""
    @State private var biayaPengemasan: Double? = nil
    @State private var hargaJualPaket: Double? = nil

    // MARK: Intercept harga event
    @AppStorage("eventPriceAdjustmentActive") private var isEventActive: Bool = false
    @AppStorage("eventPriceAdjustmentScrunchie") private var eventAdjustmentScrunchie: Double = 0.0
    @AppStorage("eventPriceAdjustmentPouch") private var eventAdjustmentPouch: Double = 0.0
    @AppStorage("eventPriceAdjustmentAll") private var eventAdjustmentAll: Double = 0.0

    private func eventAdjustment(for category: String?, sizeLabel: String) -> Double {
        EventPriceAdjustmentHelper.adjustment(
            forCategory: category,
            sizeLabel: sizeLabel,
            isActive: isEventActive,
            scrunchie: eventAdjustmentScrunchie,
            pouch: eventAdjustmentPouch,
            all: eventAdjustmentAll
        )
    }

    private var estimatedBundlePrice: Double {
        let membersTotal = selectedMembers.values.reduce(0.0) { sum, item in
            let base = item.sellingPrice ?? 0
            let adj = eventAdjustment(for: item.productCategory, sizeLabel: item.sizeLabel)
            return sum + (base + adj) * Double(item.qtyPerPack)
        }
        return membersTotal + (biayaPengemasan ?? 0)
    }

    // MARK: Section 2 — Pilih Anggota Produk
    @State private var allSizes: [ProductSizeDetail] = []
    @State private var selectedMembers: [UUID: ProductBundleItem] = [:] // productSizeId -> item
    @State private var isLoadingSizes = false
    @State private var errorMsg: String?
    @State private var searchMemberText = ""
    @State private var showQRScanner = false

    private var filteredSizes: [ProductSizeDetail] {
        guard !searchMemberText.isEmpty else { return allSizes }
        let q = searchMemberText.lowercased()
        return allSizes.filter {
            $0.productName.localizedCaseInsensitiveContains(q) ||
            $0.productSku.localizedCaseInsensitiveContains(q) ||
            $0.sizeLabel.localizedCaseInsensitiveContains(q) ||
            ($0.fabricVariantName?.localizedCaseInsensitiveContains(q) ?? false)
        }
    }

    // MARK: Section 3 — Save state
    @State private var isSaving = false
    @State private var saveError: String?
    @State private var initialBundleQty: Double? = 1
    @State private var existingBundleQty: Int = 0

    private var canSave: Bool {
        !paketName.trimmingCharacters(in: .whitespaces).isEmpty
        && !paketSKU.trimmingCharacters(in: .whitespaces).isEmpty
        && (biayaPengemasan ?? 0) >= 0
        && !selectedMembers.isEmpty
        && selectedMembers.values.allSatisfy { ($0.qtyPerPack ?? 1) >= 1 }
        && (initialBundleQty ?? 0) >= 0
        && (initialBundleQty ?? 0) <= Double(stokPaketTersedia)
    }

    private var stokPaketTersedia: Int {
        guard !selectedMembers.isEmpty else { return 0 }
        return selectedMembers.values.reduce(Int.max) { current, item in
            let totalAvailableForMember = item.currentStockQty + (existingBundleQty * item.qtyPerPack)
            let availablePerPack = totalAvailableForMember / max(item.qtyPerPack, 1)
            return min(current, availablePerPack)
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                // MARK: Section 1
                Section("Identitas Paket") {
                    TextField("Nama paket", text: $paketName)
                    TextField("SKU", text: $paketSKU)
                        .autocapitalization(.allCharacters)
                    CurrencyInputField(
                        label: "Biaya Pengemasan per Paket",
                        caption: "Dikeluarkan sekali per paket terjual, bukan per anggota",
                        value: $biayaPengemasan
                    )
                    CurrencyInputField(
                        label: "Harga Jual Paket",
                        caption: "Ditentukan manual (tidak otomatis jumlah anggota)",
                        value: $hargaJualPaket
                    )
                }

                // MARK: Section 2
                Section {
                    HStack(spacing: 8) {
                        HStack(spacing: 6) {
                            Image(systemName: "magnifyingglass")
                                .foregroundStyle(.secondary)
                            TextField("Cari nama, SKU, atau varian...", text: $searchMemberText)
                                .autocorrectionDisabled()
                            if !searchMemberText.isEmpty {
                                Button { searchMemberText = "" } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(8)
                        .background(Color(.systemGray6))
                        .clipShape(RoundedRectangle(cornerRadius: 8))

                        Button { showQRScanner = true } label: {
                            Image(systemName: "qrcode.viewfinder")
                                .font(.system(size: 20))
                                .frame(width: 40, height: 40)
                                .background(OuraTheme.Colors.accentLight)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))

                    if isLoadingSizes {
                        HStack {
                            ProgressView()
                            Spacer()
                        }
                    } else if let errorMsg {
                        Text(errorMsg)
                            .foregroundStyle(.red)
                    } else if filteredSizes.isEmpty {
                        Text("Tidak ada produk/varian yang cocok.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(filteredSizes, id: \.id) { size in
                            BundleMemberSelectRow(
                                size: size,
                                isSelected: selectedMembers[size.id] != nil,
                                qtyPerPack: Binding(
                                    get: { Double(selectedMembers[size.id]?.qtyPerPack ?? 1) },
                                    set: { newValue in
                                        let qty = Int(newValue ?? 1)
                                        if qty < 1 { return }
                                        if var existing = selectedMembers[size.id] {
                                            existing.qtyPerPack = qty
                                            selectedMembers[size.id] = existing
                                        } else {
                                            selectedMembers[size.id] = ProductBundleItem(
                                                bundleItemId: UUID(),
                                                productSizeId: size.id,
                                                productName: size.productName,
                                                productCategory: size.productCategory,
                                                sellingPrice: size.sellingPrice,
                                                sizeLabel: size.sizeLabel,
                                                fabricVariantName: size.fabricVariantName,
                                                qtyPerPack: qty,
                                                currentStockQty: size.currentStockQty
                                            )
                                        }
                                    }
                                ),
                                eventAdjustment: eventAdjustment(for: size.productCategory, sizeLabel: size.sizeLabel),
                                onToggle: {
                                    if selectedMembers[size.id] != nil {
                                        selectedMembers.removeValue(forKey: size.id)
                                    } else {
                                        selectedMembers[size.id] = ProductBundleItem(
                                            bundleItemId: UUID(),
                                            productSizeId: size.id,
                                            productName: size.productName,
                                            productCategory: size.productCategory,
                                            sellingPrice: size.sellingPrice,
                                            sizeLabel: size.sizeLabel,
                                            fabricVariantName: size.fabricVariantName,
                                            qtyPerPack: 1,
                                            currentStockQty: size.currentStockQty
                                        )
                                    }
                                }
                            )
                        }
                    }
                } header: {
                    Text("Pilih Anggota Produk")
                }

                // MARK: Section 3
                Section("Ringkasan Paket") {
                    HStack {
                        Text("Perkiraan Harga Jual Paket")
                        Spacer()
                        Text(estimatedBundlePrice.rupiahFormatted)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(OuraTheme.Colors.accent)
                    }
                    NumericInputField(
                        label: "Jumlah Paket Awal",
                        value: $initialBundleQty,
                        unit: "paket"
                    )
                    if stokPaketTersedia == 0 {
                        Text("⚠️ Tidak ada stok komponen yang cukup untuk membuat paket.")
                            .font(.caption)
                            .foregroundStyle(OuraTheme.Colors.warningText)
                    } else if (initialBundleQty ?? 0) > Double(stokPaketTersedia) {
                        Text("⚠️ Jumlah paket awal melebihi stok komponen tersedia (\(stokPaketTersedia) paket).")
                            .font(.caption)
                            .foregroundStyle(OuraTheme.Colors.warningText)
                    } else {
                        Text("Stok komponen mencukupi hingga \(stokPaketTersedia) paket.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(Array(selectedMembers.values.sorted { $0.sizeLabel < $1.sizeLabel }), id: \.productSizeId) { item in
                        let baseP = item.sellingPrice ?? 0
                        let adj = eventAdjustment(for: item.productCategory, sizeLabel: item.sizeLabel)
                        let unitP = baseP + adj
                        let subP = unitP * Double(item.qtyPerPack)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(item.productName)
                                    .font(.subheadline.weight(.semibold))
                                Spacer()
                                Text(subP.rupiahFormatted)
                                    .font(.subheadline.weight(.semibold))
                            }
                            HStack {
                                Text("Varian: \(item.sizeLabel)\(item.fabricVariantName.map { " · \($0)" } ?? "") · Satuan: \(unitP.rupiahFormatted)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text("× \(item.qtyPerPack)")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(OuraTheme.Colors.accent)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .navigationTitle("Produk Bundling")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Batal") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Simpan") {
                        Task { await simpan() }
                    }
                    .disabled(!canSave || isSaving)
                }
            }
        }
        .onAppear {
            paketName = product.name
            paketSKU = product.sku
            biayaPengemasan = product.packagingCost
            hargaJualPaket = nil // diisi user
            loadSizes()
            Task {
                if let sizes = try? await api.getProductSizes(sku: product.sku),
                   let pkgSize = sizes.first(where: { $0.sizeLabel == "Paket" }) {
                    await MainActor.run {
                        existingBundleQty = pkgSize.currentStockQty
                        initialBundleQty = Double(pkgSize.currentStockQty)
                        hargaJualPaket = pkgSize.sellingPrice
                    }
                }
            }
        }
        .alert("Error", isPresented: .constant(saveError != nil)) {
            Button("OK") { saveError = nil }
        } message: {
            Text(saveError ?? "")
        }
        .sheet(isPresented: $showQRScanner) {
            QRScannerSheet(mode: .addToExistingSale, onProductScanned: { scannedSize in
                if var existing = selectedMembers[scannedSize.id] {
                    existing.qtyPerPack += 1
                    selectedMembers[scannedSize.id] = existing
                } else {
                    selectedMembers[scannedSize.id] = ProductBundleItem(
                        bundleItemId: UUID(),
                        productSizeId: scannedSize.id,
                        sizeLabel: scannedSize.sizeLabel,
                        fabricVariantName: scannedSize.fabricVariantName,
                        qtyPerPack: 1,
                        currentStockQty: scannedSize.currentStockQty
                    )
                }
                showQRScanner = false
            })
            .environmentObject(api)
        }
    }

    // MARK: - Actions

    private func loadSizes() {
        isLoadingSizes = true
        Task {
            do {
                // Ambil seluruh ukuran produk dari katalog sebagai kandidat anggota bundling.
                let sizes = try await api.getAllProductSizes()
                let candidates = sizes.filter { !$0.isArchived && ($0.sellingPrice ?? 0) > 0 }
                await MainActor.run {
                    self.allSizes = candidates
                    self.isLoadingSizes = false
                }
            } catch {
                await MainActor.run {
                    self.errorMsg = error.localizedDescription
                    self.isLoadingSizes = false
                }
            }
        }
    }

    private func simpan() async {
        isSaving = true
        defer { isSaving = false }

        do {
            // 1. Tandai produk sebagai bundling + biaya pengemasan
            _ = try await api.patchProductBundle(
                sku: product.sku,
                name: paketName,
                category: product.category,
                isBundle: true,
                packagingCost: biayaPengemasan ?? 0
            )

            // 1.5. Pastikan produk bundling memiliki minimal 1 ukuran (variasi) "Paket" agar bisa dicetak label, discan, & dicari
            let existingSizes = (try? await api.getProductSizes(sku: product.sku)) ?? []
            if existingSizes.isEmpty {
                let sizeDetail = try await api.createProductSize(
                    sku: product.sku,
                    sizeLabel: "Paket"
                )
                if estimatedBundlePrice > 0 {
                    _ = try? await api.patchProductSize(
                        sku: product.sku,
                        sizeId: sizeDetail.id,
                        PatchProductSizeRequest(sellingPrice: estimatedBundlePrice)
                    )
                }
            }

            // 2. Hapus anggota lama (jika ada) lalu tambah anggota baru
            //    Ambil bundle existing untuk dihapus dulu
            if let existing = try await api.getProductBundle(sku: product.sku) {
                for oldItem in existing.items {
                    try await api.deleteBundleItem(sku: product.sku, bundleItemId: oldItem.bundleItemId)
                }
            }

            // 3. Tambah anggota baru
            for item in selectedMembers.values.sorted(by: { $0.sizeLabel < $1.sizeLabel }) {
                _ = try await api.addBundleItem(
                    sku: product.sku,
                    productSizeId: item.productSizeId,
                    qtyPerPack: item.qtyPerPack
                )
            }

            // 4. Penyesuaian stok delta paket bundling & komponen
            let newQty = Int(initialBundleQty ?? 0)
            let delta = newQty - existingBundleQty
            if delta != 0 {
                let freshSizes = (try? await api.getProductSizes(sku: product.sku)) ?? []
                let bundleSize: ProductSizeDetail?
                if let found = freshSizes.first(where: { $0.sizeLabel == "Paket" }) {
                    bundleSize = found
                } else {
                    bundleSize = try? await api.createProductSize(sku: product.sku, sizeLabel: "Paket")
                }

                if let bSize = bundleSize {
                    _ = try? await api.adjustStock(sku: product.sku, sizeId: bSize.id, qty: delta, reason: "Perubahan jumlah paket bundling")

                    for item in selectedMembers.values {
                        if let memberSize = allSizes.first(where: { $0.id == item.productSizeId }) {
                            let deductDelta = delta * item.qtyPerPack
                            if deductDelta != 0 {
                                _ = try? await api.adjustStock(sku: memberSize.productSku, sizeId: item.productSizeId, qty: -deductDelta, reason: "Penyesuaian komponen bundling: \(paketName)")
                            }
                        }
                    }
                }
            }

            await MainActor.run {
                QRCatalogStore.shared.invalidate()
                onSaved?()
                dismiss()
            }
        } catch {
            await MainActor.run {
                self.saveError = error.localizedDescription
            }
        }
    }
}

/// Baris pemilihan anggota bundling (untuk Section 2).
struct BundleMemberSelectRow: View {
    let size: ProductSizeDetail
    let isSelected: Bool
    @Binding var qtyPerPack: Double
    let eventAdjustment: Double
    let onToggle: () -> Void

    var body: some View {
        Button(action: onToggle) {
            HStack(spacing: 12) {
                Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                    .foregroundStyle(isSelected ? .green : .secondary)
                    .font(.title3)

                VStack(alignment: .leading, spacing: 3) {
                    Text(size.productName)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(OuraTheme.Colors.textPrimary)
                    Text("Varian: \(size.displayLabel)")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(OuraTheme.Colors.textSecondary)
                    HStack(spacing: 8) {
                        let unitP = (size.sellingPrice ?? 0) + eventAdjustment
                        Text("Harga: \(unitP.rupiahFormatted)")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(OuraTheme.Colors.accent)
                        Text("·")
                        Text("Stok: \(size.currentStockQty) pcs")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer(minLength: 16)

                if isSelected {
                    HStack(spacing: 6) {
                        Text("qty/paket")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        NumericInputField(
                            label: "qty/paket",
                            value: Binding<Double?>(
                                get: { qtyPerPack },
                                set: { qtyPerPack = $0 ?? 1 }
                            ),
                            placeholder: "1",
                            unit: "pcs"
                        )
                        .frame(width: 90)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isSelected ? Color.green.opacity(0.1) : Color(.systemBackground))
        )
    }
}
