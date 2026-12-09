import SwiftUI

private struct FabricGroup: Identifiable {
    let family: String?
    let fabIds: [UUID]
    var id: String { family ?? fabIds.map { $0.uuidString }.joined(separator: "-") }
    var isGrouped: Bool { family != nil && fabIds.count > 1 }
}

struct TambahProdukBaruSheet: View {
    @EnvironmentObject private var api: APIService
    @Environment(\.dismiss) private var dismiss

    // Called after "Simpan Tanpa Resep" creates the product, so the caller can immediately
    // navigate to ProdukDetailView -- lands on the product's size list rather than jumping
    // straight into one specific size, since the user (not this form) should pick which size(s)
    // get an initial harga/stok/HPP.
    var onCreatedWithoutRecipe: ((Product) -> Void)? = nil

    // MARK: — Step 1: product fields
    @State private var productName = ""
    @State private var sku = ""
    @State private var selectedCategory: String? = nil
    @State private var selectedSizes: [String] = ["Free Size"]
    @State private var showCustomSizeAlert = false
    @State private var customSizeInput = ""

    // MARK: — Step 2: recipe fields
    @State private var fabrics: [Material] = []
    @State private var allMaterials: [Material] = []
    @State private var activeSizeLabel: String = ""
    @State private var selectedFabricIds: [UUID] = []
    @State private var fabricLengths: [String: [UUID: Double]] = [:]
    @State private var fabricWidths: [String: [UUID: Double]] = [:]
    @State private var fabricRotations: [String: [UUID: Bool]] = [:]
    @State private var isFabricVariant = true
    @State private var selectedComponentIds: [UUID] = []
    @State private var componentQtys: [UUID: Double] = [:]
    @State private var laborMinutes: Double?

    // MARK: — Navigation & save state
    @State private var isOnRecipeStep = false
    @State private var isSaving = false
    @State private var errorMsg: String?
    @State private var hasLoadedMaterials = false

    // MARK: — Bundling fields
    enum ProductType: String, CaseIterable {
        case normal = "Produk Normal"
        case bundle = "Produk Bundling"
    }
    @State private var productType: ProductType = .normal
    @State private var biayaPengemasan: Double? = nil
    @State private var allCatalogSizes: [ProductSizeDetail] = []
    @State private var selectedMembers: [UUID: ProductBundleItem] = [:]
    @State private var initialBundleQty: Double? = 1
    @State private var searchMemberText = ""
    @State private var showQRScanner = false
    @State private var isLoadingCatalogSizes = false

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

    private var bundleStepValid: Bool {
        !productName.trimmingCharacters(in: .whitespaces).isEmpty &&
        !sku.trimmingCharacters(in: .whitespaces).isEmpty &&
        !selectedMembers.isEmpty &&
        selectedMembers.values.allSatisfy { $0.qtyPerPack >= 1 } &&
        (initialBundleQty ?? 0) >= 0 &&
        (initialBundleQty ?? 0) <= Double(stokPaketTersedia)
    }

    private var filteredCatalogSizes: [ProductSizeDetail] {
        let active = allCatalogSizes.filter { !$0.isArchived && ($0.sellingPrice ?? 0) > 0 }
        guard !searchMemberText.isEmpty else { return active }
        let q = searchMemberText.lowercased()
        return active.filter {
            $0.productName.localizedCaseInsensitiveContains(q) ||
            $0.productSku.localizedCaseInsensitiveContains(q) ||
            $0.sizeLabel.localizedCaseInsensitiveContains(q) ||
            ($0.fabricVariantName?.localizedCaseInsensitiveContains(q) ?? false)
        }
    }

    private var stokPaketTersedia: Int {
        guard !selectedMembers.isEmpty else { return 0 }
        return selectedMembers.values.reduce(Int.max) { current, item in
            let availablePerPack = item.currentStockQty / max(item.qtyPerPack, 1)
            return min(current, availablePerPack)
        }
    }

    private let presets: [(label: String, sizes: [String])] = [
        ("Free Size", ["Free Size"]),
        ("XS – XXL", ["XS", "S", "M", "L", "XL", "XXL"]),
        ("S – XXL",  ["S", "M", "L", "XL", "XXL"]),
    ]

    private var step1Valid: Bool {
        !productName.trimmingCharacters(in: .whitespaces).isEmpty &&
        !sku.trimmingCharacters(in: .whitespaces).isEmpty &&
        !selectedSizes.isEmpty
    }

    private func sizeIsComplete(_ label: String) -> Bool {
        guard !selectedFabricIds.isEmpty else { return false }
        return selectedFabricIds.allSatisfy { id in
            (fabricLengths[label]?[id] ?? 0) > 0 && (fabricWidths[label]?[id] ?? 0) > 0
        }
    }

    private var recipeCanSave: Bool {
        guard !selectedFabricIds.isEmpty else { return false }
        guard (laborMinutes ?? 0) > 0 else { return false }
        guard selectedComponentIds.allSatisfy({ id in (componentQtys[id] ?? 0) > 0 }) else { return false }
        return selectedSizes.contains { sizeIsComplete($0) }
    }

    private var fabricGroups: [FabricGroup] {
        var familyMap: [String: [UUID]] = [:]
        var ungrouped: [UUID] = []
        for fabId in selectedFabricIds {
            if let family = fabrics.first(where: { $0.id == fabId })?.fabricFamily {
                familyMap[family, default: []].append(fabId)
            } else {
                ungrouped.append(fabId)
            }
        }
        var groups: [FabricGroup] = familyMap.keys.sorted().map {
            FabricGroup(family: $0, fabIds: familyMap[$0]!)
        }
        groups += ungrouped.map { FabricGroup(family: nil, fabIds: [$0]) }
        return groups
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(OuraTheme.Colors.separator)
            // Fixed right below the header (not inside the scrollable content below) so a save
            // failure is visible immediately, regardless of scroll position — previously this sat
            // at the bottom of the form/list and could be scrolled out of view.
            if let err = errorMsg {
                errorBanner(err)
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
            }
            if isOnRecipeStep {
                recipeStepContent
            } else {
                productStepContent
            }
        }
        .background(OuraTheme.Colors.background)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        // Materials hanya dibutuhkan di step resep — jangan load saat sheet dibuka
        // supaya form produk tetap instan tanpa spinner jaringan.
        .task(id: isOnRecipeStep) {
            guard isOnRecipeStep else { return }
            await loadMaterials()
        }
        .task(id: productType) {
            guard productType == .bundle else { return }
            isLoadingCatalogSizes = true
            let sizes = (try? await api.getAllProductSizes()) ?? []
            allCatalogSizes = sizes.filter { !$0.isArchived && ($0.sellingPrice ?? 0) > 0 }
            isLoadingCatalogSizes = false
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
                        productName: scannedSize.productName,
                        productCategory: scannedSize.productCategory,
                        sellingPrice: scannedSize.sellingPrice,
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
        .alert("Ukuran Kustom", isPresented: $showCustomSizeAlert) {
            TextField("contoh: 2XL, 32, One Size", text: $customSizeInput)
                .autocorrectionDisabled()
            Button("Tambah") {
                let label = customSizeInput.trimmingCharacters(in: .whitespaces)
                customSizeInput = ""
                guard !label.isEmpty, !selectedSizes.contains(label) else { return }
                selectedSizes.append(label)
                activeSizeLabel = label
            }
            Button("Batal", role: .cancel) { customSizeInput = "" }
        }
    }

    // MARK: — Header

    private var header: some View {
        HStack {
            if isOnRecipeStep {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { isOnRecipeStep = false }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 14, weight: .semibold))
                        Text("Produk")
                            .font(.system(size: 15))
                    }
                    .foregroundStyle(OuraTheme.Colors.accent)
                }
                .buttonStyle(.plain)
            } else {
                Button("Batal") { dismiss() }
                    .foregroundStyle(OuraTheme.Colors.accent)
            }

            Spacer()

            Text(isOnRecipeStep ? "Tambah Resep" : "Tambah Produk")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(OuraTheme.Colors.textPrimary)

            Spacer()

            // Invisible placeholder to balance title
            Text("Batal").foregroundStyle(.clear)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    // MARK: — Step 1: Product

    private var productStepContent: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    sectionLabel("Jenis Produk") {
                        HStack(spacing: 8) {
                            Button { productType = .normal } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Produk Normal")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(productType == .normal ? OuraTheme.Colors.accent : OuraTheme.Colors.textPrimary)
                                    Text("Produk standar dengan resep")
                                        .font(.system(size: 11))
                                        .foregroundStyle(productType == .normal ? OuraTheme.Colors.accent : OuraTheme.Colors.textTertiary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(12)
                                .background(productType == .normal ? OuraTheme.Colors.accentLight : OuraTheme.Colors.surfaceSheet)
                                .clipShape(RoundedRectangle(cornerRadius: OuraTheme.Radius.medium))
                                .overlay(RoundedRectangle(cornerRadius: OuraTheme.Radius.medium).stroke(
                                    productType == .normal ? OuraTheme.Colors.accent.opacity(0.5) : OuraTheme.Colors.border, lineWidth: 1))
                            }
                            .buttonStyle(.plain)

                            Button { productType = .bundle } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Paket Bundling")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(productType == .bundle ? OuraTheme.Colors.accent : OuraTheme.Colors.textPrimary)
                                    Text("Gabungan beberapa produk")
                                        .font(.system(size: 11))
                                        .foregroundStyle(productType == .bundle ? OuraTheme.Colors.accent : OuraTheme.Colors.textTertiary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(12)
                                .background(productType == .bundle ? OuraTheme.Colors.accentLight : OuraTheme.Colors.surfaceSheet)
                                .clipShape(RoundedRectangle(cornerRadius: OuraTheme.Radius.medium))
                                .overlay(RoundedRectangle(cornerRadius: OuraTheme.Radius.medium).stroke(
                                    productType == .bundle ? OuraTheme.Colors.accent.opacity(0.5) : OuraTheme.Colors.border, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    sectionLabel("Nama Produk") {
                        TextField(productType == .bundle ? "contoh: Paket Bundling Hemat" : "contoh: Scrunchie Mini", text: $productName)
                            .font(.system(size: 15))
                            .foregroundStyle(OuraTheme.Colors.textPrimary)
                            .autocorrectionDisabled()
                            .onChange(of: productName) { val in sku = Self.autoSKU(from: val) }
                            .fieldStyle()
                    }

                    sectionLabel("Kode SKU") {
                        TextField(productType == .bundle ? "contoh: BUNDHEMAT" : "contoh: SCRMINI", text: $sku)
                            .font(.system(size: 15))
                            .foregroundStyle(OuraTheme.Colors.textPrimary)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.characters)
                            .fieldStyle()
                        Text("Kode unik singkat. Tidak bisa diubah setelah dibuat.")
                            .font(.system(size: 12))
                            .foregroundStyle(OuraTheme.Colors.textTertiary)
                    }

                    sectionLabel("Kategori Produk") {
                        ChipSingleSelect(
                            label: "Pilih kategori untuk memetakan template ekspor Shopee",
                            selected: $selectedCategory,
                            options: [
                                ("scrunchie", "Scrunchie (100146)"),
                                ("pouch", "Pouch (101650)")
                            ]
                        )
                    }

                    if productType == .bundle {
                        CurrencyInputField(
                            label: "Biaya Pengemasan per Paket",
                            caption: "Dikeluarkan sekali per paket terjual",
                            value: $biayaPengemasan
                        )

                        VStack(alignment: .leading, spacing: 12) {
                            Text("PILIH ANGGOTA PRODUK")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(OuraTheme.Colors.textTertiary)
                                .textCase(.uppercase)
                                .tracking(0.5)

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

                            if isLoadingCatalogSizes {
                                ProgressView()
                            } else if filteredCatalogSizes.isEmpty {
                                Text("Tidak ada produk/varian yang cocok.")
                                    .font(.system(size: 13))
                                    .foregroundStyle(OuraTheme.Colors.textTertiary)
                            } else {
                                ForEach(filteredCatalogSizes, id: \.id) { size in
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

                            if !selectedMembers.isEmpty {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("Ringkasan Paket")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(OuraTheme.Colors.textPrimary)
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
                                    Divider().overlay(OuraTheme.Colors.separator)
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
                                .padding(12)
                                .background(OuraTheme.Colors.surfaceSheet)
                                .clipShape(RoundedRectangle(cornerRadius: OuraTheme.Radius.medium))
                            }
                        }
                    } else {
                        sectionLabel("Ukuran") {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(presets, id: \.label) { preset in
                                        let isActive = preset.sizes == selectedSizes
                                        Button { selectedSizes = preset.sizes } label: {
                                            Text(preset.label)
                                                .font(.system(size: 13, weight: .semibold))
                                                .foregroundStyle(isActive ? OuraTheme.Colors.accent : OuraTheme.Colors.textSecondary)
                                                .padding(.horizontal, 14).padding(.vertical, 8)
                                                .background(isActive ? OuraTheme.Colors.accentLight : OuraTheme.Colors.surfaceSheet)
                                                .clipShape(Capsule())
                                                .overlay(Capsule().stroke(isActive ? OuraTheme.Colors.accent.opacity(0.4) : OuraTheme.Colors.border, lineWidth: 1))
                                        }
                                        .buttonStyle(.plain)
                                        .animation(.easeInOut(duration: 0.15), value: selectedSizes)
                                    }
                                }
                            }

                            if !selectedSizes.isEmpty {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 6) {
                                        ForEach(selectedSizes, id: \.self) { size in
                                            HStack(spacing: 5) {
                                                Text(size)
                                                    .font(.system(size: 13, weight: .medium))
                                                    .foregroundStyle(OuraTheme.Colors.textPrimary)
                                                Button { selectedSizes.removeAll { $0 == size } } label: {
                                                    Image(systemName: "xmark")
                                                        .font(.system(size: 10, weight: .bold))
                                                        .foregroundStyle(OuraTheme.Colors.textTertiary)
                                                }
                                                .buttonStyle(.borderless)
                                            }
                                            .padding(.leading, 10).padding(.trailing, 8).padding(.vertical, 6)
                                            .background(OuraTheme.Colors.surfaceCard)
                                            .clipShape(Capsule())
                                            .overlay(Capsule().stroke(OuraTheme.Colors.border, lineWidth: 1))
                                        }
                                    }
                                }
                            }

                            Button { showCustomSizeAlert = true } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "plus").font(.system(size: 11, weight: .bold))
                                    Text("Ukuran Kustom").font(.system(size: 13, weight: .semibold))
                                }
                                .foregroundStyle(OuraTheme.Colors.accent)
                                .padding(.horizontal, 14).padding(.vertical, 7)
                                .background(OuraTheme.Colors.accentLight)
                                .clipShape(Capsule())
                                .overlay(Capsule().stroke(OuraTheme.Colors.accent.opacity(0.35), lineWidth: 1))
                            }
                            .buttonStyle(.plain)

                            Text("Bisa tambah ukuran lain nanti di detail produk.")
                                .font(.system(size: 12))
                                .foregroundStyle(OuraTheme.Colors.textTertiary)
                        }

                        sectionLabel("Tipe Produk") {
                            HStack(spacing: 8) {
                                Button { isFabricVariant = true } label: {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("Varian Kain")
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(isFabricVariant ? OuraTheme.Colors.accent : OuraTheme.Colors.textPrimary)
                                        Text("Tiap kain jadi varian produk tersendiri")
                                            .font(.system(size: 11))
                                            .foregroundStyle(isFabricVariant ? OuraTheme.Colors.accent : OuraTheme.Colors.textTertiary)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(12)
                                    .background(isFabricVariant ? OuraTheme.Colors.accentLight : OuraTheme.Colors.surfaceSheet)
                                    .clipShape(RoundedRectangle(cornerRadius: OuraTheme.Radius.medium))
                                    .overlay(RoundedRectangle(cornerRadius: OuraTheme.Radius.medium).stroke(
                                        isFabricVariant ? OuraTheme.Colors.accent.opacity(0.5) : OuraTheme.Colors.border, lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                                .animation(.easeInOut(duration: 0.15), value: isFabricVariant)

                                Button { isFabricVariant = false } label: {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("Kombo Kain")
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(!isFabricVariant ? OuraTheme.Colors.accent : OuraTheme.Colors.textPrimary)
                                        Text("Semua kain masuk dalam satu resep")
                                            .font(.system(size: 11))
                                            .foregroundStyle(!isFabricVariant ? OuraTheme.Colors.accent : OuraTheme.Colors.textTertiary)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(12)
                                    .background(!isFabricVariant ? OuraTheme.Colors.accentLight : OuraTheme.Colors.surfaceSheet)
                                    .clipShape(RoundedRectangle(cornerRadius: OuraTheme.Radius.medium))
                                    .overlay(RoundedRectangle(cornerRadius: OuraTheme.Radius.medium).stroke(
                                        !isFabricVariant ? OuraTheme.Colors.accent.opacity(0.5) : OuraTheme.Colors.border, lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                                .animation(.easeInOut(duration: 0.15), value: isFabricVariant)
                            }
                        }
                    }
                }
                .padding(16)
            }

            VStack(spacing: 0) {
                Divider().overlay(OuraTheme.Colors.separator)
                VStack(spacing: 10) {
                    if productType == .bundle {
                        Button { Task { await saveBundleProduct() } } label: {
                            HStack {
                                if isSaving { ProgressView().tint(.white) }
                                else {
                                    Text("Simpan Produk Bundling")
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(.white)
                                }
                            }
                            .frame(maxWidth: .infinity).frame(height: 50)
                            .background(bundleStepValid ? OuraTheme.Colors.accentGradient : LinearGradient(colors: [OuraTheme.Colors.border], startPoint: .leading, endPoint: .trailing))
                            .clipShape(RoundedRectangle(cornerRadius: OuraTheme.Radius.large))
                        }
                        .buttonStyle(.plain)
                        .disabled(!bundleStepValid || isSaving)
                    } else {
                        // Primary: go to recipe step
                        Button {
                            activeSizeLabel = selectedSizes.first ?? ""
                            withAnimation(.easeInOut(duration: 0.2)) { isOnRecipeStep = true }
                        } label: {
                            HStack(spacing: 6) {
                                Text("Lanjutkan ke Resep")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(.white)
                                Image(systemName: "arrow.right")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(.white)
                            }
                            .frame(maxWidth: .infinity).frame(height: 50)
                            .background(step1Valid ? OuraTheme.Colors.accentGradient : LinearGradient(colors: [OuraTheme.Colors.border], startPoint: .leading, endPoint: .trailing))
                            .clipShape(RoundedRectangle(cornerRadius: OuraTheme.Radius.large))
                        }
                        .buttonStyle(.plain)
                        .disabled(!step1Valid || isSaving)

                        // Secondary: save product only
                        Button {
                            Task { await saveProductOnly() }
                        } label: {
                            HStack {
                                if isSaving {
                                    ProgressView().tint(OuraTheme.Colors.accent)
                                } else {
                                    Text("Simpan Tanpa Resep")
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(step1Valid ? OuraTheme.Colors.accent : OuraTheme.Colors.textDisabled)
                                }
                            }
                            .frame(maxWidth: .infinity).frame(height: 48)
                            .background(OuraTheme.Colors.surfaceSheet)
                            .clipShape(RoundedRectangle(cornerRadius: OuraTheme.Radius.large))
                            .overlay(RoundedRectangle(cornerRadius: OuraTheme.Radius.large).stroke(OuraTheme.Colors.border, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .disabled(!step1Valid || isSaving)
                    }
                }
                .padding(16)
            }
            .background(OuraTheme.Colors.background)
        }
    }

    private func saveBundleProduct() async {
        isSaving = true
        defer { isSaving = false }
        errorMsg = nil
        do {
            let prod = try await api.createProduct(
                name: productName.trimmingCharacters(in: .whitespaces),
                sku: sku.trimmingCharacters(in: .whitespaces).isEmpty ? nil : sku.trimmingCharacters(in: .whitespaces),
                category: selectedCategory
            )
            _ = try await api.patchProductBundle(
                sku: prod.sku,
                name: productName,
                category: selectedCategory,
                isBundle: true,
                packagingCost: biayaPengemasan ?? 0
            )
            // v3.96: Buat default product size "Paket" agar bisa dicetak label, discan, & dicari
            let sizeDetail = try await api.createProductSize(
                sku: prod.sku,
                sizeLabel: "Paket"
            )
            if estimatedBundlePrice > 0 {
                _ = try? await api.patchProductSize(
                    sku: prod.sku,
                    sizeId: sizeDetail.id,
                    PatchProductSizeRequest(sellingPrice: estimatedBundlePrice)
                )
            }

            for item in selectedMembers.values {
                _ = try await api.addBundleItem(
                    sku: prod.sku,
                    productSizeId: item.productSizeId,
                    qtyPerPack: item.qtyPerPack
                )
            }

            if let qty = initialBundleQty, qty > 0 {
                _ = try? await api.adjustStock(sku: prod.sku, sizeId: sizeDetail.id, qty: Int(qty), reason: "Produksi awal bundling")
                for item in selectedMembers.values {
                    if let memberSize = allCatalogSizes.first(where: { $0.id == item.productSizeId }) {
                        let deductQty = Int(qty) * item.qtyPerPack
                        _ = try? await api.adjustStock(sku: memberSize.productSku, sizeId: item.productSizeId, qty: -deductQty, reason: "Dialokasikan ke bundling: \(productName)")
                    }
                }
            }
            QRCatalogStore.shared.invalidate()
            dismiss()
        } catch let e as APIError { errorMsg = e.errorDescription }
        catch { errorMsg = error.localizedDescription }
    }

    // MARK: — Step 2: Recipe

    private var recipeStepContent: some View {
        VStack(spacing: 0) {
            Form {
                // Size tabs — tap a tab to fill its dimensions; checkmark when complete
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Ukuran")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(OuraTheme.Colors.textSecondary)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(selectedSizes, id: \.self) { size in
                                    let isActive = activeSizeLabel == size
                                    let isDone = sizeIsComplete(size)
                                    Button { activeSizeLabel = size } label: {
                                        HStack(spacing: 4) {
                                            if isDone {
                                                Image(systemName: "checkmark")
                                                    .font(.system(size: 10, weight: .bold))
                                            }
                                            Text(size)
                                                .font(.system(size: 13, weight: .semibold))
                                        }
                                        .foregroundStyle(
                                            isActive ? .white :
                                            isDone   ? OuraTheme.Colors.accent :
                                                       OuraTheme.Colors.textSecondary
                                        )
                                        .padding(.horizontal, 14).padding(.vertical, 7)
                                        .background(
                                            isActive ? OuraTheme.Colors.accent :
                                            isDone   ? OuraTheme.Colors.accentLight :
                                                       OuraTheme.Colors.surfaceSheet
                                        )
                                        .clipShape(Capsule())
                                        .overlay(Capsule().stroke(
                                            isActive ? Color.clear :
                                            isDone   ? OuraTheme.Colors.accent.opacity(0.35) :
                                                       OuraTheme.Colors.border,
                                            lineWidth: 1
                                        ))
                                    }
                                    .buttonStyle(.borderless)
                                    .animation(.easeInOut(duration: 0.15), value: activeSizeLabel)
                                    .animation(.easeInOut(duration: 0.15), value: isDone)
                                }

                                Button { showCustomSizeAlert = true } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "plus")
                                            .font(.system(size: 11, weight: .semibold))
                                        Text("Ukuran")
                                            .font(.system(size: 13, weight: .semibold))
                                    }
                                    .foregroundStyle(OuraTheme.Colors.accent)
                                    .padding(.horizontal, 14).padding(.vertical, 7)
                                    .background(OuraTheme.Colors.accentLight)
                                    .clipShape(Capsule())
                                    .overlay(Capsule().stroke(OuraTheme.Colors.accent.opacity(0.35), lineWidth: 1))
                                }
                                .buttonStyle(.borderless)
                            }
                            .padding(.horizontal, 1)
                        }
                    }
                    .listRowBackground(OuraTheme.Colors.surfaceCard)
                    .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
                } header: {
                    OuraSectionHeader(title: "Resep untuk Ukuran")
                }
                .listSectionSeparator(.hidden)

                // Kain
                Section {
                    TokenizedMultiSelectField(
                        label: "Kain yang Digunakan",
                        selectedIds: $selectedFabricIds,
                        items: fabrics.map { (id: $0.id, name: $0.name) },
                        placeholder: "Pilih kain (opsional)"
                    )
                    .listRowBackground(OuraTheme.Colors.surfaceCard)
                    .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))

                    ForEach(fabricGroups) { group in
                        let repId = group.fabIds[0]
                        let displayName = group.isGrouped
                            ? "\(group.family!) (\(group.fabIds.count) warna)"
                            : (fabrics.first { $0.id == repId }?.name ?? "")
                        VStack(alignment: .leading, spacing: 10) {
                            Text(displayName)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(OuraTheme.Colors.textSecondary)
                            HStack(spacing: 12) {
                                NumericInputField(
                                    label: "Panjang (cm)",
                                    value: Binding(
                                        get: { fabricLengths[activeSizeLabel]?[repId] },
                                        set: { val in
                                            var dict = fabricLengths[activeSizeLabel] ?? [:]
                                            for id in group.fabIds { dict[id] = val }
                                            fabricLengths[activeSizeLabel] = dict
                                        }
                                    ),
                                    unit: "cm"
                                )
                                NumericInputField(
                                    label: "Lebar (cm)",
                                    value: Binding(
                                        get: { fabricWidths[activeSizeLabel]?[repId] },
                                        set: { val in
                                            var dict = fabricWidths[activeSizeLabel] ?? [:]
                                            for id in group.fabIds { dict[id] = val }
                                            fabricWidths[activeSizeLabel] = dict
                                        }
                                    ),
                                    unit: "cm"
                                )
                            }
                            Toggle("Rotasi Diizinkan", isOn: Binding(
                                get: { fabricRotations[activeSizeLabel]?[repId] ?? true },
                                set: { val in
                                    var dict = fabricRotations[activeSizeLabel] ?? [:]
                                    for id in group.fabIds { dict[id] = val }
                                    fabricRotations[activeSizeLabel] = dict
                                }
                            ))
                            .tint(OuraTheme.Colors.accent)
                        }
                        .padding(.vertical, 4)
                        .listRowBackground(OuraTheme.Colors.surfaceCard)
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                        .id(activeSizeLabel + group.id)
                    }
                } header: {
                    OuraSectionHeader(title: "Kain (Opsional)")
                }
                .listSectionSeparator(.hidden)

                // Komponen tambahan
                Section {
                    TokenizedMultiSelectField(
                        label: "Bahan Tambahan",
                        selectedIds: $selectedComponentIds,
                        items: allMaterials.filter { $0.category != .fabric }.map { (id: $0.id, name: $0.name) },
                        placeholder: "Pilih bahan tambahan (opsional)"
                    )
                    .listRowBackground(OuraTheme.Colors.surfaceCard)
                    .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))

                    ForEach(selectedComponentIds, id: \.self) { matId in
                        let mat = allMaterials.first { $0.id == matId }
                        let unit = mat?.usageUnit ?? "pcs"
                        NumericInputField(
                            label: "\(mat?.name ?? "") per unit (\(unit))",
                            value: Binding(get: { componentQtys[matId] }, set: { componentQtys[matId] = $0 }),
                            unit: unit
                        )
                        .listRowBackground(OuraTheme.Colors.surfaceCard)
                        .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
                    }
                } header: {
                    OuraSectionHeader(title: "Komponen Tambahan")
                }
                .listSectionSeparator(.hidden)

                // Labor
                Section {
                    NumericInputField(label: "Est. Waktu Kerja", value: $laborMinutes, unit: "menit")
                        .listRowBackground(OuraTheme.Colors.surfaceCard)
                        .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
                } header: {
                    OuraSectionHeader(title: "Tenaga Kerja")
                }
                .listSectionSeparator(.hidden)
            }
            .scrollContentBackground(.hidden)
            .background(OuraTheme.Colors.background)

            // Bottom
            VStack(spacing: 0) {
                Divider().overlay(OuraTheme.Colors.separator)
                VStack(spacing: 10) {
                    Button { Task { await saveProductAndRecipe() } } label: {
                        HStack {
                            if isSaving { ProgressView().tint(.white) }
                            else {
                                Text("Simpan Produk & Resep")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(.white)
                            }
                        }
                        .frame(maxWidth: .infinity).frame(height: 50)
                        .background(recipeCanSave ? OuraTheme.Colors.accentGradient : LinearGradient(colors: [OuraTheme.Colors.border], startPoint: .leading, endPoint: .trailing))
                        .clipShape(RoundedRectangle(cornerRadius: OuraTheme.Radius.large))
                    }
                    .buttonStyle(.plain)
                    .disabled(!recipeCanSave || isSaving)

                    Button { Task { await saveProductOnly() } } label: {
                        Text("Simpan Tanpa Resep")
                            .font(.system(size: 14))
                            .foregroundStyle(OuraTheme.Colors.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .disabled(isSaving)
                }
                .padding(16)
            }
            .background(OuraTheme.Colors.background)
        }
    }

    // MARK: — Helpers

    @ViewBuilder
    private func sectionLabel<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(OuraTheme.Colors.textTertiary)
                .textCase(.uppercase)
                .tracking(0.5)
            content()
        }
    }

    private func errorBanner(_ msg: String) -> some View {
        Text(msg)
            .font(.system(size: 13))
            .foregroundStyle(OuraTheme.Colors.dangerText)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(OuraTheme.Colors.dangerBg)
            .clipShape(RoundedRectangle(cornerRadius: OuraTheme.Radius.medium))
    }

    private static func autoSKU(from name: String) -> String {
        // Take up to 2 alphanumeric chars from each word, joined -- no overall cap, so every word
        // (including the last one) is represented.
        let words = name.uppercased().components(separatedBy: .whitespaces).filter { !$0.isEmpty }
        return words.map { String($0.filter { $0.isLetter || $0.isNumber }.prefix(2)) }.joined()
    }

    // MARK: — Load

    private func loadMaterials() async {
        guard !hasLoadedMaterials else { return }
        hasLoadedMaterials = true
        let mats = (try? await api.getMaterials()) ?? []
        allMaterials = mats.filter { !$0.isArchived }
        fabrics = allMaterials.filter { $0.category == .fabric }
    }

    // MARK: — Save: product only

    private func saveProductOnly() async {
        isSaving = true
        defer { isSaving = false }
        errorMsg = nil
        do {
            let product = try await api.createProduct(
                name: productName.trimmingCharacters(in: .whitespaces),
                sku: sku.trimmingCharacters(in: .whitespaces).isEmpty ? nil : sku.trimmingCharacters(in: .whitespaces),
                category: selectedCategory
            )
            for size in selectedSizes {
                _ = try await api.createProductSize(sku: product.sku, sizeLabel: size)
            }
            onCreatedWithoutRecipe?(product)
            dismiss()
        } catch let e as APIError { errorMsg = e.errorDescription }
        catch { errorMsg = error.localizedDescription }
    }

    // MARK: — Save: product + recipe

    private func saveProductAndRecipe() async {
        let completedSizes = selectedSizes.filter { sizeIsComplete($0) }
        guard !completedSizes.isEmpty else {
            errorMsg = "Isi dimensi kain untuk setidaknya satu ukuran."; return
        }

        let incomplComps = selectedComponentIds.filter { id in (componentQtys[id] ?? 0) <= 0 }
        if !incomplComps.isEmpty {
            let names = incomplComps.compactMap { id in allMaterials.first { $0.id == id }?.name }.joined(separator: ", ")
            errorMsg = "Isi jumlah untuk: \(names)"
            return
        }
        guard (laborMinutes ?? 0) > 0 else { errorMsg = "Isi estimasi waktu kerja (menit)."; return }

        isSaving = true
        defer { isSaving = false }
        errorMsg = nil

        do {
            // 1. Create product
            let product = try await api.createProduct(
                name: productName.trimmingCharacters(in: .whitespaces),
                sku: sku.trimmingCharacters(in: .whitespaces).isEmpty ? nil : sku.trimmingCharacters(in: .whitespaces),
                category: selectedCategory
            )

            // 2. Create all base sizes
            var sizeDetails: [ProductSizeDetail] = []
            for label in selectedSizes {
                let detail = try await api.createProductSize(sku: product.sku, sizeLabel: label)
                sizeDetails.append(detail)
            }

            let components = selectedComponentIds.map { matId in
                CreatePatternSpecRequest.ComponentInput(
                    materialId: matId,
                    qtyPerUnit: componentQtys[matId] ?? 0
                )
            }

            // 3. Create specs for each completed size
            for sizeLabel in completedSizes {
                guard let baseSize = sizeDetails.first(where: { $0.sizeLabel == sizeLabel }) else { continue }

                if !isFabricVariant {
                    // All fabrics in one spec linked to base size
                    let fabricInputs = selectedFabricIds.map { fabId in
                        CreatePatternSpecRequest.FabricInput(
                            materialId: fabId,
                            cutLengthCm: fabricLengths[sizeLabel]?[fabId] ?? 0,
                            cutWidthCm: fabricWidths[sizeLabel]?[fabId] ?? 0,
                            rotationAllowed: fabricRotations[sizeLabel]?[fabId] ?? true
                        )
                    }
                    let req = CreatePatternSpecRequest(
                        productSizeId: baseSize.id,
                        fabrics: fabricInputs,
                        estLaborMinutes: laborMinutes ?? 0,
                        components: components
                    )
                    _ = try await api.createOrUpdatePatternSpec(req)
                } else {
                    // One fabric variant size + spec per fabric
                    for fabId in selectedFabricIds {
                        guard let fabric = fabrics.first(where: { $0.id == fabId }) else { continue }
                        let variantSize = try await api.createProductSize(
                            sku: product.sku,
                            sizeLabel: sizeLabel,
                            fabricVariantName: fabric.name
                        )
                        let fabricInput = CreatePatternSpecRequest.FabricInput(
                            materialId: fabId,
                            cutLengthCm: fabricLengths[sizeLabel]?[fabId] ?? 0,
                            cutWidthCm: fabricWidths[sizeLabel]?[fabId] ?? 0,
                            rotationAllowed: fabricRotations[sizeLabel]?[fabId] ?? true
                        )
                        let req = CreatePatternSpecRequest(
                            productSizeId: variantSize.id,
                            fabrics: [fabricInput],
                            estLaborMinutes: laborMinutes ?? 0,
                            components: components
                        )
                        _ = try await api.createOrUpdatePatternSpec(req)
                    }
                }
            }
            dismiss()
        } catch let e as APIError { errorMsg = e.errorDescription }
        catch { errorMsg = error.localizedDescription }
    }
}

// MARK: — TextField style

private extension View {
    func fieldStyle() -> some View {
        self
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(OuraTheme.Colors.surfaceSheet)
            .clipShape(RoundedRectangle(cornerRadius: OuraTheme.Radius.medium))
            .overlay(RoundedRectangle(cornerRadius: OuraTheme.Radius.medium).stroke(OuraTheme.Colors.border, lineWidth: 1))
    }
}

