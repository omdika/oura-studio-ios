import SwiftUI
import PhotosUI

// MARK: - Size label ordering (shared with ProdukListView's own size-group sort)

// Canonical XS→XXL progression. Labels outside this set (custom sizes like "Free Size", "32",
// "One Size") sort alphabetically after all recognized sizes rather than before/interleaved.
private let sizeLabelOrder: [String] = ["XXS", "XS", "S", "M", "L", "XL", "XXL", "XXXL"]

func sizeLabelSortKey(_ label: String) -> (Int, String) {
    if let idx = sizeLabelOrder.firstIndex(of: label.uppercased()) {
        return (idx, "")
    }
    return (sizeLabelOrder.count, label)
}

// MARK: - Shared group model

struct ProdukSizeGroup: Identifiable {
    let sizeLabel: String
    let variants: [ProductSizeDetail]
    public var id: String { sizeLabel }
    var totalStock: Int { variants.reduce(0) { $0 + $1.currentStockQty } }
    // Variants shown in UI. Falls back to null-fabric records when no explicit variants exist
    // (e.g. multi-fabric products whose ProductSize has fabricVariantName = null).
    var displayVariants: [ProductSizeDetail] {
        let withFabric = variants.filter { $0.fabricVariantName != nil }
        return withFabric.isEmpty ? variants : withFabric
    }
    var isAnyHabis: Bool { displayVariants.contains { $0.currentStockQty == 0 } }
    var isAnyMenipis: Bool { displayVariants.contains { $0.isLowStock && $0.currentStockQty > 0 } }
    var lowestPrice: Double? {
        let basePrice = displayVariants.compactMap { $0.sellingPrice }.min()
        return basePrice  // harga dasar; penyesuaian event diterapkan di View layer via product.category
    }
    // Flags a size that's completely unconfigured — no stock and no price set on any variant —
    // e.g. right after "Simpan Tanpa Resep" before the user has filled anything in.
    var needsSetup: Bool { totalStock == 0 && lowestPrice == nil }
    var imageCount: Int { variants.compactMap { $0.images }.flatMap { $0 }.count }
}

func makeSizeGroups(from sizes: [ProductSizeDetail]) -> [ProdukSizeGroup] {
    Dictionary(grouping: sizes.filter { !$0.isArchived }, by: \.sizeLabel)
        .map { label, variants in
            ProdukSizeGroup(sizeLabel: label, variants: variants.sorted { $0.displayLabel < $1.displayLabel })
        }
        .sorted { sizeLabelSortKey($0.sizeLabel) < sizeLabelSortKey($1.sizeLabel) }
}

// MARK: - ProdukDetailView

struct ProdukDetailView: View {
    @EnvironmentObject private var api: APIService
    @EnvironmentObject private var tsplPrinterService: TSPLPrinterService
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    // Thermal Printer Settings (from AppStorage)
    @AppStorage("labelWidth") private var labelWidth: Double = 33.0
    @AppStorage("labelHeight") private var labelHeight: Double = 15.0
    @AppStorage("labelGap") private var labelGap: Double = 2.0
    @AppStorage("printerUUIDString") private var printerUUIDString: String = ""
    @AppStorage("printerName") private var printerName: String = ""

    @AppStorage("eventPriceAdjustmentActive") private var isEventActive: Bool = false
    @AppStorage("eventPriceAdjustmentScrunchie") private var eventAdjustmentScrunchie: Double = 0.0
    @AppStorage("eventPriceAdjustmentPouch") private var eventAdjustmentPouch: Double = 0.0
    @AppStorage("eventPriceAdjustmentAll") private var eventAdjustmentAll: Double = 0.0

    /// Penyesuaian harga berdasarkan kategori produk ini (scrunchie / pouch / all).
    private var eventAdjustmentForProduct: Double {
        guard isEventActive else { return 0.0 }
        switch product.category?.lowercased() {
        case "scrunchie": return eventAdjustmentScrunchie
        case "pouch":     return eventAdjustmentPouch
        default:          return eventAdjustmentAll
        }
    }

    @State private var isShowingPrintPreview: Bool = false

    let product: Product
    var onProductChanged: (() -> Void)? = nil

    @State private var sizes: [ProductSizeDetail] = []
    @State private var isLoading = true
    @State private var isEditingProduct = false
    @State private var editName: String = ""
    @State private var editCategory: String? = nil
    @State private var currentProduct: Product? = nil
    @State private var showAddSize = false
    @State private var showArchiveAlert = false
    @State private var errorMsg: String?
    @State private var isSavingProduct = false
    @State private var showBundlingSheet = false
    @State private var bundleDetail: BundleOut? = nil
    @State private var isLoadingBundle = false

    // v3.62: product-level gallery (max 9, index 0 = cover).
    @State private var gallery: [ProductImage] = []
    @State private var isGalleryLoading = false
    @State private var isGalleryUploading = false
    @State private var galleryPickerItems: [PhotosPickerItem] = []
    @State private var isGalleryPickerPresented = false
    @State private var galleryCameraImage: UIImage?
    @State private var showGalleryCamera = false
    @State private var showGallerySourceDialog = false
    @State private var galleryImageToDelete: ProductImage? = nil
    @State private var showGalleryDeleteConfirmation = false
    @State private var galleryViewerIndex = 0
    @State private var showGalleryViewer = false
    // v3.62: inline confirmation after gallery→variant assign.
    @State private var galleryNotice: String? = nil

    private var sizeGroups: [ProdukSizeGroup] { makeSizeGroups(from: sizes) }

    // iOS 16 workaround: push large -> large (list .large ke detail .large)
    // dengan ScrollView content hang di UINavigationBar large-title layout.
    // Semua detail lain sudah .inline. Double kondisi: iOS 16 paksa .inline,
    // iOS 17+ pertahankan .large seperti desain semula.
    private var detailTitleDisplayMode: NavigationBarItem.TitleDisplayMode {
        if #available(iOS 17, *) {
            return .large
        } else {
            return .inline
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: OuraTheme.Spacing.sectionGap) {
                headerCard
                gallerySection
                if (currentProduct ?? product).isBundle {
                    bundleContentSection
                } else {
                    sizesSection
                }
                if let err = errorMsg {
                    Text(err)
                        .font(.system(size: 13))
                        .foregroundStyle(OuraTheme.Colors.dangerText)
                        .padding(10)
                        .background(OuraTheme.Colors.dangerBg)
                        .clipShape(RoundedRectangle(cornerRadius: OuraTheme.Radius.medium))
                        .padding(.horizontal, OuraTheme.Spacing.horizontal)
                }
            }
            .padding(.top, 12)
            .padding(.bottom, 32)
        }
        .background(OuraTheme.Colors.background)
        .navigationTitle((currentProduct ?? product).name)
        .navigationBarTitleDisplayMode(detailTitleDisplayMode)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button {
                        let activeProduct = currentProduct ?? product
                        editName = activeProduct.name
                        editCategory = activeProduct.category
                        isEditingProduct = true
                    } label: {
                        Label("Ubah Detail Produk", systemImage: "pencil")
                    }
                    printButton // Call the helper function
                    Divider()
                    Button {
                        showBundlingSheet = true
                    } label: {
                        Label(
                            product.isBundle ? "Ubah Produk Bundling" : "Ubah jadi Produk Bundling",
                            systemImage: "square.fill.on.square.fill"
                        )
                    }
                    Divider()
                    Button(role: .destructive) {
                        showArchiveAlert = true
                    } label: {
                        Label("Arsipkan Produk", systemImage: "archivebox")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .foregroundStyle(OuraTheme.Colors.accent)
                }
            }
        }
        .task {
            currentProduct = product
            async let a: Void = loadSizes()
            async let b: Void = loadGallery()
            async let c: Void = loadBundle()
            _ = await (a, b, c)
        }
        .refreshable {
            await loadSizes()
            await loadGallery()
            await loadBundle()
        }
        .sheet(isPresented: $showAddSize, onDismiss: { Task { await loadSizes(); await loadBundle() } }) {
            AddSizeSheet(productSku: product.sku, existingSizes: sizes, productName: (currentProduct ?? product).name)
        }
        .sheet(isPresented: $showBundlingSheet, onDismiss: { Task { await loadSizes(); await loadBundle() } }) {
            TambahProdukBundlingSheet(
                product: currentProduct ?? product,
                onSaved: {
                    Task { await loadSizes(); await loadBundle() }
                }
            )
            .environmentObject(api)
        }
        .sheet(isPresented: $isEditingProduct) {
            NavigationStack {
                ZStack {
                    VStack(alignment: .leading, spacing: 20) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Nama Produk")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(OuraTheme.Colors.textTertiary)
                                .textCase(.uppercase)
                                .tracking(0.5)

                            TextField("Nama produk", text: $editName)
                                .font(.system(size: 15))
                                .foregroundStyle(OuraTheme.Colors.textPrimary)
                                .autocorrectionDisabled()
                                .fieldStyle()
                                .disabled(isSavingProduct)
                            Text("Nama akan tampil di daftar produk dan label QR.")
                                .font(.system(size: 12))
                                .foregroundStyle(OuraTheme.Colors.textTertiary)
                        }

                        VStack(alignment: .leading, spacing: 8) {
                            ChipSingleSelect(
                                label: "Kategori Produk (Shopee Mass Upload)",
                                selected: $editCategory,
                                options: [
                                    ("scrunchie", "Scrunchie (100146)"),
                                    ("pouch", "Pouch (101650)")
                                ]
                            )
                        }
                        .disabled(isSavingProduct)

                        if let err = errorMsg {
                            Text(err)
                                .font(.system(size: 13))
                                .foregroundStyle(OuraTheme.Colors.dangerText)
                                .padding(10)
                                .background(OuraTheme.Colors.dangerBg)
                                .clipShape(RoundedRectangle(cornerRadius: OuraTheme.Radius.medium))
                        }

                        Spacer()
                    }
                    .padding(24)
                    .background(OuraTheme.Colors.background)

                    if isSavingProduct {
                        ZStack {
                            Color.black.opacity(0.25).ignoresSafeArea()
                            VStack(spacing: 12) {
                                ProgressView().tint(OuraTheme.Colors.accent)
                                Text("Menyimpan...")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(OuraTheme.Colors.textSecondary)
                            }
                            .padding(20)
                            .background(OuraTheme.Colors.surfaceCard)
                            .clipShape(RoundedRectangle(cornerRadius: OuraTheme.Radius.medium))
                            .shadow(radius: 12)
                        }
                    }
                }
                .navigationTitle("Ubah Detail Produk")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Batal") { if !isSavingProduct { isEditingProduct = false } }
                            .foregroundStyle(OuraTheme.Colors.accent)
                            .disabled(isSavingProduct)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button {
                            Task { await saveProductChanges() }
                        } label: {
                            if isSavingProduct {
                                HStack(spacing: 6) {
                                    ProgressView().scaleEffect(0.8).tint(OuraTheme.Colors.accent)
                                    Text("Menyimpan...")
                                }
                            } else {
                                Text("Simpan")
                            }
                        }
                        .disabled(editName.trimmingCharacters(in: .whitespaces).isEmpty || isSavingProduct)
                        .foregroundStyle(OuraTheme.Colors.accent)
                    }
                }
                .interactiveDismissDisabled(isSavingProduct)
            }
            .presentationDetents([.medium])
        }
        .alert("Arsipkan \((currentProduct ?? product).name)?", isPresented: $showArchiveAlert) {
            Button("Arsipkan", role: .destructive) { Task { await archiveProduct() } }
            Button("Batal", role: .cancel) {}
        } message: {
            Text("Produk tidak akan muncul di daftar dan tidak bisa digunakan untuk transaksi baru.")
        }
        .sheet(isPresented: $isShowingPrintPreview) {
            PrintPreviewSheet(productName: (currentProduct ?? product).name, sizes: sizes)
                .environmentObject(tsplPrinterService)
        }
    }

    // MARK: - Header card

    private var headerCard: some View {
        let materialNames = Array(Set(sizes.compactMap { $0.fabricVariantName })).sorted()
        let activeProduct = currentProduct ?? product
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(activeProduct.name)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(OuraTheme.Colors.textPrimary)
                    if !materialNames.isEmpty {
                        Text(materialNames.joined(separator: ", "))
                            .font(.system(size: 13))
                            .foregroundStyle(OuraTheme.Colors.textSecondary)
                    }
                    HStack(spacing: 6) {
                        Text(product.sku)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(OuraTheme.Colors.textTertiary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(OuraTheme.Colors.border)
                            .clipShape(Capsule())
                        
                        if let cat = activeProduct.category, !cat.isEmpty {
                            Text(cat.capitalized)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(OuraTheme.Colors.accent)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(OuraTheme.Colors.accentLight)
                                .clipShape(Capsule())
                        }
                    }
                }
                Spacer()
            }
            Divider().overlay(OuraTheme.Colors.separator)
            HStack {
                infoCell("Jumlah Ukuran", value: "\(sizeGroups.count)")
                Spacer()
                let totalStock = sizes.reduce(0) { $0 + $1.currentStockQty }
                infoCell("Total Stok", value: "\(totalStock) pcs")
            }
        }
        .padding(OuraTheme.Spacing.cardPad)
        .ouraCard()
        .padding(.horizontal, OuraTheme.Spacing.horizontal)
    }

    private func infoCell(_ label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(OuraTheme.Colors.textTertiary)
            Text(value)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(OuraTheme.Colors.textPrimary)
        }
    }

    // MARK: - v3.62 Galeri Utama (max 9, index 0 = cover)

    private var gallerySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Galeri Utama")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(OuraTheme.Colors.textPrimary)
                Text("\(gallery.count)/9")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(OuraTheme.Colors.textTertiary)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(OuraTheme.Colors.border)
                    .clipShape(Capsule())
                Spacer()
                if gallery.count >= 9 {
                    Text("Penuh — hapus dulu")
                        .font(.system(size: 11))
                        .foregroundStyle(OuraTheme.Colors.warningText)
                }
            }
            if let notice = galleryNotice {
                Text(notice)
                    .font(.system(size: 12))
                    .foregroundStyle(OuraTheme.Colors.greenAccent)
            }
            if isGalleryLoading {
                HStack { Spacer(); ProgressView().tint(OuraTheme.Colors.accent); Spacer() }
                    .padding(.vertical, 16)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(Array(gallery.enumerated()), id: \.element.id) { idx, img in
                            ZStack(alignment: .topLeading) {
                                Button {
                                    galleryViewerIndex = idx
                                    showGalleryViewer = true
                                } label: {
                                    AsyncImage(url: URL(string: img.imageUrl)) { image in
                                        image.resizable().aspectRatio(contentMode: .fill)
                                    } placeholder: {
                                        ZStack { Color.gray.opacity(0.1); ProgressView() }
                                    }
                                    .frame(width: 80, height: 80)
                                    .clipShape(RoundedRectangle(cornerRadius: OuraTheme.Radius.small))
                                }
                                .buttonStyle(.plain)
                                .disabled(isGalleryUploading)
                                // v3.62: (...) menu top-trailing so it never covers flags.
                                .overlay(alignment: .topTrailing) {
                                    galleryMenu(img: img, idx: idx)
                                        .offset(x: 5, y: -5)
                                        .disabled(isGalleryUploading)
                                }
                                let wakilLabels = wakilLabelsByURL[img.imageUrl] ?? []
                                if (img.isCover || idx == 0) || !wakilLabels.isEmpty {
                                    VStack(alignment: .leading, spacing: 2) {
                                        if img.isCover || idx == 0 {
                                            Text("Cover")
                                                .font(.system(size: 9, weight: .bold))
                                                .foregroundStyle(.white)
                                                .padding(.horizontal, 6).padding(.vertical, 2)
                                                .background(OuraTheme.Colors.accent)
                                                .clipShape(Capsule())
                                        }
                                        ForEach(Array(wakilLabels.prefix(3)), id: \.self) { label in
                                            Text(label)
                                                .font(.system(size: 9, weight: .bold))
                                                .foregroundStyle(.white)
                                                .padding(.horizontal, 6).padding(.vertical, 2)
                                                .background(OuraTheme.Colors.blueAccent)
                                                .clipShape(Capsule())
                                        }
                                        if wakilLabels.count > 3 {
                                            Text("+\(wakilLabels.count - 3)")
                                                .font(.system(size: 9, weight: .bold))
                                                .foregroundStyle(.white)
                                                .padding(.horizontal, 6).padding(.vertical, 2)
                                                .background(OuraTheme.Colors.blueAccent)
                                                .clipShape(Capsule())
                                        }
                                    }
                                    .offset(x: 4, y: 4)
                                }
                            }
                        }
                        if isGalleryUploading {
                            ZStack { Color.gray.opacity(0.2); ProgressView() }
                                .frame(width: 80, height: 80)
                                .clipShape(RoundedRectangle(cornerRadius: OuraTheme.Radius.small))
                        }
                        Button {
                            showGallerySourceDialog = true
                        } label: {
                            VStack(spacing: 4) {
                                Image(systemName: "photo.badge.plus").font(.system(size: 18))
                                Text(gallery.isEmpty ? "Tambah Cover" : "Tambah")
                                    .font(.system(size: 10, weight: .medium))
                            }
                            .foregroundStyle(gallery.count >= 9 || isGalleryUploading ? OuraTheme.Colors.textDisabled : OuraTheme.Colors.accent)
                            .frame(width: 80, height: 80)
                            .background(OuraTheme.Colors.accentLight.opacity(0.3))
                            .clipShape(RoundedRectangle(cornerRadius: OuraTheme.Radius.small))
                            .overlay(
                                RoundedRectangle(cornerRadius: OuraTheme.Radius.small)
                                    .stroke(gallery.count >= 9 || isGalleryUploading ? OuraTheme.Colors.textDisabled : OuraTheme.Colors.accent, style: StrokeStyle(lineWidth: 1, dash: [4]))
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(gallery.count >= 9 || isGalleryUploading)
                        .accessibilityLabel("Tambah foto galeri utama")
                    }
                    .padding(.top, 4)
                    .padding(.horizontal, 4)
                }
                if gallery.isEmpty && !isGalleryUploading {
                    HStack(spacing: 8) {
                        Image(systemName: "photo.on.rectangle")
                            .foregroundStyle(OuraTheme.Colors.textTertiary)
                        Text("Belum ada galeri — foto pertama jadi cover Shopee")
                            .font(.system(size: 13))
                            .foregroundStyle(OuraTheme.Colors.textSecondary)
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .padding(OuraTheme.Spacing.cardPad)
        .ouraCard()
        .padding(.horizontal, OuraTheme.Spacing.horizontal)
        .confirmationDialog("Tambah Foto Galeri", isPresented: $showGallerySourceDialog, titleVisibility: .visible) {
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button("Ambil Foto") { showGalleryCamera = true }
            }
            Button("Pilih dari Galeri") { isGalleryPickerPresented = true }
            Button("Batal", role: .cancel) {}
        }
        .photosPicker(isPresented: $isGalleryPickerPresented, selection: $galleryPickerItems, maxSelectionCount: max(1, 9 - gallery.count), matching: .images)
        .sheet(isPresented: $showGalleryCamera) {
            CameraPicker(selectedImage: $galleryCameraImage).ignoresSafeArea()
        }
        .onChange(of: galleryPickerItems) { newItems in Task { await handleGallerySelection(newItems) } }
        .onChange(of: galleryCameraImage) { newImage in
            guard let img = newImage else { return }
            Task { await handleGalleryCapture(img) }
            galleryCameraImage = nil
        }
        .alert("Hapus Foto Galeri", isPresented: $showGalleryDeleteConfirmation, presenting: galleryImageToDelete) { img in
            Button("Hapus", role: .destructive) { Task { await deleteGalleryPhoto(img) } }
            Button("Batal", role: .cancel) {}
        } message: { _ in Text("Hapus foto ini dari galeri utama? Wakil per-size tidak ikut berubah.") }
        .fullScreenCover(isPresented: $showGalleryViewer) {
            if !gallery.isEmpty {
                ProductImageViewer(
                    images: gallery.map { ProductSizeImage(id: $0.id, productSizeId: $0.productId, imageUrl: $0.imageUrl, createdAt: $0.createdAt) },
                    initialIndex: min(galleryViewerIndex, gallery.count - 1),
                    allVariants: sizeGroups.flatMap { g in
                        g.displayVariants.map { (id: $0.id, label: $0.displayLabel) }
                    },
                    variantImageURLs: Dictionary(
                        uniqueKeysWithValues: sizes.map {
                            ($0.id, Set(($0.images ?? []).map { $0.imageUrl }))
                        }
                    ),
                    onToggleVariant: { sizeId, galleryImageId, shouldAssign in
                        showGalleryViewer = false
                        if let img = gallery.first(where: { $0.id == galleryImageId }) {
                            Task { await setGalleryVariantMembership(img, sizeId: sizeId, assign: shouldAssign) }
                        }
                    },
                    onSetCover: { galleryImageId in
                        showGalleryViewer = false
                        if let img = gallery.first(where: { $0.id == galleryImageId }) {
                            Task { await setGalleryCover(img) }
                        }
                    }
                )
            } else {
                Color.black.ignoresSafeArea()
            }
        }
    }

    private func loadGallery() async {
        isGalleryLoading = true
        defer { isGalleryLoading = false }
        gallery = (try? await api.getProductImages(sku: product.sku)) ?? []
    }

    // v3.62: image URL -> size labels memakai sbg Foto Shopee (wakil), terurut XS→XXL.
    private var wakilLabelsByURL: [String: [String]] {
        var map: [String: [String]] = [:]
        for s in sizes {
            guard let url = s.images?.first(where: { $0.isShopeeSelected == true })?.imageUrl else { continue }
            map[url, default: []].append(s.sizeLabel)
        }
        return map.mapValues { $0.sorted { sizeLabelSortKey($0) < sizeLabelSortKey($1) } }
    }

    private func handleGallerySelection(_ newItems: [PhotosPickerItem]) async {
        guard !newItems.isEmpty else { return }
        isGalleryUploading = true
        defer { isGalleryUploading = false }
        for item in newItems {
            guard gallery.count < 9,
                  let data = try? await item.loadTransferable(type: Data.self),
                  let uiImage = UIImage(data: data),
                  let compressed = ImageCompressor.compressToJPEG(image: uiImage) else { continue }
            do { _ = try await api.uploadProductImage(sku: product.sku, imageData: compressed) }
            catch { errorMsg = "Gagal mengunggah galeri: \(error.localizedDescription)"; break }
        }
        galleryPickerItems = []
        await loadGallery()
    }

    private func handleGalleryCapture(_ image: UIImage) async {
        isGalleryUploading = true
        defer { isGalleryUploading = false }
        guard gallery.count < 9,
              let compressed = ImageCompressor.compressToJPEG(image: image) else {
            errorMsg = gallery.count >= 9 ? "Galeri penuh (maks 9 foto)" : "Gagal mengompresi gambar."
            return
        }
        do { _ = try await api.uploadProductImage(sku: product.sku, imageData: compressed) }
        catch { errorMsg = "Gagal mengunggah galeri: \(error.localizedDescription)" }
        await loadGallery()
    }

    private func setGalleryCover(_ img: ProductImage) async {
        do { _ = try await api.patchProductImage(sku: product.sku, imageId: img.id, isCover: true) }
        catch { errorMsg = "Gagal jadikan cover: \(error.localizedDescription)" }
        await loadGallery()
    }

    private func moveGallery(_ img: ProductImage, to target: Int) async {
        do { _ = try await api.patchProductImage(sku: product.sku, imageId: img.id, sortOrder: target) }
        catch { errorMsg = "Gagal mengurutkan galeri: \(error.localizedDescription)" }
        await loadGallery()
    }

    private func deleteGalleryPhoto(_ img: ProductImage) async {
        do { try await api.deleteProductImage(sku: product.sku, imageId: img.id) }
        catch { errorMsg = "Gagal menghapus galeri: \(error.localizedDescription)" }
        await loadGallery()
    }

    // v3.62: (...) menu top-trailing so it never covers flags.
    @ViewBuilder
    private func galleryMenu(img: ProductImage, idx: Int) -> some View {
        Menu {
            if idx != 0 {
                Button { Task { await setGalleryCover(img) } } label: {
                    Label("Jadikan Cover", systemImage: "star.fill")
                }
            }
            // Salin/keluarkan foto galeri ke/dari varian (checkmark = sudah ada).
            Menu {
                ForEach(sizeGroups) { group in
                    if group.displayVariants.count == 1,
                       let v = group.displayVariants.first {
                        galleryVariantToggleRow(gallery: img, variant: v)
                    } else {
                        Menu(group.sizeLabel) {
                            ForEach(group.displayVariants) { v in
                                galleryVariantToggleRow(gallery: img, variant: v)
                            }
                        }
                    }
                }
            } label: {
                Label("Masukkan ke Varian", systemImage: "photo.badge.plus")
            }
            .disabled(sizeGroups.isEmpty)
            if idx > 0 {
                Button { Task { await moveGallery(img, to: idx - 1) } } label: {
                    Label("Geser Kiri", systemImage: "arrow.left")
                }
            }
            if idx < gallery.count - 1 {
                Button { Task { await moveGallery(img, to: idx + 1) } } label: {
                    Label("Geser Kanan", systemImage: "arrow.right")
                }
            }
            Button(role: .destructive) {
                galleryImageToDelete = img
                showGalleryDeleteConfirmation = true
            } label: {
                Label("Hapus", systemImage: "trash")
            }
        } label: {
            Image(systemName: "ellipsis.circle.fill")
                .foregroundStyle(.white)
                .background(Color.black.opacity(0.5).clipShape(Circle()))
        }
    }

    // v3.62: salin foto galeri ke varian size + jadikan Foto Shopee,
    // atau keluarkan lagi (tap ulang varian ber-checkmark).
    @ViewBuilder
    private func galleryVariantToggleRow(gallery img: ProductImage, variant v: ProductSizeDetail) -> some View {
        let contains = (v.images ?? []).contains(where: { $0.imageUrl == img.imageUrl })
        Button {
            Task { await setGalleryVariantMembership(img, sizeId: v.id, assign: !contains) }
        } label: {
            if contains { Label(v.displayLabel, systemImage: "checkmark") }
            else { Label(v.displayLabel, systemImage: "photo.badge.plus") }
        }
    }

    private func setGalleryVariantMembership(_ img: ProductImage, sizeId: UUID, assign: Bool) async {
        galleryNotice = nil
        do {
            if assign {
                _ = try await api.assignGalleryImageToSize(sku: product.sku, sizeId: sizeId, galleryImageId: img.id)
                async let a: Void = loadSizes(quiet: true)
                async let b: Void = loadGallery()
                _ = await (a, b)
                galleryNotice = "Foto masuk ke varian + jadi Foto Shopee"
            } else {
                let target = sizes.first(where: { $0.id == sizeId })
                let matches = (target?.images ?? []).filter { $0.imageUrl == img.imageUrl }
                for m in matches {
                    try await api.deleteProductSizeImage(sku: product.sku, sizeId: sizeId, imageId: m.id)
                }
                await loadSizes(quiet: true)
                galleryNotice = "Foto dihapus dari varian \(target?.displayLabel ?? "tersebut")"
            }
        } catch {
            errorMsg = assign
                ? "Gagal memasukkan ke varian: \(error.localizedDescription)"
                : "Gagal menghapus dari varian: \(error.localizedDescription)"
        }
    }

    // MARK: - Bundle section (v3.96)

    private var bundleContentSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Isi Paket Bundling")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(OuraTheme.Colors.textPrimary)
                Spacer()
                Button {
                    showBundlingSheet = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "pencil")
                        Text("Ubah Bundling")
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(OuraTheme.Colors.accent)
                }
                .buttonStyle(.plain)
            }

            if let bundle = bundleDetail {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Perkiraan Harga Jual Paket")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(OuraTheme.Colors.textSecondary)
                        Spacer()
                        Text(bundleEffectivePrice.rupiahFormatted)
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(OuraTheme.Colors.accent)
                    }
                    HStack {
                        Text("Biaya Pengemasan")
                            .font(.system(size: 13))
                            .foregroundStyle(OuraTheme.Colors.textSecondary)
                        Spacer()
                        Text(bundle.packagingCost.rupiahFormatted)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(OuraTheme.Colors.textPrimary)
                    }
                    HStack {
                        Text("Stok Paket Tersedia")
                            .font(.system(size: 13))
                            .foregroundStyle(OuraTheme.Colors.textSecondary)
                        Spacer()
                        Text("\(bundleStock) paket")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(OuraTheme.Colors.accent)
                    }

                    Divider().overlay(OuraTheme.Colors.separator)

                    Text("Anggota Paket (Detail):")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(OuraTheme.Colors.textTertiary)
                        .textCase(.uppercase)

                    if bundle.items.isEmpty {
                        Text("Belum ada anggota paket.")
                            .font(.system(size: 13))
                            .foregroundStyle(OuraTheme.Colors.textSecondary)
                    } else {
                        ForEach(bundle.items, id: \.bundleItemId) { item in
                            let baseP = item.sellingPrice ?? 0
                            let adj = eventAdjustment(for: item.productCategory, sizeLabel: item.sizeLabel)
                            let unitP = baseP + adj
                            let subP = unitP * Double(item.qtyPerPack)

                            VStack(alignment: .leading, spacing: 3) {
                                HStack(alignment: .top) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.productName)
                                            .font(.system(size: 14, weight: .bold))
                                            .foregroundStyle(OuraTheme.Colors.textPrimary)
                                        Text("Varian: \(item.sizeLabel)\(item.fabricVariantName.map { " · \($0)" } ?? "")")
                                            .font(.system(size: 12, weight: .medium))
                                            .foregroundStyle(OuraTheme.Colors.textSecondary)
                                    }
                                    Spacer()
                                    VStack(alignment: .trailing, spacing: 2) {
                                        Text(subP.rupiahFormatted)
                                            .font(.system(size: 14, weight: .bold))
                                            .foregroundStyle(OuraTheme.Colors.textPrimary)
                                        Text("× \(item.qtyPerPack) / paket")
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(OuraTheme.Colors.accent)
                                    }
                                }
                                HStack {
                                    Text("Harga satuan: \(unitP.rupiahFormatted)")
                                        .font(.system(size: 11))
                                        .foregroundStyle(OuraTheme.Colors.textTertiary)
                                    Spacer()
                                    Text("Stok: \(item.currentStockQty) pcs")
                                        .font(.system(size: 11))
                                        .foregroundStyle(OuraTheme.Colors.textTertiary)
                                }
                            }
                            .padding(.vertical, 6)
                            if item.bundleItemId != bundle.items.last?.bundleItemId {
                                Divider().overlay(OuraTheme.Colors.separator.opacity(0.5))
                            }
                        }
                    }
                }
            } else if isLoadingBundle {
                HStack { Spacer(); ProgressView(); Spacer() }
                    .padding(.vertical, 20)
            } else {
                Text("Gagal memuat detail bundling.")
                    .font(.system(size: 13))
                    .foregroundStyle(OuraTheme.Colors.textSecondary)
            }
        }
        .padding(OuraTheme.Spacing.cardPad)
        .ouraCard()
        .padding(.horizontal, OuraTheme.Spacing.horizontal)
    }

    private var bundleStock: Int {
        guard let items = bundleDetail?.items, !items.isEmpty else { return 0 }
        return items.reduce(Int.max) { current, item in
            let availablePerPack = item.currentStockQty / max(item.qtyPerPack, 1)
            return min(current, availablePerPack)
        }
    }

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

    private var bundleEffectivePrice: Double {
        guard let bundle = bundleDetail else { return 0 }
        let membersTotal = bundle.items.reduce(0.0) { sum, item in
            let base = item.sellingPrice ?? 0
            let adj = eventAdjustment(for: item.productCategory, sizeLabel: item.sizeLabel)
            return sum + (base + adj) * Double(item.qtyPerPack)
        }
        return membersTotal + bundle.packagingCost
    }

    private func loadBundle() async {
        guard (currentProduct ?? product).isBundle else { return }
        isLoadingBundle = true
        bundleDetail = try? await api.getProductBundle(sku: product.sku)
        isLoadingBundle = false
    }

    private var sizesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                OuraSectionHeader(title: "Ukuran")
                    .padding(.horizontal, OuraTheme.Spacing.horizontal)
                Spacer()
                Button {
                    showAddSize = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                            .font(.system(size: 12, weight: .semibold))
                        Text("Tambah Ukuran")
                            .font(.system(size: 13, weight: .medium))
                    }
                    .foregroundStyle(OuraTheme.Colors.accent)
                }
                .buttonStyle(.plain)
                .padding(.trailing, OuraTheme.Spacing.horizontal)
            }

            if isLoading {
                ProgressView().frame(maxWidth: .infinity).padding()
            } else if sizeGroups.isEmpty {
                Text("Belum ada ukuran")
                    .font(.system(size: 14))
                    .foregroundStyle(OuraTheme.Colors.textTertiary)
                    .padding()
                    .frame(maxWidth: .infinity)
                    .ouraCard()
                    .padding(.horizontal, OuraTheme.Spacing.horizontal)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(sizeGroups.enumerated()), id: \.element.id) { idx, group in
                        NavigationLink(destination: ProdukSizeGroupView(product: product, sizeLabel: group.sizeLabel, onProductChanged: onProductChanged)) {
                            SizeGroupRow(group: group, productCategory: currentProduct?.category ?? product.category)
                        }
                        .buttonStyle(.plain)
                        if idx < sizeGroups.count - 1 {
                            Divider()
                                .padding(.leading, 16)
                                .overlay(OuraTheme.Colors.separator)
                        }
                    }
                }
                .ouraCard()
                .padding(.horizontal, OuraTheme.Spacing.horizontal)
            }
        }
    }

    // MARK: - Actions

    private func loadSizes(quiet: Bool = false) async {
        if !quiet { isLoading = true }
        // Pass known product name to skip extra GET /products?page=1&limit=500 inside APIService.
        var fetchedSizes = (try? await api.getProductSizes(sku: product.sku, productName: (currentProduct ?? product).name)) ?? []
        
        let activeProduct = currentProduct ?? product
        if activeProduct.isBundle && fetchedSizes.isEmpty {
            let calcPrice = bundleEffectivePrice
            if let sizeDetail = try? await api.createProductSize(
                sku: product.sku,
                sizeLabel: "Paket"
            ) {
                if calcPrice > 0 {
                    _ = try? await api.patchProductSize(
                        sku: product.sku,
                        sizeId: sizeDetail.id,
                        PatchProductSizeRequest(sellingPrice: calcPrice)
                    )
                }
            }
            fetchedSizes = (try? await api.getProductSizes(sku: product.sku, productName: activeProduct.name)) ?? []
        }
        
        sizes = fetchedSizes
        if !quiet { isLoading = false }
    }

    private func saveProductChanges() async {
        guard !editName.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        isSavingProduct = true; errorMsg = nil
        defer { isSavingProduct = false }
        do {
            let updated = try await api.patchProduct(
                sku: product.sku,
                name: editName.trimmingCharacters(in: .whitespaces),
                category: editCategory
            )
            QRCatalogStore.shared.invalidate()
            currentProduct = updated
            onProductChanged?()
            isEditingProduct = false
        } catch let e as APIError { errorMsg = e.errorDescription }
        catch { errorMsg = error.localizedDescription }
    }

    private var printButton: some View {
        Button {
            isShowingPrintPreview = true
        } label: {
            Label("Cetak Label", systemImage: "printer")
        }
    }

    private func archiveProduct() async {
        do {
            let activeProduct = currentProduct ?? product
            if activeProduct.isBundle {
                if let bundle = try? await api.getProductBundle(sku: product.sku),
                   let sizes = try? await api.getProductSizes(sku: product.sku),
                   let pkgSize = sizes.first(where: { $0.sizeLabel == "Paket" }),
                   pkgSize.currentStockQty > 0 {
                    let currentPkgQty = pkgSize.currentStockQty
                    _ = try? await api.adjustStock(sku: product.sku, sizeId: pkgSize.id, qty: -currentPkgQty, reason: "Pengembalian stok arsip bundling")
                    for item in bundle.items {
                        let returnQty = currentPkgQty * item.qtyPerPack
                        _ = try? await api.adjustStock(sku: item.productName, sizeId: item.productSizeId, qty: returnQty, reason: "Pengembalian stok dari arsip bundling: \(activeProduct.name)")
                    }
                }
            }
            try await api.archiveProduct(sku: product.sku, currentName: activeProduct.name)
            onProductChanged?()
            dismiss()
        } catch let e as APIError { errorMsg = e.errorDescription }
        catch { errorMsg = error.localizedDescription }
    }
}

// MARK: - Size group row (used in ProdukDetailView sizesSection)

private struct SizeGroupRow: View {
    @EnvironmentObject private var appState: AppState
    @AppStorage("eventPriceAdjustmentActive") private var isEventActive: Bool = false
    @AppStorage("eventPriceAdjustmentScrunchie") private var eventAdjustmentScrunchie: Double = 0.0
    @AppStorage("eventPriceAdjustmentPouch") private var eventAdjustmentPouch: Double = 0.0
    @AppStorage("eventPriceAdjustmentAll") private var eventAdjustmentAll: Double = 0.0

    let group: ProdukSizeGroup
    var productCategory: String? = nil

    /// Penyesuaian harga berdasarkan kategori + ukuran dalam grup ini.
    /// Pouch: nominal Pouch saja (tidak ada intercept per ukuran).
    private var eventAdjustmentForGroup: Double {
        let category: String? = productCategory ?? {
            if let id = group.variants.first?.productId {
                return appState.productCategoryById[id] ?? nil
            }
            return nil
        }()
        return EventPriceAdjustmentHelper.adjustment(
            forCategory: category,
            sizeLabel: group.sizeLabel,
            isActive: isEventActive,
            scrunchie: eventAdjustmentScrunchie,
            pouch: eventAdjustmentPouch,
            all: eventAdjustmentAll)
    }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(group.sizeLabel)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(OuraTheme.Colors.textPrimary)
                    if group.needsSetup {
                        Image(systemName: "star.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(OuraTheme.Colors.warningText)
                    }
                    if group.imageCount > 0 {
                        HStack(spacing: 3) {
                            Image(systemName: "camera.fill")
                                .font(.system(size: 8))
                            Text("\(group.imageCount)")
                                .font(.system(size: 8, weight: .bold))
                        }
                        .foregroundStyle(OuraTheme.Colors.accent)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(OuraTheme.Colors.accentLight.opacity(0.4))
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                    }
                    if group.isAnyHabis {
                        OuraTag(text: "Habis",
                                color: OuraTheme.Colors.dangerText,
                                bg: OuraTheme.Colors.dangerBg)
                    } else if group.isAnyMenipis {
                        OuraTag(text: "Menipis",
                                color: OuraTheme.Colors.warningText,
                                bg: OuraTheme.Colors.warningBg)
                    }
                }
                Text(group.displayVariants.count == 1
                     ? (group.displayVariants.first?.fabricVariantName ?? "1 varian")
                     : "\(group.displayVariants.count) varian kain")
                    .font(.system(size: 12))
                    .foregroundStyle(OuraTheme.Colors.textSecondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 3) {
                if let basePrice = group.lowestPrice {
                    Text((basePrice + eventAdjustmentForGroup).rupiahFormatted)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(OuraTheme.Colors.textPrimary)
                    if isEventActive, eventAdjustmentForGroup > 0 {
                        Text("Event +\(eventAdjustmentForGroup.rupiahFormatted)")
                            .font(.system(size: 9))
                            .foregroundStyle(OuraTheme.Colors.accent)
                    }
                } else {
                    Text("Belum ada harga")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(OuraTheme.Colors.warningText)
                }
                HStack(spacing: 4) {
                    Text("\(group.totalStock) pcs")
                        .font(.system(size: 11))
                        .foregroundStyle(OuraTheme.Colors.textTertiary)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10))
                        .foregroundStyle(OuraTheme.Colors.textTertiary)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
    }
}

// MARK: - Variant row (used in ProdukSizeGroupView)

struct ProdukVariantRow: View {
    @EnvironmentObject private var appState: AppState
    @AppStorage("eventPriceAdjustmentActive") private var isEventActive: Bool = false
    @AppStorage("eventPriceAdjustmentScrunchie") private var eventAdjustmentScrunchie: Double = 0.0
    @AppStorage("eventPriceAdjustmentPouch") private var eventAdjustmentPouch: Double = 0.0
    @AppStorage("eventPriceAdjustmentAll") private var eventAdjustmentAll: Double = 0.0

    let size: ProductSizeDetail
    var productCategory: String? = nil

    /// Ambil kategori produk dari pass-through atau kamus AppState; fallback "all" jika belum ada.
    /// Pouch: nominal Pouch saja (tidak ada intercept per ukuran).
    private var eventAdjustmentForSize: Double {
        let category = productCategory ?? appState.productCategoryById[size.productId] ?? nil
        return EventPriceAdjustmentHelper.adjustment(
            forCategory: category,
            sizeLabel: size.sizeLabel,
            isActive: isEventActive,
            scrunchie: eventAdjustmentScrunchie,
            pouch: eventAdjustmentPouch,
            all: eventAdjustmentAll)
    }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text([size.fabricVariantName, size.sizeLabel].compactMap { $0 }.joined(separator: " · "))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(OuraTheme.Colors.textPrimary)
                    if let images = size.images, !images.isEmpty {
                        HStack(spacing: 3) {
                            Image(systemName: "camera.fill")
                                .font(.system(size: 8))
                            Text("\(images.count)")
                                .font(.system(size: 8, weight: .bold))
                        }
                        .foregroundStyle(OuraTheme.Colors.accent)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(OuraTheme.Colors.accentLight.opacity(0.4))
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                    }
                    if size.isLowStock {
                        OuraTag(
                            text: size.currentStockQty == 0 ? "Habis" : "Menipis",
                            color: size.currentStockQty == 0 ? OuraTheme.Colors.dangerText : OuraTheme.Colors.warningText,
                            bg:    size.currentStockQty == 0 ? OuraTheme.Colors.dangerBg   : OuraTheme.Colors.warningBg
                        )
                    }
                }
                HStack(spacing: 6) {
                    if let hpp = size.latestHppBreakdown {
                        Text("HPP \(hpp.total.rupiahFormatted)")
                            .font(.system(size: 12))
                            .foregroundStyle(OuraTheme.Colors.textSecondary)
                    }
                    if let margin = size.marginPct {
                        Text("·").foregroundStyle(OuraTheme.Colors.textTertiary)
                        Text(String(format: "%.0f%% margin", margin * 100 as Double))
                            .font(.system(size: 12))
                            .foregroundStyle(margin >= 0.3 ? OuraTheme.Colors.greenAccent : OuraTheme.Colors.warningText)
                    }
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 3) {
                if let price = size.sellingPrice {
                    let displayedPrice = price + (isEventActive ? eventAdjustmentForSize : 0)
                    Text(displayedPrice.rupiahFormatted)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(OuraTheme.Colors.textPrimary)
                    if isEventActive, eventAdjustmentForSize > 0 {
                        Text("Event +\(eventAdjustmentForSize.rupiahFormatted)")
                            .font(.system(size: 9))
                            .foregroundStyle(OuraTheme.Colors.accent)
                    }
                }
                Text("\(size.currentStockQty) pcs")
                    .font(.system(size: 11))
                    .foregroundStyle(OuraTheme.Colors.textTertiary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
    }
}

// MARK: - ProdukSizeGroupView

struct ProdukSizeGroupView: View {
    @EnvironmentObject private var api: APIService

    let product: Product
    let sizeLabel: String
    var onProductChanged: (() -> Void)? = nil

    @State private var variants: [ProductSizeDetail] = []
    @State private var isLoading = true
    @State private var showAddVariant = false
    @State private var errorMsg: String?

    private var totalStock: Int { variants.reduce(0) { $0 + $1.currentStockQty } }
    // Only show variants that have an explicit fabric — null-fabric sizes are placeholder records
    // that look confusing in this view (they render as "L | 0 pcs" inside the "L" group page).
    private var displayedVariants: [ProductSizeDetail] {
        let withFabric = variants.filter { $0.fabricVariantName != nil }
        return withFabric.isEmpty ? variants : withFabric
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: OuraTheme.Spacing.sectionGap) {
                aggregateCard
                variantsSection
                if let err = errorMsg {
                    Text(err)
                        .font(.system(size: 13))
                        .foregroundStyle(OuraTheme.Colors.dangerText)
                        .padding(10)
                        .background(OuraTheme.Colors.dangerBg)
                        .clipShape(RoundedRectangle(cornerRadius: OuraTheme.Radius.medium))
                        .padding(.horizontal, OuraTheme.Spacing.horizontal)
                }
            }
            .padding(.top, 12)
            .padding(.bottom, 32)
        }
        .background(OuraTheme.Colors.background)
        .navigationTitle("\(product.name) · \(sizeLabel)")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .sheet(isPresented: $showAddVariant, onDismiss: { Task { await load() } }) {
            AddSizeSheet(
                productSku: product.sku,
                existingSizes: variants,
                prefilledSizeLabel: sizeLabel,
                productName: product.name
            )
        }
    }

    private var aggregateCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(product.name)
                        .font(.system(size: 13))
                        .foregroundStyle(OuraTheme.Colors.textSecondary)
                    Text(sizeLabel)
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(OuraTheme.Colors.textPrimary)
                }
                Spacer()
                Text(product.sku)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(OuraTheme.Colors.textTertiary)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(OuraTheme.Colors.border).clipShape(Capsule())
            }
            Divider().overlay(OuraTheme.Colors.separator)
            HStack {
                groupInfoCell("Varian Kain", value: "\(displayedVariants.count)")
                Spacer()
                groupInfoCell("Total Stok", value: "\(totalStock) pcs")
            }
        }
        .padding(OuraTheme.Spacing.cardPad)
        .ouraCard()
        .padding(.horizontal, OuraTheme.Spacing.horizontal)
    }

    private func groupInfoCell(_ label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.system(size: 11)).foregroundStyle(OuraTheme.Colors.textTertiary)
            Text(value).font(.system(size: 15, weight: .semibold)).foregroundStyle(OuraTheme.Colors.textPrimary)
        }
    }

    private var variantsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                OuraSectionHeader(title: "Varian Kain")
                    .padding(.horizontal, OuraTheme.Spacing.horizontal)
                Spacer()
                Button {
                    showAddVariant = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus").font(.system(size: 12, weight: .semibold))
                        Text("Tambah Varian").font(.system(size: 13, weight: .medium))
                    }
                    .foregroundStyle(OuraTheme.Colors.accent)
                }
                .buttonStyle(.plain)
                .padding(.trailing, OuraTheme.Spacing.horizontal)
            }

            if isLoading {
                ProgressView().frame(maxWidth: .infinity).padding()
            } else if displayedVariants.isEmpty {
                Text("Belum ada varian kain")
                    .font(.system(size: 14))
                    .foregroundStyle(OuraTheme.Colors.textTertiary)
                    .padding()
                    .frame(maxWidth: .infinity)
                    .ouraCard()
                    .padding(.horizontal, OuraTheme.Spacing.horizontal)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(displayedVariants.enumerated()), id: \.element.id) { idx, variant in
                        NavigationLink(destination: ProdukSizeDetailView(productSize: variant, productCategory: product.category, onProductChanged: onProductChanged)) {
                            ProdukVariantRow(size: variant, productCategory: product.category)
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                Task { await archiveVariant(variant) }
                            } label: {
                                Label("Arsip", systemImage: "archivebox")
                            }
                        }
                        if idx < displayedVariants.count - 1 {
                            Divider()
                                .padding(.leading, 16)
                                .overlay(OuraTheme.Colors.separator)
                        }
                    }
                }
                .ouraCard()
                .padding(.horizontal, OuraTheme.Spacing.horizontal)
            }
        }
    }

    private func load() async {
        isLoading = true
        let all = (try? await api.getProductSizes(sku: product.sku, productName: product.name)) ?? []
        variants = all.filter { !$0.isArchived && $0.sizeLabel == sizeLabel }
        isLoading = false
    }

    private func archiveVariant(_ v: ProductSizeDetail) async {
        do {
            try await api.archiveProductSize(sku: product.sku, sizeId: v.id)
            variants.removeAll { $0.id == v.id }
            onProductChanged?()
        } catch let e as APIError { errorMsg = e.errorDescription }
        catch { errorMsg = error.localizedDescription }
    }
}

// MARK: - Add size / add variant sheet

struct AddSizeSheet: View {
    @EnvironmentObject private var api: APIService
    @Environment(\.dismiss) private var dismiss

    let productSku: String
    let existingSizes: [ProductSizeDetail]
    var prefilledSizeLabel: String? = nil
    // Optional display name to skip extra GET /products inside APIService.
    var productName: String? = nil

    @State private var sizeLabel: String = ""
    @State private var fabricVariantName: String = ""       // non-variant mode (free text)
    @State private var selectedFabricName: String? = nil    // variant mode: name of chosen fabric
    @State private var selectedSpecId: UUID? = nil          // variant mode: spec for stock deduction (nil = no deduction)
    @State private var availableSpecs: [PatternSpec] = []   // variant mode: specs for this product+size
    @State private var allFabrics: [Material] = []          // variant mode: all fabric materials in inventory
    @State private var initialStockQty: Double? = nil       // variant mode: optional initial stock
    @State private var manualCutWidthCm: Double? = nil      // variant mode, no recipe: cutting width per piece
    @State private var manualCutLengthCm: Double? = nil     // variant mode, no recipe: cutting length per piece
    @State private var showFabricPicker = false
    @State private var isLoadingData = false
    @State private var isSaving = false
    @State private var errorMsg: String?

    private var isVariantMode: Bool { prefilledSizeLabel != nil }

    private var canSave: Bool {
        let s = sizeLabel.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty else { return false }
        if isVariantMode {
            guard let name = selectedFabricName, !name.isEmpty else { return false }
            let alreadyExists = existingSizes.contains { $0.sizeLabel == s && $0.fabricVariantName == name }
            if alreadyExists {
                // Size pre-created (e.g., via TambahResepSheet); allow only when adding stock
                return (initialStockQty ?? 0) > 0
            }
            return true
        } else {
            let f = fabricVariantName.trimmingCharacters(in: .whitespaces)
            let fOpt: String? = f.isEmpty ? nil : f
            return !existingSizes.contains { $0.sizeLabel == s && $0.fabricVariantName == fOpt }
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                // Ukuran
                if isVariantMode {
                    Section {
                        HStack {
                            Text("Ukuran").foregroundStyle(OuraTheme.Colors.textSecondary)
                            Spacer()
                            Text(prefilledSizeLabel ?? "")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(OuraTheme.Colors.textPrimary)
                        }
                        .listRowBackground(OuraTheme.Colors.surfaceCard)
                    } header: { OuraSectionHeader(title: "Ukuran") }
                } else {
                    Section {
                        TextField("Ukuran (mis: S, M, L, XL)", text: $sizeLabel)
                            .autocorrectionDisabled()
                            .listRowBackground(OuraTheme.Colors.surfaceCard)
                    } header: { OuraSectionHeader(title: "Label Ukuran") }
                }

                // Jenis Kain
                if isVariantMode {
                    Section {
                        if isLoadingData {
                            HStack(spacing: 8) {
                                ProgressView()
                                Text("Memuat...").font(.system(size: 13)).foregroundStyle(OuraTheme.Colors.textSecondary)
                            }
                            .listRowBackground(OuraTheme.Colors.surfaceCard)
                        } else {
                            Button { showFabricPicker = true } label: {
                                HStack {
                                    if let name = selectedFabricName {
                                        Text(name)
                                            .font(.system(size: 15))
                                            .foregroundStyle(OuraTheme.Colors.textPrimary)
                                        Spacer()
                                        if selectedSpecId != nil {
                                            Image(systemName: "checkmark.circle.fill")
                                                .font(.system(size: 13))
                                                .foregroundStyle(OuraTheme.Colors.greenAccent)
                                        }
                                    } else {
                                        Text("Pilih kain...")
                                            .font(.system(size: 15))
                                            .foregroundStyle(OuraTheme.Colors.textTertiary)
                                        Spacer()
                                    }
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 12))
                                        .foregroundStyle(OuraTheme.Colors.textTertiary)
                                }
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(OuraTheme.Colors.surfaceCard)
                        }
                    } header: { OuraSectionHeader(title: "Jenis Kain") }
                      footer: {
                          if let name = selectedFabricName {
                              if selectedSpecId != nil {
                                  Text("\(name) ada di resep — stok bahan akan dikurangi otomatis.")
                              } else {
                                  Text("\(name) tidak ada di resep — isi dimensi potongan di bawah agar stok bahan dikurangi.")
                              }
                          }
                      }
                } else {
                    Section {
                        TextField("Jenis kain (opsional, mis: Satin Putih)", text: $fabricVariantName)
                            .autocorrectionDisabled()
                            .listRowBackground(OuraTheme.Colors.surfaceCard)
                    } header: { OuraSectionHeader(title: "Jenis Kain") }
                      footer: {
                          Text("Isi jika satu ukuran dibuat dengan beberapa jenis kain berbeda. Kombinasi ukuran + jenis kain harus unik.")
                      }
                }

                // Dimensi Potongan — only when no recipe (manual fabric deduction)
                if isVariantMode, selectedFabricName != nil, selectedSpecId == nil {
                    Section {
                        NumericInputField(label: "Lebar potongan (cm)", value: $manualCutWidthCm, unit: "cm")
                            .listRowBackground(OuraTheme.Colors.surfaceCard)
                        NumericInputField(label: "Panjang potongan (cm)", value: $manualCutLengthCm, unit: "cm")
                            .listRowBackground(OuraTheme.Colors.surfaceCard)
                    } header: { OuraSectionHeader(title: "Dimensi Potongan per Pcs") }
                      footer: {
                          Text("Opsional. Isi untuk mengurangi stok bahan otomatis. Jika tidak diisi, stok ditambah manual tanpa mengurangi bahan.")
                      }
                }

                // Stok Awal — shown whenever a fabric is selected in variant mode
                if isVariantMode, selectedFabricName != nil {
                    Section {
                        NumericInputField(label: "Jumlah (pcs)", value: $initialStockQty, unit: "pcs")
                            .listRowBackground(OuraTheme.Colors.surfaceCard)
                    } header: { OuraSectionHeader(title: "Stok Awal (opsional)") }
                      footer: {
                          if selectedSpecId != nil {
                              Text("Stok bahan akan dikurangi otomatis sesuai resep.")
                          } else if (manualCutWidthCm ?? 0) > 0 && (manualCutLengthCm ?? 0) > 0 {
                              Text("Stok bahan dikurangi sesuai dimensi di atas.")
                          } else {
                              Text("Stok ditambah manual — bahan tidak akan dikurangi.")
                          }
                      }
                }

                if let err = errorMsg {
                    Section {
                        Text(err).foregroundStyle(OuraTheme.Colors.dangerText)
                            .listRowBackground(OuraTheme.Colors.dangerBg)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(OuraTheme.Colors.background)
            .navigationTitle(isVariantMode ? "Tambah Varian Kain" : "Tambah Ukuran")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Batal") { dismiss() }.foregroundStyle(OuraTheme.Colors.accent)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Simpan") { Task { await save() } }
                        .foregroundStyle(canSave ? OuraTheme.Colors.accent : OuraTheme.Colors.textDisabled)
                        .disabled(!canSave || isSaving)
                }
            }
            .onAppear {
                if let prefill = prefilledSizeLabel {
                    sizeLabel = prefill
                    Task { await loadData() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .sheet(isPresented: $showFabricPicker) {
            FabricPickerSheet(
                fabrics: allFabrics,
                availableSpecs: availableSpecs,
                alreadyUsedFabricNames: usedFabricNames
            ) { fabricName, specId in
                selectedFabricName = fabricName
                selectedSpecId = specId
                if specId != nil { manualCutWidthCm = nil; manualCutLengthCm = nil }
            }
        }
    }

    private var usedFabricNames: Set<String> {
        let label = prefilledSizeLabel ?? sizeLabel
        return Set(existingSizes
            .filter { $0.sizeLabel == label }
            .compactMap { $0.fabricVariantName })
    }

    private var specFabrics: [Material] {
        let specMaterialIds = Set(availableSpecs.flatMap { $0.fabrics.map { $0.materialId } })
        return allFabrics.filter { specMaterialIds.contains($0.id) }
    }

    private func loadData() async {
        isLoadingData = true
        defer { isLoadingData = false }
        async let specsTask = api.getPatternSpecsForSize(productSku: productSku, sizeLabel: prefilledSizeLabel ?? "")
        async let matsTask  = api.getMaterials()
        availableSpecs = ((try? await specsTask) ?? []).filter { $0.productSku == productSku }
        allFabrics     = ((try? await matsTask) ?? []).filter { $0.category == .fabric }
    }

    private func save() async {
        isSaving = true; defer { isSaving = false }
        errorMsg = nil
        let s = sizeLabel.trimmingCharacters(in: .whitespaces)
        let fabricName: String? = isVariantMode
            ? selectedFabricName
            : { let f = fabricVariantName.trimmingCharacters(in: .whitespaces); return f.isEmpty ? nil : f }()
        do {
            // Reuse existing size if it was pre-created (e.g., by TambahResepSheet)
            let targetSize: ProductSizeDetail
            if let existing = existingSizes.first(where: { $0.sizeLabel == s && $0.fabricVariantName == fabricName }) {
                targetSize = existing
            } else {
                targetSize = try await api.createProductSize(sku: productSku, sizeLabel: s, fabricVariantName: fabricName, productName: productName)
            }
            if let qty = initialStockQty, qty > 0 {
                if let specId = selectedSpecId {
                    do {
                        _ = try await api.addStockFromBahan(sku: productSku, sizeId: targetSize.id, qty: Int(qty), specId: specId, productName: productName)
                    } catch APIError.serverError(404, _) {
                        // Spec found in picker but doesn't belong to this product on backend — fall back to plain stock add
                        _ = try await api.adjustStock(sku: productSku, sizeId: targetSize.id, qty: Int(qty), reason: "adjustment")
                    }
                } else if let mat = allFabrics.first(where: { $0.name == fabricName }),
                          let w = manualCutWidthCm, w > 0,
                          let l = manualCutLengthCm, l > 0 {
                    _ = try await api.addStockManual(sku: productSku, sizeId: targetSize.id, qty: Int(qty), materialId: mat.id, cutWidthCm: w, cutLengthCm: l, productName: productName)
                } else {
                    _ = try await api.adjustStock(sku: productSku, sizeId: targetSize.id, qty: Int(qty), reason: "adjustment")
                }
            }
            dismiss()
        } catch let e as APIError { errorMsg = e.errorDescription }
        catch { errorMsg = error.localizedDescription }
    }
}

// MARK: - Fabric picker bottom sheet

private struct FabricPickerSheet: View {
    let fabrics: [Material]
    let availableSpecs: [PatternSpec]
    var alreadyUsedFabricNames: Set<String> = []
    var allowAddNew: Bool = true
    let onSelect: (String, UUID?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var searchText: String = ""

    private var pickableFabrics: [Material] {
        fabrics.filter { !alreadyUsedFabricNames.contains($0.name) }
    }

    private var filteredFabrics: [Material] {
        if searchText.isEmpty { return pickableFabrics }
        return pickableFabrics.filter { $0.name.lowercased().contains(searchText.lowercased()) }
    }

    private func specId(for fabric: Material) -> UUID? {
        availableSpecs.first(where: { $0.fabrics.contains(where: { $0.materialId == fabric.id }) })?.id
    }

    private var showAddNew: Bool {
        guard allowAddNew else { return false }
        let q = searchText.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return false }
        if alreadyUsedFabricNames.contains(where: { $0.lowercased() == q.lowercased() }) { return false }
        return !fabrics.contains(where: { $0.name.lowercased() == q.lowercased() })
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Search bar
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 14))
                        .foregroundStyle(OuraTheme.Colors.textTertiary)
                    TextField("Cari kain...", text: $searchText)
                        .font(.system(size: 15))
                        .autocorrectionDisabled()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(OuraTheme.Colors.surfaceSheet)
                .clipShape(RoundedRectangle(cornerRadius: OuraTheme.Radius.medium))
                .overlay(RoundedRectangle(cornerRadius: OuraTheme.Radius.medium).stroke(OuraTheme.Colors.border, lineWidth: 1))
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                Divider().overlay(OuraTheme.Colors.separator)

                List {
                    if filteredFabrics.isEmpty && !showAddNew {
                        Text(allowAddNew
                            ? "Belum ada kain di inventori. Tambah di Produksi → Bahan."
                            : "Semua kain di resep sudah menjadi varian untuk ukuran ini."
                        )
                        .font(.system(size: 13))
                        .foregroundStyle(OuraTheme.Colors.textSecondary)
                        .listRowBackground(OuraTheme.Colors.background)
                    }

                    ForEach(filteredFabrics, id: \.id) { fabric in
                        let sid = specId(for: fabric)
                        Button {
                            onSelect(fabric.name, sid)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(fabric.name)
                                        .font(.system(size: 15))
                                        .foregroundStyle(OuraTheme.Colors.textPrimary)
                                    if sid != nil {
                                        HStack(spacing: 4) {
                                            Image(systemName: "checkmark.circle.fill")
                                                .font(.system(size: 11))
                                                .foregroundStyle(OuraTheme.Colors.greenAccent)
                                            Text("Ada di resep · bisa kurangi stok bahan")
                                                .font(.system(size: 12))
                                                .foregroundStyle(OuraTheme.Colors.greenAccent)
                                        }
                                    }
                                }
                                Spacer()
                            }
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(OuraTheme.Colors.surfaceCard)
                    }

                    // Add new fabric option — appears when search doesn't match any existing fabric
                    if showAddNew {
                        let q = searchText.trimmingCharacters(in: .whitespaces)
                        Button {
                            onSelect(q, nil)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "plus.circle.fill")
                                    .font(.system(size: 18))
                                    .foregroundStyle(OuraTheme.Colors.accent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Tambah \"\(q)\"")
                                        .font(.system(size: 15, weight: .medium))
                                        .foregroundStyle(OuraTheme.Colors.accent)
                                    Text("Kain baru — belum ada di inventori")
                                        .font(.system(size: 12))
                                        .foregroundStyle(OuraTheme.Colors.textTertiary)
                                }
                                Spacer()
                            }
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(OuraTheme.Colors.accentLight)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .background(OuraTheme.Colors.background)
            }
            .background(OuraTheme.Colors.background)
            .navigationTitle("Pilih Kain")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Batal") { dismiss() }.foregroundStyle(OuraTheme.Colors.accent)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

// MARK: - Size detail (HPP + Price Advisor)

struct ProdukSizeDetailView: View {
    @EnvironmentObject private var api: APIService
    @AppStorage("eventPriceAdjustmentActive") private var isEventActive: Bool = false
    @AppStorage("eventPriceAdjustmentScrunchie") private var eventAdjustmentScrunchie: Double = 0.0
    @AppStorage("eventPriceAdjustmentPouch") private var eventAdjustmentPouch: Double = 0.0
    @AppStorage("eventPriceAdjustmentAll") private var eventAdjustmentAll: Double = 0.0

    let productSize: ProductSizeDetail
    var onProductChanged: (() -> Void)? = nil

    @State private var size: ProductSizeDetail
    /// v3.73: product category, passed from ProdukDetailView when known. When nil, resolved
    /// by SKU in `.task` so the scrunchie default price also applies from QR/Beranda/Reports.
    @State private var resolvedCategory: String?

    /// Penyesuaian harga berdasarkan resolvedCategory + ukuran (scrunchie / pouch / all).
    /// Pouch: nominal Pouch saja (tidak ada intercept per ukuran).
    private var eventAdjustmentForSize: Double {
        EventPriceAdjustmentHelper.adjustment(
            forCategory: resolvedCategory,
            sizeLabel: size.sizeLabel,
            isActive: isEventActive,
            scrunchie: eventAdjustmentScrunchie,
            pouch: eventAdjustmentPouch,
            all: eventAdjustmentAll)
    }

    private var maxBundleStockToAdd: Int {
        guard size.isBundle, !bundleItems.isEmpty else { return Int.max }
        return bundleItems.reduce(Int.max) { current, item in
            let availableToAdd = item.currentStockQty / max(item.qtyPerPack, 1)
            return min(current, availableToAdd)
        }
    }
    @State private var isEditing = false
    @State private var editSellingPrice: Double?
    @State private var editReorderMin: Double?
    // Stock field shown inline in Edit mode -- initialized with the current stock qty.
    // The "+" button / TambahStokSheet flow (with bahan-deduction toggle) stays as
    // the other, more capable way to add stock.
    @State private var editStockQty: Double?
    @State private var editHppFabric: Double?
    @State private var editHppPooled: Double?
    @State private var editHppHardware: Double?
    @State private var editHppLabor: Double?
    @State private var editHppOverhead: Double?
    @State private var isSaving = false
    @State private var showAddStock = false
    @State private var errorMsg: String?
    @State private var successMsg: String?
    @State private var bundleItems: [ProductBundleItem] = []

    @State private var selectedItems: [PhotosPickerItem] = []
    @State private var isUploading = false
    @State private var isSelectingWakil = false
    @State private var imageToDelete: ProductSizeImage? = nil
    @State private var showDeleteConfirmation = false
    @State private var showPhotoSourceDialog = false
    @State private var showGalleryPicker = false
    @State private var showCamera = false
    @State private var capturedCameraImage: UIImage?
    @State private var showImageViewer = false
    @State private var viewerInitialIndex = 0

    // Spec-based HPP estimate (loaded on appear; used when no batch/manual HPP exists)
    @State private var relatedSpec: PatternSpec? = nil
    @State private var isLoadingSpec: Bool = false
    @State private var specHppBreakdown: HPPBreakdown? = nil
    @State private var hppFromSpec: Bool = false

    init(productSize: ProductSizeDetail, productCategory: String? = nil, onProductChanged: (() -> Void)? = nil) {
        self.productSize = productSize
        self._size = State(initialValue: productSize)
        self._resolvedCategory = State(initialValue: productCategory)
        self.onProductChanged = onProductChanged
    }

    private var editHppTotal: Double {
        (editHppFabric ?? 0) + (editHppPooled ?? 0) + (editHppHardware ?? 0)
        + (editHppLabor ?? 0) + (editHppOverhead ?? 0)
    }

    var body: some View {
        ZStack {
            ScrollView {
                VStack(alignment: .leading, spacing: OuraTheme.Spacing.sectionGap) {
                    infoCard
                    photosSection
                    hppSection
                    priceAdvisorSection
                    if let err = errorMsg {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 13))
                            Text(err).font(.system(size: 13))
                        }
                        .foregroundStyle(OuraTheme.Colors.dangerText)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(OuraTheme.Colors.dangerBg)
                        .clipShape(RoundedRectangle(cornerRadius: OuraTheme.Radius.medium))
                    }
                    if let msg = successMsg {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 13))
                            let textLabel = Text(msg)
                            textLabel.font(.system(size: 13))
                        }
                        .foregroundStyle(OuraTheme.Colors.greenAccent)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(OuraTheme.Colors.greenBg)
                        .clipShape(RoundedRectangle(cornerRadius: OuraTheme.Radius.medium))
                    }
                }
                .padding(.horizontal, OuraTheme.Spacing.horizontal)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
            .background(OuraTheme.Colors.background)
            .disabled(isSaving)

            if isSaving {
                ZStack {
                    Color.black.opacity(0.28).ignoresSafeArea()
                    VStack(spacing: 12) {
                        ProgressView().tint(OuraTheme.Colors.accent).scaleEffect(1.2)
                        Text("Menyimpan perubahan...")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(OuraTheme.Colors.textSecondary)
                        Text("Mohon tunggu sebentar")
                            .font(.system(size: 11))
                            .foregroundStyle(OuraTheme.Colors.textTertiary)
                    }
                    .padding(24)
                    .background(OuraTheme.Colors.surfaceCard)
                    .clipShape(RoundedRectangle(cornerRadius: OuraTheme.Radius.medium))
                    .shadow(color: .black.opacity(0.15), radius: 16, y: 8)
                }
            }
        }
        .background(OuraTheme.Colors.background)
        .navigationTitle(size.displayLabel)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    if isEditing { Task { await saveEdits() } }
                    else { Task { await startEdit() } }
                } label: {
                    if isSaving {
                        HStack(spacing: 6) {
                            ProgressView().scaleEffect(0.8).tint(OuraTheme.Colors.accent)
                            Text("Menyimpan...")
                                .font(.system(size: 14, weight: .medium))
                        }
                    } else {
                        Text(isEditing ? "Simpan" : "Edit")
                    }
                }
                .foregroundStyle(isSaving ? OuraTheme.Colors.textDisabled : OuraTheme.Colors.accent)
                .disabled(isSaving)
            }
            if isEditing && !isSaving {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Batal") {
                        errorMsg = nil; successMsg = nil
                        withAnimation { isEditing = false }
                    }
                    .foregroundStyle(OuraTheme.Colors.textSecondary)
                }
            }
        }
        .task {
            async let a: Void = refreshSize()
            async let b: Void = loadSpec()
            async let c: Void = resolveCategoryIfNeeded()
            async let d: Void = {
                if size.isBundle {
                    bundleItems = (try? await api.getProductBundle(sku: size.productSku))?.items ?? []
                }
            }()
            _ = await (a, b, c, d)
        }
        .sheet(isPresented: $showAddStock, onDismiss: { Task { await refreshSize() } }) {
            TambahStokSheet(
                size: size,
                bundleItems: bundleItems
            )
        }
        .alert("Hapus Foto", isPresented: $showDeleteConfirmation, presenting: imageToDelete) { img in
            Button("Hapus", role: .destructive) {
                Task {
                    await deletePhoto(img)
                }
            }
            Button("Batal", role: .cancel) {}
        } message: { img in
            Text("Hapus foto ini dari produk?")
        }
        .fullScreenCover(isPresented: $showImageViewer) {
            Group {
                if let images = size.images, !images.isEmpty {
                    ProductImageViewer(images: images, initialIndex: min(viewerInitialIndex, images.count - 1))
                } else {
                    Color.black.ignoresSafeArea()
                }
            }
        }
    }

    private var photosSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Foto Produk Varian")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(OuraTheme.Colors.textPrimary)
                Spacer()
                if isSelectingWakil {
                    ProgressView().scaleEffect(0.7).tint(OuraTheme.Colors.accent)
                }
            }
            Text("Pilih 1 foto Shopee per ukuran — otomatis masuk galeri utama")
                .font(.system(size: 11))
                .foregroundStyle(OuraTheme.Colors.textTertiary)
            
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    // 1. Existing images — tap thumbnail to open full-screen viewer
                    if let images = size.images, !images.isEmpty {
                        ForEach(Array(images.enumerated()), id: \.element.id) { idx, img in
                            ZStack(alignment: .topTrailing) {
                                Button {
                                    viewerInitialIndex = idx
                                    showImageViewer = true
                                } label: {
                                    AsyncImage(url: URL(string: img.imageUrl)) { image in
                                        image.resizable()
                                            .aspectRatio(contentMode: .fill)
                                    } placeholder: {
                                        ZStack {
                                            Color.gray.opacity(0.1)
                                            ProgressView()
                                        }
                                    }
                                    .frame(width: 80, height: 80)
                                    .clipShape(RoundedRectangle(cornerRadius: OuraTheme.Radius.small))
                                }
                                .buttonStyle(.plain)
                                .disabled(isUploading)
                                .accessibilityLabel("Lihat foto \(idx + 1) dari \(images.count)")
                                // v3.62: single Shopee wakil toggle (bottom-leading corner).
                                .overlay(alignment: .bottomLeading) {
                                    Button {
                                        Task { await selectWakil(img) }
                                    } label: {
                                        HStack(spacing: 3) {
                                            Image(systemName: (img.isShopeeSelected == true) ? "checkmark.circle.fill" : "circle")
                                                .font(.system(size: 13, weight: .bold))
                                            if img.isShopeeSelected == true {
                                                Text("Shopee")
                                                    .font(.system(size: 8, weight: .bold))
                                            }
                                        }
                                        .foregroundStyle((img.isShopeeSelected == true) ? .white : .white.opacity(0.85))
                                        .padding(.horizontal, 5).padding(.vertical, 3)
                                        .background((img.isShopeeSelected == true) ? OuraTheme.Colors.accent : Color.black.opacity(0.55))
                                        .clipShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(isUploading || isSelectingWakil)
                                    .offset(x: 4, y: -4)
                                    .accessibilityLabel((img.isShopeeSelected == true) ? "Foto Shopee terpilih" : "Jadikan foto Shopee")
                                }

                                // Delete Overlay (Button)
                                Button {
                                    imageToDelete = img
                                    showDeleteConfirmation = true
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(.red)
                                        .background(Color.white.clipShape(Circle()))
                                }
                                .disabled(isUploading || isSelectingWakil)
                                .offset(x: 5, y: -5)
                            }
                        }
                    }
                    
                    // 2. Upload Progress Overlay
                    if isUploading {
                        ZStack {
                            Color.gray.opacity(0.2)
                            ProgressView()
                        }
                        .frame(width: 80, height: 80)
                        .clipShape(RoundedRectangle(cornerRadius: OuraTheme.Radius.small))
                    }
                    
                    // 3. Add Photo Button — opens source chooser (Kamera / Galeri)
                    Button {
                        showPhotoSourceDialog = true
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: "camera.fill")
                                .font(.system(size: 18))
                            Image(systemName: "plus")
                                .font(.system(size: 12, weight: .bold))
                        }
                        .foregroundStyle(isUploading ? OuraTheme.Colors.textDisabled : OuraTheme.Colors.accent)
                        .frame(width: 80, height: 80)
                        .background(OuraTheme.Colors.accentLight.opacity(0.3))
                        .clipShape(RoundedRectangle(cornerRadius: OuraTheme.Radius.small))
                        .overlay(
                            RoundedRectangle(cornerRadius: OuraTheme.Radius.small)
                                .stroke(isUploading ? OuraTheme.Colors.textDisabled : OuraTheme.Colors.accent, style: StrokeStyle(lineWidth: 1, dash: [4]))
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(isUploading)
                    .accessibilityLabel("Tambah Foto")
                }
                .padding(.top, 4)
                .padding(.horizontal, 4)
            }
            
            // Empty State
            if (size.images == nil || size.images!.isEmpty) && !isUploading {
                HStack(spacing: 8) {
                    Image(systemName: "camera.badge.ellipsis")
                        .foregroundStyle(OuraTheme.Colors.textTertiary)
                    Text("Belum ada foto untuk ukuran ini")
                        .font(.system(size: 13))
                        .foregroundStyle(OuraTheme.Colors.textSecondary)
                }
                .padding(.vertical, 4)
            }
        }
        .padding(OuraTheme.Spacing.cardPad)
        .ouraCard()
        .confirmationDialog("Tambah Foto", isPresented: $showPhotoSourceDialog, titleVisibility: .visible) {
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button("Ambil Foto") { showCamera = true }
            }
            Button("Pilih dari Galeri") { showGalleryPicker = true }
            Button("Batal", role: .cancel) {}
        } message: {
            Text("Pilih sumber foto produk")
        }
        .photosPicker(isPresented: $showGalleryPicker, selection: $selectedItems, maxSelectionCount: 5, matching: .images)
        .sheet(isPresented: $showCamera) {
            CameraPicker(selectedImage: $capturedCameraImage)
                .ignoresSafeArea()
        }
        .onChange(of: selectedItems) { newItems in
            Task { await handlePhotoSelection(newItems) }
        }
        .onChange(of: capturedCameraImage) { newImage in
            guard let img = newImage else { return }
            Task { await handleCameraCapture(img) }
            capturedCameraImage = nil
        }
    }

    private func handleCameraCapture(_ image: UIImage) async {
        isUploading = true
        defer { isUploading = false }
        guard let compressedData = ImageCompressor.compressToJPEG(image: image) else {
            errorMsg = "Gagal mengompresi gambar."
            return
        }
        do {
            _ = try await api.uploadProductSizeImage(sku: size.productSku, sizeId: size.id, imageData: compressedData)
            await refreshSize()
        } catch {
            errorMsg = "Gagal mengunggah foto: \(error.localizedDescription)"
        }
    }

    private func handlePhotoSelection(_ newItems: [PhotosPickerItem]) async {
        guard !newItems.isEmpty else { return }
        
        isUploading = true
        defer { isUploading = false }
        
        for item in newItems {
            guard let data = try? await item.loadTransferable(type: Data.self),
                  let uiImage = UIImage(data: data) else { continue }
            
            guard let compressedData = ImageCompressor.compressToJPEG(image: uiImage) else {
                errorMsg = "Gagal mengompresi gambar."
                continue
            }
            
            do {
                _ = try await api.uploadProductSizeImage(sku: size.productSku, sizeId: size.id, imageData: compressedData)
            } catch {
                errorMsg = "Gagal mengunggah foto: \(error.localizedDescription)"
            }
        }
        
        selectedItems = []
        await refreshSize()
    }

    private func deletePhoto(_ img: ProductSizeImage) async {
        do {
            try await api.deleteProductSizeImage(sku: size.productSku, sizeId: size.id, imageId: img.id)
            await refreshSize()
        } catch {
            errorMsg = "Gagal menghapus foto: \(error.localizedDescription)"
        }
    }

    // v3.62: exclusive Shopee wakil — tap active again to unselect.
    private func selectWakil(_ img: ProductSizeImage) async {
        let currently = img.isShopeeSelected == true
        isSelectingWakil = true
        defer { isSelectingWakil = false }
        do {
            let res = try await api.selectSizeShopeeImage(
                sku: size.productSku, sizeId: size.id, imageId: img.id, selected: !currently
            )
            await refreshSize()
            if !currently {
                successMsg = res.gallerySynced
                    ? "Foto Shopee dipilih + masuk galeri utama"
                    : "Foto Shopee dipilih (galeri penuh 9/9 — kelola di Galeri Utama)"
            } else {
                successMsg = "Pilihan foto Shopee dibatalkan"
            }
        } catch {
            errorMsg = "Gagal memilih foto Shopee: \(error.localizedDescription)"
        }
    }

    private func refreshSize() async {
        guard let fresh = try? await api.getProductSizes(sku: size.productSku, productName: size.productName),
              let updated = fresh.first(where: { $0.id == size.id }) else { return }
        size = updated
        if size.isBundle {
            bundleItems = (try? await api.getProductBundle(sku: size.productSku))?.items ?? []
        }
    }

    private func loadSpec() async {
        guard size.latestHppBreakdown == nil && size.manualHppBreakdown == nil else { return }
        isLoadingSpec = true
        defer { isLoadingSpec = false }

        async let specsTask     = api.getPatternSpecsForSize(productSku: size.productSku, sizeLabel: size.sizeLabel)
        async let materialsTask = api.getMaterials()
        async let settingsTask  = api.getSettings()

        let specs     = (try? await specsTask)     ?? []
        let materials = (try? await materialsTask) ?? []
        let settings  = (try? await settingsTask)  ?? []

        let spec = specs.first(where: { $0.productSizeId == size.id && $0.isActive })
        relatedSpec = spec
        guard let spec else { return }

        let materialMap = Dictionary(uniqueKeysWithValues: materials.map { ($0.id, $0) })
        let settingsMap = Dictionary(uniqueKeysWithValues: settings.map { ($0.key, $0.value) })

        // material.fabric_width_cm is an optional "typical width" hint that's frequently unset --
        // fall back to the actual width_cm of a real purchase (always recorded) instead, so the
        // estimate doesn't silently degrade to a "1 piece per row" assumption. See
        // representativeFabricWidthCm's doc comment for why that fallback badly overestimates.
        var purchasesByMaterial: [UUID: [MaterialPurchase]] = [:]
        for fabric in spec.fabrics where purchasesByMaterial[fabric.materialId] == nil {
            purchasesByMaterial[fabric.materialId] = (try? await api.getPurchases(materialId: fabric.materialId)) ?? []
        }

        // Same per-piece nesting estimate as the cutting optimizer (see estimatedFabricCostPerPiece
        // doc comment) -- current_avg_cost is Rp/cm of roll length, divided by how many pieces fit
        // across the roll's width, not just multiplied by cutLengthCm.
        let fabricCost = spec.fabrics.reduce(0.0) { sum, fabric in
            let material = materialMap[fabric.materialId]
            let widthCm = representativeFabricWidthCm(
                purchases: purchasesByMaterial[fabric.materialId] ?? [],
                fallback: material?.fabricWidthCm
            )
            return sum + estimatedFabricCostPerPiece(
                cutWidthCm: fabric.cutWidthCm,
                cutHeightCm: fabric.cutLengthCm,
                rotationAllowed: fabric.rotationAllowed,
                fabricWidthCm: widthCm,
                costPerCm: material?.currentAvgCost ?? 0
            )
        }
        let componentCost = spec.components.reduce(0.0) { sum, comp in
            sum + comp.qtyPerUnit * (materialMap[comp.materialId]?.currentAvgCost ?? 0)
        }
        let pooled   = (settingsMap["pooled_material_rate:thread"] ?? 0)
                     + (settingsMap["pooled_material_rate:packaging"] ?? 0)
        let labor    = spec.estLaborMinutes * (settingsMap["labor_rate_per_minute"] ?? 0)
        let overhead = settingsMap["default_overhead_per_unit"] ?? 0

        let total = fabricCost + componentCost + pooled + labor + overhead
        guard total > 0 else { return }

        specHppBreakdown = HPPBreakdown(
            fabric:         fabricCost,
            pooledMaterial: pooled,
            hardware:       componentCost,
            labor:          labor,
            overhead:       overhead,
            total:          total)
    }

    // MARK: - Info card

    private var infoCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                stockBadge
                Spacer()
                Text(size.productSku)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(OuraTheme.Colors.textTertiary)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(OuraTheme.Colors.border).clipShape(Capsule())
            }
            Divider().overlay(OuraTheme.Colors.separator)
            // stockRow (with its "Tambah" button) stays visible in both modes — previously it was
            // only shown outside Edit, which made adding stock look unavailable while editing
            // harga/HPP in the same session.
            stockRow
            if isEditing {
                Divider().overlay(OuraTheme.Colors.separator)
                VStack(alignment: .leading, spacing: 4) {
                    NumericInputField(label: "Stok (pcs)", value: $editStockQty, unit: "pcs")
                    if size.isBundle {
                        Text("Batas maksimal penambahan stok paket berdasarkan komponen: \(maxBundleStockToAdd) paket tambahan (maks. total \(size.currentStockQty + maxBundleStockToAdd)).")
                            .font(.system(size: 11))
                            .foregroundStyle(
                                (editStockQty ?? Double(size.currentStockQty)) > Double(size.currentStockQty + maxBundleStockToAdd)
                                ? OuraTheme.Colors.dangerText : OuraTheme.Colors.textTertiary
                            )
                    } else {
                        Text("Atur total stok saat ini. Selisih akan dicatat sebagai penyesuaian manual.")
                            .font(.system(size: 11))
                            .foregroundStyle(OuraTheme.Colors.textTertiary)
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    CurrencyInputField(label: "Harga Jual", value: $editSellingPrice)
                    Text("Harga yang tampil di katalog dan penjualan.")
                        .font(.system(size: 11))
                        .foregroundStyle(OuraTheme.Colors.textTertiary)
                }
                VStack(alignment: .leading, spacing: 4) {
                    NumericInputField(label: "Reorder Min (pcs)", value: $editReorderMin, unit: "pcs")
                    Text("Jika stok di bawah angka ini, varian akan ditandai Menipis.")
                        .font(.system(size: 11))
                        .foregroundStyle(OuraTheme.Colors.textTertiary)
                }
            } else {
                if let fabric = size.fabricVariantName { infoRow("Jenis Kain", value: fabric) }
                if let price = size.sellingPrice {
                    let displayedPrice = price + eventAdjustmentForSize
                    infoRow("Harga Jual", value: displayedPrice.rupiahFormatted)
                }
                if let margin = size.marginPct { infoRow("Margin", value: String(format: "%.1f%%", margin * 100)) }
                if let min = size.reorderMinQty { infoRow("Reorder Min", value: String(format: "%.0f pcs", min)) }
            }
        }
        .padding(OuraTheme.Spacing.cardPad)
        .ouraCard()
    }

    private var stockBadge: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(size.currentStockQty == 0 ? OuraTheme.Colors.dangerText
                    : size.isLowStock ? OuraTheme.Colors.warningText
                    : OuraTheme.Colors.greenAccent)
                .frame(width: 8, height: 8)
            Text("\(size.currentStockQty) pcs tersedia")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(OuraTheme.Colors.textPrimary)
        }
    }

    // MARK: - HPP section (batch / manual / edit)

    @ViewBuilder
    private var hppSection: some View {
        if isEditing && size.latestHppBreakdown == nil {
            editHppCard
        } else if let hpp = size.latestHppBreakdown {
            hppCard(hpp, isManual: false)
        } else if let hpp = size.manualHppBreakdown {
            hppCard(hpp, isManual: true)
        } else if isLoadingSpec {
            HStack(spacing: 8) {
                ProgressView().scaleEffect(0.8)
                Text("Memuat estimasi HPP dari resep…")
                    .font(.system(size: 13))
                    .foregroundStyle(OuraTheme.Colors.textTertiary)
            }
            .padding(OuraTheme.Spacing.cardPad)
            .ouraCard()
        } else if let hpp = specHppBreakdown {
            hppCard(hpp, isManual: false, isSpec: true)
        }
    }

    private func hppCard(_ hpp: HPPBreakdown, isManual: Bool, isSpec: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                OuraSectionHeader(title: isManual ? "RINCIAN HPP" : "HPP Breakdown")
                if isManual {
                    Text("manual")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(OuraTheme.Colors.warningText)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(OuraTheme.Colors.warningBg)
                        .clipShape(Capsule())
                } else if isSpec {
                    Text("estimasi resep")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(OuraTheme.Colors.greenAccent)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(OuraTheme.Colors.greenAccent.opacity(0.15))
                        .clipShape(Capsule())
                }
            }
            hppRow("Kain", value: hpp.fabric, total: hpp.total)
            if !isManual && !isSpec, hpp.fabricItems.count > 1 {
                ForEach(hpp.fabricItems, id: \.name) { hppSubRow($0.name, cost: $0.cost) }
            }
            hppRow("Bahan Pooled", value: hpp.pooledMaterial, total: hpp.total)
            hppRow("Hardware", value: hpp.hardware, total: hpp.total)
            if !isManual && !isSpec, hpp.hardwareItems.count > 1 {
                ForEach(hpp.hardwareItems, id: \.name) { hppSubRow($0.name, cost: $0.cost) }
            }
            hppRow("Tenaga Kerja", value: hpp.labor, total: hpp.total)
            hppRow("Overhead", value: hpp.overhead, total: hpp.total)
            Divider().overlay(OuraTheme.Colors.separator)
            HStack {
                Text("HPP Total").font(.system(size: 14, weight: .bold)).foregroundStyle(OuraTheme.Colors.textPrimary)
                Spacer()
                Text(hpp.total.rupiahFormatted).font(.system(size: 16, weight: .bold)).foregroundStyle(OuraTheme.Colors.accent)
            }
            if isSpec {
                Text("Estimasi dari resep · Nilai dapat diubah saat Edit")
                    .font(.system(size: 11))
                    .foregroundStyle(OuraTheme.Colors.textTertiary)
            }
        }
        .padding(OuraTheme.Spacing.cardPad)
        .ouraCard()
    }

    private var editHppCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 6) {
                OuraSectionHeader(title: "RINCIAN HPP")
                if hppFromSpec {
                    Text("estimasi resep · dapat diedit")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(OuraTheme.Colors.greenAccent)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(OuraTheme.Colors.greenAccent.opacity(0.15))
                        .clipShape(Capsule())
                } else {
                    Text("manual")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(OuraTheme.Colors.warningText)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(OuraTheme.Colors.warningBg)
                        .clipShape(Capsule())
                }
            }
            CurrencyInputField(label: "Kain (fabric)", value: $editHppFabric)
            CurrencyInputField(label: "Bahan Pooled", value: $editHppPooled)
            CurrencyInputField(label: "Hardware", value: $editHppHardware)
            CurrencyInputField(label: "Tenaga Kerja", value: $editHppLabor)
            CurrencyInputField(label: "Overhead", value: $editHppOverhead)
            if editHppTotal > 0 {
                Divider().overlay(OuraTheme.Colors.separator)
                HStack {
                    Text("HPP Total").font(.system(size: 14, weight: .bold)).foregroundStyle(OuraTheme.Colors.textPrimary)
                    Spacer()
                    Text(editHppTotal.rupiahFormatted).font(.system(size: 15, weight: .bold)).foregroundStyle(OuraTheme.Colors.accent)
                }
            }
        }
        .padding(OuraTheme.Spacing.cardPad)
        .ouraCard()
    }

    private func hppRow(_ label: String, value: Double, total: Double) -> some View {
        HStack {
            Text(label).font(.system(size: 13)).foregroundStyle(OuraTheme.Colors.textSecondary)
            Spacer()
            Text(value.rupiahFormatted).font(.system(size: 13, weight: .medium)).foregroundStyle(OuraTheme.Colors.textPrimary)
            Text(String(format: "(%.0f%%)", total > 0 ? value / total * 100 : 0))
                .font(.system(size: 11)).foregroundStyle(OuraTheme.Colors.textTertiary)
                .frame(width: 44, alignment: .trailing)
        }
    }

    private func hppSubRow(_ label: String, cost: Double) -> some View {
        HStack {
            Text("· \(label)")
                .font(.system(size: 12))
                .foregroundStyle(OuraTheme.Colors.textTertiary)
                .padding(.leading, 12)
            Spacer()
            Text(cost.rupiahFormatted)
                .font(.system(size: 12))
                .foregroundStyle(OuraTheme.Colors.textSecondary)
        }
    }

    // MARK: - Price Advisor (always visible, uses shared component)

    // PriceAdvisorSection (the shared component) already renders its own "Price Advisor"
    // header with a lightbulb icon and its own expand/collapse chevron -- wrapping it in a
    // second outer disclosure here made the user tap twice to see the margin/fee fields.
    // Render it directly, same as ScanToStockSheet does.
    @ViewBuilder
    private var priceAdvisorSection: some View {
        if let hpp = effectiveHppForAdvisor {
            VStack(spacing: 0) {
                PriceAdvisorSection(hpp: hpp, itemLabel: size.displayLabel) { price in
                    Task { await applyPrice(price) }
                }
            }
            .ouraCard()
        } else {
            HStack(spacing: 8) {
                Image(systemName: "info.circle")
                    .foregroundStyle(OuraTheme.Colors.textTertiary)
                Text("Isi HPP manual di atas untuk mengaktifkan Price Advisor.")
                    .font(.system(size: 13))
                    .foregroundStyle(OuraTheme.Colors.textSecondary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(OuraTheme.Colors.border.opacity(0.5))
            .clipShape(RoundedRectangle(cornerRadius: OuraTheme.Radius.medium))
        }
    }

    // Edit mode with typed values → live preview; otherwise use batch → manual → spec fallback chain
    private var effectiveHppForAdvisor: HPPBreakdown? {
        if isEditing && size.latestHppBreakdown == nil && editHppTotal > 0 {
            return HPPBreakdown(fabric: editHppFabric ?? 0,
                                pooledMaterial: editHppPooled ?? 0,
                                hardware: editHppHardware ?? 0,
                                labor: editHppLabor ?? 0,
                                overhead: editHppOverhead ?? 0,
                                total: editHppTotal)
        }
        return size.effectiveHppBreakdown ?? specHppBreakdown
    }

    // MARK: - Supporting rows

    private var stockRow: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Stok")
                    .font(.system(size: 13))
                    .foregroundStyle(OuraTheme.Colors.textSecondary)
                Text("\(size.currentStockQty) pcs")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(OuraTheme.Colors.textPrimary)
                if size.productionStockQty > 0 || size.manualStockQty > 0 {
                    HStack(spacing: 10) {
                        if size.productionStockQty > 0 {
                            Label("\(size.productionStockQty) produksi", systemImage: "gearshape.fill")
                        }
                        if size.manualStockQty > 0 {
                            Label("\(size.manualStockQty) manual", systemImage: "hand.draw.fill")
                        }
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(OuraTheme.Colors.textTertiary)
                }
            }
            Spacer()
            // Hidden while editing -- "Tambah Stok (pcs)" below covers the quick case, and having
            // both visible at once made it unclear which one to use.
            if !isEditing {
                Button { showAddStock = true } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "plus.circle").font(.system(size: 12))
                        Text("Tambah").font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(OuraTheme.Colors.accent)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func infoRow(_ label: String, value: String) -> some View {
        HStack {
            Text(label).font(.system(size: 13)).foregroundStyle(OuraTheme.Colors.textSecondary)
            Spacer()
            Text(value).font(.system(size: 13, weight: .medium)).foregroundStyle(OuraTheme.Colors.textPrimary)
        }
    }

    // MARK: - Edit lifecycle

    // v3.73: resolve product category by SKU when the caller did not pass it
    // (QR/Beranda/Reports entry points). Enables the scrunchie default price everywhere.
    private func resolveCategoryIfNeeded() async {
        guard resolvedCategory == nil else { return }
        resolvedCategory = await api.resolveProductCategory(sku: size.productSku)
    }

    private func startEdit() async {
        let currentPrice = size.sellingPrice ?? 0
        // Kategori harus diketahui sebelum mengevaluasi gate default scrunchie.
        // Di pintu masuk QR/Beranda/Laporan kategori di-resolve asinkron via
        // resolveProductCategory(sku:) (getProducts). Menunggu di sini mencegah
        // race condition: bila user cepat mengetik "Edit" sebelum kategori selesai
        // di-resolve, resolvedCategory masih nil, gate gagal, dan field Harga Jual
        // tinggal menampilkan placeholder "Rp 0" alih-alih harga default.
        if resolvedCategory == nil {
            resolvedCategory = await api.resolveProductCategory(sku: size.productSku)
        }
        // v3.73: pre-fill scrunchie default price only when the variant has no price yet,
        // so the owner never retypes the same nominal and the value is ready to save.
        if currentPrice == 0,
           resolvedCategory?.lowercased() == "scrunchie",
           let def = ScrunchieDefaultPrice.defaultPrice(forSizeLabel: size.sizeLabel) {
            editSellingPrice = def
        } else {
            editSellingPrice = size.sellingPrice
        }
        editReorderMin = size.reorderMinQty
        editStockQty = Double(size.currentStockQty)
        hppFromSpec = false
        if let manualHpp = size.manualHppBreakdown {
            editHppFabric   = manualHpp.fabric        > 0 ? manualHpp.fabric        : nil
            editHppPooled   = manualHpp.pooledMaterial > 0 ? manualHpp.pooledMaterial : nil
            editHppHardware = manualHpp.hardware      > 0 ? manualHpp.hardware      : nil
            editHppLabor    = manualHpp.labor         > 0 ? manualHpp.labor         : nil
            editHppOverhead = manualHpp.overhead      > 0 ? manualHpp.overhead      : nil
        } else if let specHpp = specHppBreakdown {
            editHppFabric   = specHpp.fabric        > 0 ? specHpp.fabric        : nil
            editHppPooled   = specHpp.pooledMaterial > 0 ? specHpp.pooledMaterial : nil
            editHppHardware = specHpp.hardware      > 0 ? specHpp.hardware      : nil
            editHppLabor    = specHpp.labor         > 0 ? specHpp.labor         : nil
            editHppOverhead = specHpp.overhead      > 0 ? specHpp.overhead      : nil
            hppFromSpec = true
        }
        withAnimation { isEditing = true }
    }

    private func saveEdits() async {
        isSaving = true; errorMsg = nil; successMsg = nil
        let includeManualHpp = editHppTotal > 0 && size.latestHppBreakdown == nil
        let diff: Int? = {
            guard let newStock = editStockQty else { return nil }
            let d = Int(newStock) - size.currentStockQty
            return d != 0 ? d : nil
        }()

        if size.isBundle, let d = diff, d > 0 {
            if d > maxBundleStockToAdd {
                isSaving = false
                errorMsg = "Jumlah penambahan melebihi stok komponen tersedia (\(maxBundleStockToAdd) paket tambahan)."
                return
            }
        }

        do {
            let updated = try await api.patchProductSize(sku: size.productSku, sizeId: size.id,
                PatchProductSizeRequest(
                    sellingPrice: editSellingPrice,
                    reorderMinQty: editReorderMin,
                    manualHppFabric:   includeManualHpp ? (editHppFabric   ?? 0) : nil,
                    manualHppPooled:   includeManualHpp ? (editHppPooled   ?? 0) : nil,
                    manualHppHardware: includeManualHpp ? (editHppHardware ?? 0) : nil,
                    manualHppLabor:    includeManualHpp ? (editHppLabor    ?? 0) : nil,
                    manualHppOverhead: includeManualHpp ? (editHppOverhead ?? 0) : nil,
                    adjustStockBy: diff,
                    adjustStockReason: diff != nil ? "adjustment" : nil),
                productName: size.productName)

            if size.isBundle, let d = diff, d != 0 {
                for item in bundleItems {
                    let deductDelta = d * item.qtyPerPack
                    if deductDelta != 0 {
                        let componentAdjust = -deductDelta
                        _ = try? await api.adjustStock(
                            sku: item.productName,
                            sizeId: item.productSizeId,
                            qty: componentAdjust,
                            reason: "Penyesuaian stok bundling: \(size.productName)"
                        )
                    }
                }
                bundleItems = (try? await api.getProductBundle(sku: size.productSku))?.items ?? []
            }

            size = updated
            editStockQty = nil
            isSaving = false
            successMsg = "Perubahan berhasil disimpan"
            onProductChanged?()
            withAnimation { isEditing = false }
            // Hilangkan banner sukses otomatis setelah 2.5 detik tanpa menahan spinner
            Task {
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                await MainActor.run {
                    if successMsg == "Perubahan berhasil disimpan" { successMsg = nil }
                }
            }
        } catch is CancellationError {
            isSaving = false
            // Abaikan pembatalan task (mis: user pindah halaman)
        } catch let e as APIError {
            isSaving = false
            errorMsg = e.errorDescription
        } catch {
            isSaving = false
            errorMsg = error.localizedDescription
        }
    }

    private func applyPrice(_ price: Double) async {
        do {
            _ = try await api.patchProductSize(sku: size.productSku, sizeId: size.id,
                PatchProductSizeRequest(sellingPrice: price),
                productName: size.productName)
            await refreshSize()
            // When Price Advisor is used while the Harga Jual field above is in Edit mode, that
            // field reads from editSellingPrice (not size.sellingPrice) -- without this, refreshSize()
            // updates `size` but the on-screen field stays stale until the user re-enters Edit.
            if isEditing { editSellingPrice = price }
        } catch let e as APIError { errorMsg = e.errorDescription }
        catch { errorMsg = error.localizedDescription }
    }
}

// MARK: - Tambah stok manual sheet

struct TambahStokSheet: View {
    @EnvironmentObject private var api: APIService
    @Environment(\.dismiss) private var dismiss

    let size: ProductSizeDetail
    let bundleItems: [ProductBundleItem]

    @State private var qty: Double? = nil
    @State private var note: String = ""
    @State private var isSaving = false
    @State private var errorMsg: String?

    // Gunakan stok bahan toggle
    @State private var deductBahan: Bool = false
    @State private var relatedSpec: PatternSpec? = nil
    @State private var relatedMaterial: Material? = nil
    @State private var manualCutWidth: Double? = nil
    @State private var manualCutLength: Double? = nil
    @State private var isLoadingSpec: Bool = false

    private var hasFabricVariant: Bool { size.fabricVariantName != nil }

    private var maxBundleStock: Int {
        guard size.isBundle, !bundleItems.isEmpty else { return 0 }
        return bundleItems.reduce(Int.max) { current, item in
            let availablePerPack = item.currentStockQty / max(item.qtyPerPack, 1)
            return min(current, availablePerPack)
        }
    }

    private var canSave: Bool {
        guard (qty ?? 0) > 0 else { return false }
        if size.isBundle && (qty ?? 0) > Double(maxBundleStock) {
            return false
        }
        if deductBahan && relatedSpec == nil {
            return relatedMaterial != nil && (manualCutWidth ?? 0) > 0 && (manualCutLength ?? 0) > 0
        }
        return true
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Form {
                    if size.isBundle {
                        Section {
                            HStack {
                                Text("Stok Paket Tersedia (Komponen)")
                                    .font(.system(size: 13))
                                    .foregroundStyle(OuraTheme.Colors.textSecondary)
                                Spacer()
                                Text("\(maxBundleStock) paket")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(OuraTheme.Colors.accent)
                            }
                            .listRowBackground(OuraTheme.Colors.surfaceCard)
                        } header: {
                            OuraSectionHeader(title: "Info Bundling")
                        } footer: {
                            Text("Batas maksimum paket yang dapat ditambah disesuaikan dengan ketersediaan stok varian produk anggota.")
                        }
                    }

                    Section {
                        NumericInputField(label: "Jumlah", value: $qty, unit: "pcs")
                            .listRowBackground(OuraTheme.Colors.surfaceCard)
                    } header: { OuraSectionHeader(title: "Jumlah") }
                      footer: {
                          if (qty ?? 0) <= 0 {
                              Text("Masukkan jumlah pcs yang ingin ditambahkan.")
                          } else {
                              if size.isBundle && (qty ?? 0) > Double(maxBundleStock) {
                                  Text("⚠️ Peringatan: Jumlah yang dimasukkan (\((qty ?? 0).formatted())) melebihi stok paket tersedia dari komponen (\(maxBundleStock) paket).")
                                      .foregroundStyle(OuraTheme.Colors.warningText)
                              } else {
                                  Text("Akan menambah \((qty ?? 0).formatted()) pcs ke stok saat ini (\(size.currentStockQty) pcs).")
                              }
                          }
                      }

                    if hasFabricVariant {
                        Section {
                            Toggle("Gunakan stok bahan", isOn: $deductBahan)
                                .listRowBackground(OuraTheme.Colors.surfaceCard)
                                .disabled(isSaving)
                        } header: { OuraSectionHeader(title: "Bahan") }
                          footer: {
                              if deductBahan {
                                  if isLoadingSpec {
                                      Text("Mengecek resep...")
                                  } else if let spec = relatedSpec {
                                      let fabric = spec.fabrics.first
                                      let dims = fabric.map { "\(Int($0.cutLengthCm)) × \(Int($0.cutWidthCm)) cm" } ?? "-"
                                      Text("Resep ditemukan (\(dims)). Stok \(size.fabricVariantName ?? "bahan") akan dikurangi otomatis.")
                                  } else {
                                      Text("Resep belum ada untuk varian ini. Masukkan ukuran kain yang dipakai di bawah.")
                                  }
                              } else {
                                  Text("Jika dicentang, stok \(size.fabricVariantName ?? "bahan") akan dikurangi sesuai resep. Nonaktifkan untuk tambah stok tanpa mengurangi bahan.")
                              }
                          }

                        if deductBahan && !isLoadingSpec && relatedSpec == nil {
                            Section {
                                NumericInputField(label: "Panjang (cm)", value: $manualCutLength, unit: "cm")
                                    .listRowBackground(OuraTheme.Colors.surfaceCard)
                                NumericInputField(label: "Lebar (cm)", value: $manualCutWidth, unit: "cm")
                                    .listRowBackground(OuraTheme.Colors.surfaceCard)
                            } header: { OuraSectionHeader(title: "Ukuran Kain per Pcs") }
                              footer: { Text("Ukuran potongan untuk menghitung pengurangan stok bahan.") }
                        }
                    }

                    Section {
                        TextField("Catatan (opsional)", text: $note)
                            .listRowBackground(OuraTheme.Colors.surfaceCard)
                            .disabled(isSaving)
                    } header: { OuraSectionHeader(title: "Catatan") }
                      footer: { Text("Catatan akan tersimpan di riwayat stok.") }

                    if let err = errorMsg {
                        Section {
                            HStack(spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 12))
                                Text(err).font(.system(size: 13))
                            }
                            .foregroundStyle(OuraTheme.Colors.dangerText)
                            .listRowBackground(OuraTheme.Colors.dangerBg)
                        }
                    }
                }
                .scrollContentBackground(.hidden)
                .background(OuraTheme.Colors.background)
                .disabled(isSaving)

                if isSaving {
                    ZStack {
                        Color.black.opacity(0.28).ignoresSafeArea()
                        VStack(spacing: 12) {
                            ProgressView().tint(OuraTheme.Colors.accent).scaleEffect(1.2)
                            Text("Menyimpan stok...")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(OuraTheme.Colors.textSecondary)
                            Text("Mohon tunggu sebentar")
                                .font(.system(size: 11))
                                .foregroundStyle(OuraTheme.Colors.textTertiary)
                        }
                        .padding(24)
                        .background(OuraTheme.Colors.surfaceCard)
                        .clipShape(RoundedRectangle(cornerRadius: OuraTheme.Radius.medium))
                        .shadow(color: .black.opacity(0.15), radius: 16, y: 8)
                    }
                }
            }
            .navigationTitle("Tambah Stok Manual")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Batal") { if !isSaving { dismiss() } }
                        .foregroundStyle(OuraTheme.Colors.accent)
                        .disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button { Task { await save() } } label: {
                        if isSaving {
                            HStack(spacing: 6) {
                                ProgressView().scaleEffect(0.8).tint(OuraTheme.Colors.accent)
                                Text("Menyimpan...")
                            }
                        } else {
                            Text("Simpan")
                        }
                    }
                    .foregroundStyle(canSave && !isSaving ? OuraTheme.Colors.accent : OuraTheme.Colors.textDisabled)
                    .disabled(!canSave || isSaving)
                }
            }
            .task {
                guard hasFabricVariant else { return }
                isLoadingSpec = true
                defer { isLoadingSpec = false }
                do {
                    let specs = try await api.getPatternSpecsForSize(productSku: size.productSku, sizeLabel: size.sizeLabel)
                    relatedSpec = specs.first(where: { $0.productSizeId == size.id && $0.isActive })
                    let materials = try await api.getMaterials()
                    relatedMaterial = materials.first(where: { $0.name == size.fabricVariantName })
                } catch {}
            }
            .interactiveDismissDisabled(isSaving)
        }
        .presentationDetents([.medium, .large])
    }

    private func save() async {
        guard let q = qty, q > 0 else { return }
        isSaving = true; defer { isSaving = false }
        errorMsg = nil
        do {
            if size.isBundle {
                let addQty = Int(q)
                if addQty > maxBundleStock {
                    errorMsg = "Jumlah penambahan melebihi stok komponen tersedia (\(maxBundleStock) paket)."
                    return
                }
                _ = try await api.adjustStock(sku: size.productSku, sizeId: size.id,
                                              qty: addQty, reason: "adjustment",
                                              note: note.trimmingCharacters(in: .whitespaces).isEmpty ? nil : note)
                for item in bundleItems {
                    let deductQty = addQty * item.qtyPerPack
                    _ = try await api.adjustStock(sku: item.productName, sizeId: item.productSizeId,
                                                  qty: -deductQty, reason: "Penambahan stok bundling: \(size.productName)")
                }
            } else if deductBahan {
                if let spec = relatedSpec {
                    _ = try await api.addStockFromBahan(sku: size.productSku, sizeId: size.id,
                                                        qty: Int(q), specId: spec.id,
                                                        productName: size.productName)
                } else if let mat = relatedMaterial,
                          let cutW = manualCutWidth, cutW > 0,
                          let cutL = manualCutLength, cutL > 0 {
                    _ = try await api.addStockManual(sku: size.productSku, sizeId: size.id,
                                                     qty: Int(q), materialId: mat.id,
                                                     cutWidthCm: cutW, cutLengthCm: cutL,
                                                     productName: size.productName)
                } else {
                    errorMsg = "Data bahan tidak lengkap. Nonaktifkan toggle atau lengkapi ukuran kain."
                    return
                }
            } else {
                _ = try await api.adjustStock(sku: size.productSku, sizeId: size.id,
                                              qty: Int(q), reason: "adjustment",
                                              note: note.trimmingCharacters(in: .whitespaces).isEmpty ? nil : note)
            }
            dismiss()
        } catch let e as APIError { errorMsg = e.errorDescription }
        catch { errorMsg = error.localizedDescription }
    }
}

// MARK: - Full-screen image viewer (swipeable TabView)

private struct ProductImageViewer: View {
    let images: [ProductSizeImage]
    let initialIndex: Int
    // v3.62: optional gallery→variant toggle (only for product gallery viewer).
    // allVariants: (sizeId, sizeLabel). variantImageURLs: sizeId -> image URLs it holds.
    // Callback: (sizeId, galleryImageId, shouldAssign).
    var allVariants: [(id: UUID, label: String)]? = nil
    var variantImageURLs: [UUID: Set<String>]? = nil
    var onToggleVariant: ((UUID, UUID, Bool) -> Void)? = nil
    // v3.62: gallery cover action (only for product gallery viewer).
    var onSetCover: ((UUID) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var currentIndex: Int

    init(images: [ProductSizeImage], initialIndex: Int,
         allVariants: [(id: UUID, label: String)]? = nil,
         variantImageURLs: [UUID: Set<String>]? = nil,
         onToggleVariant: ((UUID, UUID, Bool) -> Void)? = nil,
         onSetCover: ((UUID) -> Void)? = nil) {
        self.images = images
        self.initialIndex = initialIndex
        self.allVariants = allVariants
        self.variantImageURLs = variantImageURLs
        self.onToggleVariant = onToggleVariant
        self.onSetCover = onSetCover
        self._currentIndex = State(initialValue: initialIndex)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            TabView(selection: $currentIndex) {
                ForEach(Array(images.enumerated()), id: \.element.id) { idx, img in
                    ZStack {
                        Color.black
                        AsyncImage(url: URL(string: img.imageUrl)) { phase in
                            switch phase {
                            case .success(let image):
                                image
                                    .resizable()
                                    .scaledToFit()
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                            case .failure:
                                VStack(spacing: 12) {
                                    Image(systemName: "exclamationmark.triangle")
                                        .font(.system(size: 32))
                                        .foregroundStyle(.white.opacity(0.6))
                                    Text("Gagal memuat gambar")
                                        .font(.system(size: 14))
                                        .foregroundStyle(.white.opacity(0.6))
                                }
                            case .empty:
                                ProgressView().tint(.white)
                            @unknown default:
                                EmptyView()
                            }
                        }
                    }
                    .tag(idx)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .automatic))
            .indexViewStyle(.page(backgroundDisplayMode: .always))

            VStack {
                HStack {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background(.white.opacity(0.18))
                            .clipShape(Circle())
                    }
                    .accessibilityLabel("Tutup")
                    Spacer()
                    if onSetCover != nil, images.indices.contains(currentIndex) {
                        Button {
                            onSetCover?(images[currentIndex].id)
                        } label: {
                            Image(systemName: "star.fill")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 36, height: 36)
                                .background(.white.opacity(0.18))
                                .clipShape(Circle())
                        }
                        .accessibilityLabel("Jadikan cover")
                    }
                    if let variants = allVariants, !variants.isEmpty,
                       images.indices.contains(currentIndex) {
                        let currentURL = images[currentIndex].imageUrl
                        Menu {
                            ForEach(variants, id: \.id) { v in
                                let checked = variantImageURLs?[v.id]?.contains(currentURL) == true
                                Button {
                                    onToggleVariant?(v.id, images[currentIndex].id, !checked)
                                } label: {
                                    if checked { Label(v.label, systemImage: "checkmark") }
                                    else { Text(v.label) }
                                }
                            }
                        } label: {
                            Image(systemName: "photo.badge.plus")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 36, height: 36)
                                .background(.white.opacity(0.18))
                                .clipShape(Circle())
                        }
                        .accessibilityLabel("Masukkan ke varian")
                    }
                    Text("\(currentIndex + 1) / \(images.count)")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.white.opacity(0.18))
                        .clipShape(Capsule())
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)
                Spacer()
            }
        }
    }
}

// MARK: - TextField style helper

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
