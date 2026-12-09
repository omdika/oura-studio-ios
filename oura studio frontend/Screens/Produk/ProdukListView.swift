import SwiftUI
import PhotosUI

struct ProdukListView: View {
    @EnvironmentObject private var api: APIService

    @AppStorage("eventPriceAdjustmentActive") private var isEventActive: Bool = false
    @AppStorage("eventPriceAdjustmentScrunchie") private var eventAdjustmentScrunchie: Double = 0.0
    @AppStorage("eventPriceAdjustmentPouch") private var eventAdjustmentPouch: Double = 0.0
    @AppStorage("eventPriceAdjustmentAll") private var eventAdjustmentAll: Double = 0.0

    @State private var products: [Product] = []
    @State private var allSizes: [ProductSizeDetail] = []
    @State private var isLoading = true
    @State private var isRefreshing = false
    @State private var isLoadingMore = false
    @State private var currentPage = 1
    @State private var totalPages = 1
    @State private var hasMorePages = true
    @State private var limit = 20
    // v3.81: Statistik dari API terpisah (GET /products/stats), dimuat parallel
    // dengan halaman 1 agar tampil instan tanpa menunggu list penuh.
    @State private var productStats: ProductStats? = nil

    @State private var searchText: String = ""
    @State private var showAddProduct = false
    @State private var showResepStockPicker = false
    @State private var showQRScanner = false
    @State private var showQRGenerator = false
    @State private var showShopeeBulkUpload = false
    // Set right after "Simpan Tanpa Resep" creates a product with no price/stock/HPP yet — drives
    // an auto-navigation into ProdukDetailView so the user can pick which size(s) to fill in.
    @State private var newlyCreatedProduct: Product?
    // Holds the variant resolved from QR scan to push ProdukSizeDetailView in the main NavigationStack
    @State private var scannedDetail: ProductSizeDetail? = nil

    @FocusState private var isSearchFocused: Bool

    @State private var isFilterActive: Bool = false
    @State private var filterFrom: Date = Date()
    @State private var filterTo: Date = Date()
    @State private var additionsByVariant: [UUID: Int] = [:]

    // v3.87: Filter kategori produk (pouch / scrunchie / all default).
    enum ProductCategory: String, CaseIterable {
        case all = "all"
        case pouch = "pouch"
        case scrunchie = "scrunchie"
        var title: String {
            switch self {
            case .all: return "All"
            case .pouch: return "Pouch"
            case .scrunchie: return "Scrunchie"
            }
        }
    }
    @State private var selectedCategory: ProductCategory = .all

    // Single-flight + debounce for list reloads. Back-navigation from detail fires
    // onProductChanged + sheet onDismiss in quick succession on the same reused
    // URLSession connection — without this, parallel loadFirstPage() calls spam the
    // shared HTTP/2 connection and trigger nw_connection timestamp warnings.
    @State private var loadTask: Task<Void, Never>? = nil
    @State private var lastLoadAt: Date? = nil
    // Debounce task untuk search — mencegah request backend pada setiap ketik karakter.
    @State private var searchDebounceTask: Task<Void, Never>? = nil

    private var filtered: [Product] {
        let active = products.filter { !$0.isArchived }

        // v3.87: Filter kategori — server-side via ?category=, difilter ulang client-side
        // sebagai belt-and-suspenders untuk data yang sudah di-load.
        let categoryFiltered = active.filter { product in
            selectedCategory == .all || product.category?.lowercased() == selectedCategory.rawValue.lowercased()
        }

        let dateFiltered = categoryFiltered.filter { product in
            if isFilterActive {
                let sizes = allSizes.filter { $0.productId == product.id && !$0.isArchived }
                return sizes.contains { additionsByVariant[$0.id] != nil }
            }
            return true
        }

        guard !searchText.isEmpty else { return dateFiltered }
        let q = searchText.lowercased()
        return dateFiltered.filter { product in
            product.name.localizedCaseInsensitiveContains(q) ||
            product.sku.localizedCaseInsensitiveContains(q) ||
            allSizes
                .filter { $0.productId == product.id }
                .contains {
                    $0.sizeLabel.localizedCaseInsensitiveContains(q) ||
                    ($0.fabricVariantName?.localizedCaseInsensitiveContains(q) ?? false)
                }
        }
    }

    private var filteredProductsToDisplay: [Product] {
        filtered
    }

    // v3.81: Statistik dari API (GET /products/stats) — mencerminkan seluruh data
    // non-archived di backend, bukan hanya subset yang sudah di-load. Fallback ke
    // client-side calculation saat stats belum tersedia (error / pertama kali load).
    // v3.87: Statistik dihormati filter kategori. productStats di-fetch dengan
    // parameter category saat selectedCategory != .all, jadi sudah per-kategori.
    // Fallback client-side dari products/allSizes yang sudah server-filtered.
    private var totalProductsCount: Int {
        productStats?.totalProduk ?? products.filter { !$0.isArchived }.count
    }

    private var totalStockQty: Int {
        if let stats = productStats { return stats.totalStok }
        return categorySizes.reduce(0) { $0 + $1.currentStockQty }
    }

    private var outOfStockCount: Int {
        if let stats = productStats { return stats.stokKosong }
        return categorySizes.filter { $0.currentStockQty == 0 }.count
    }

    private var totalVarianCount: Int {
        if let stats = productStats { return stats.totalVarian }
        return categorySizes.count
    }

    // v3.87: ID produk non-archived dalam kategori yang dipilih. products sudah
    // difilter server-side via ?category=, cukup untuk korelasi size.
    private var categoryProductIds: Set<UUID> {
        Set(products.filter { !$0.isArchived }.map(\.id))
    }

    // v3.87: Varian non-archived milik produk dalam kategori yang dipilih.
    private var categorySizes: [ProductSizeDetail] {
        allSizes.filter { !$0.isArchived && categoryProductIds.contains($0.productId) }
    }

    // v3.87: Jumlah varian per label ukuran (XS, S, M, L, XL, XXL, Free Size)
    // dari varian yang lolos filter kategori + search + tanggal.
    private var sizeCountByLabel: [(label: String, count: Int)] {
        let order = ["XS", "S", "M", "L", "XL", "XXL", "Free Size"]
        let productIds = Set(filteredProductsToDisplay.map(\.id))
        let sizes = allSizes.filter { s in
            !s.isArchived && productIds.contains(s.productId)
        }
        let grouped = Dictionary(grouping: sizes) { $0.sizeLabel.uppercased() }
        return order.map { label in
            (label: label, count: grouped[label]?.count ?? 0)
        }
    }

    // v3.60: varian yang tampil (ikut search + filter tanggal) untuk hitung fallbackModal / unpriced.
    private var visibleSizesForValuation: [ProductSizeDetail] {
        let ids = Set(filteredProductsToDisplay.map(\.id))
        return allSizes.filter { s in
            !s.isArchived && ids.contains(s.productId)
            && (!isFilterActive || additionsByVariant[s.id] != nil)
        }
    }

    // v3.81: modal & omset dari API stats; fallbackModal & unpriced tetap dihitung
    // client-side dari varian yang terlihat (banner footnote).
    private var stockValuation: (modal: Double, omset: Double, fallbackModal: Int, unpriced: Int) {
        let modal = productStats?.nilaiModal ?? visibleSizesForValuation.reduce(0) { acc, s in
            guard s.currentStockQty > 0 else { return acc }
            return acc + Double(s.currentStockQty) * (s.effectiveHppBreakdown?.total ?? s.sellingPrice ?? 0)
        }
        let omset = productStats?.potensiOmset ?? visibleSizesForValuation.reduce(0) { acc, s in
            guard s.currentStockQty > 0 else { return acc }
            return acc + Double(s.currentStockQty) * (s.sellingPrice ?? 0)
        }
        let (fallbackModal, unpriced) = visibleSizesForValuation.reduce((0, 0)) { acc, s in
            guard s.currentStockQty > 0 else { return acc }
            let hpp = s.effectiveHppBreakdown?.total
            let price = s.sellingPrice
            return (acc.0 + ((hpp == nil && price != nil) ? 1 : 0),
                    acc.1 + ((hpp == nil && price == nil) ? 1 : 0))
        }
        return (modal, omset, fallbackModal, unpriced)
    }

    // iOS 16 workaround: mengubah visibility nav bar di tengah push-transition
    // (search focus berubah saat tap row) bikin deadlock UINavigationBar -> freeze.
    // iOS 17+ sudah rewrite layout nav bar jadi aman. Double kondisi:
    // iOS 16 selalu .visible, iOS 17+ ikut isSearchFocused seperti semula.
    private var navBarVisibility: Visibility {
        if #available(iOS 17, *) {
            return isSearchFocused ? .hidden : .visible
        } else {
            return .visible
        }
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            ScrollView {
                VStack(spacing: 0) {
                    searchHeaderField
                        .padding(.horizontal, OuraTheme.Spacing.horizontal)
                        .padding(.top, 10)
                        .padding(.bottom, 6)
                        .animation(.easeInOut(duration: 0.2), value: isSearchFocused)
                    
                    Divider().overlay(OuraTheme.Colors.separator)

                    // v3.87: Filter kategori produk
                    categoryFilterSection

                    Group {
                        // Soft reload: cache tetap tampil saat kembali dari detail.
                        // Full-screen spinner hanya saat list masih kosong (buka pertama).
                        if isLoading && products.isEmpty {
                            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else if products.filter({ !$0.isArchived }).isEmpty && !isRefreshing {
                            emptyView
                        } else {
                            productList
                        }
                    }
                    // Tap di luar search field (list area, empty area) untuk hide keyboard
                    .contentShape(Rectangle())
                    .simultaneousGesture(
                        TapGesture().onEnded {
                            if isSearchFocused { isSearchFocused = false }
                        }
                    )
                }
            }
            .refreshable { await loadFirstPage(force: true) }
            .scrollDismissesKeyboard(.immediately)
            .background(OuraTheme.Colors.background)
            .onChange(of: searchText) { _ in
                // Debounce 400 ms agar tidak request backend pada setiap ketik karakter.
                searchDebounceTask?.cancel()
                searchDebounceTask = Task {
                    try? await Task.sleep(nanoseconds: 400_000_000) // 400 ms
                    guard !Task.isCancelled else { return }
                    requestReload(force: true)
                }
            }

            OuraFABMenu {
                Button { showAddProduct = true } label: {
                    Label("Buat Produk Baru", systemImage: "plus")
                }
                Button { showResepStockPicker = true } label: {
                    Label("Tambah Stok dari Resep", systemImage: "shippingbox")
                }
            }
                .padding(.trailing, OuraTheme.Spacing.horizontal)
                .padding(.bottom, 20)
        }
        .navigationTitle("Produk")
        .navigationBarTitleDisplayMode(.large)
        .toolbar(navBarVisibility, for: .navigationBar)
        .onChange(of: isFilterActive) { _ in
            requestReload(force: true)
        }
        // v3.87: ganti kategori → muat ulang list dan stats per kategori baru.
        .onChange(of: selectedCategory) { _ in
            requestReload(force: true)
        }
        // .task re-fire saat pop dari detail (SwiftUI cancel + restart task saat view
        // disappear/appear). Guard products.isEmpty agar kembali ke list instan dari
        // cache; update terbaru jalan silent via onProductChanged.
        .task {
            if products.isEmpty {
                await loadFirstPage(force: true)
            }
        }
        .toolbar {
            // Split across leading/trailing (not grouped together on one side) so the two very
            // similar-looking QR icons (qrcode.viewfinder vs qrcode) read as two distinct actions
            // instead of blurring into what looks like a single control.
            ToolbarItem(placement: .navigationBarLeading) {
                Button { showQRScanner = true } label: {
                    Image(systemName: "qrcode.viewfinder")
                }
                .foregroundStyle(OuraTheme.Colors.accent)
                .accessibilityLabel("Scan QR")
            }
            ToolbarItem(placement: .primaryAction) {
                HStack(spacing: 16) {
                    Button { showShopeeBulkUpload = true } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .foregroundStyle(OuraTheme.Colors.accent)
                    .accessibilityLabel("Ekspor Shopee")

                    Button { showQRGenerator = true } label: {
                        Image(systemName: "qrcode")
                    }
                    .foregroundStyle(OuraTheme.Colors.accent)
                    .accessibilityLabel("Generator QR")
                }
            }
        }
        .sheet(isPresented: $showShopeeBulkUpload) {
            ShopeeBulkUploadSheet()
                .environmentObject(api)
        }
        .sheet(isPresented: $showAddProduct, onDismiss: { requestReload() }) {
            TambahProdukBaruSheet(onCreatedWithoutRecipe: { newlyCreatedProduct = $0 })
        }
        .sheet(isPresented: $showResepStockPicker) {
            ResepStockPickerSheet()
                .environmentObject(api)
        }
        .sheet(item: $newlyCreatedProduct, onDismiss: { requestReload() }) { product in
            NavigationStack {
                ProdukDetailView(product: product)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Tutup") { newlyCreatedProduct = nil }
                                .foregroundStyle(OuraTheme.Colors.accent)
                        }
                    }
            }
        }
        .sheet(isPresented: $showQRScanner) {
            QRScannerSheet(mode: .stockInOnly, onProductScanned: { size in
                scannedDetail = size
            })
                .environmentObject(api)
        }
        .navigationDestination(isPresented: Binding(
            get: { scannedDetail != nil },
            set: { if !$0 { scannedDetail = nil } }
        )) {
            if let detail = scannedDetail {
                ProdukSizeDetailView(productSize: detail)
                    .environmentObject(api)
            }
        }
        .sheet(isPresented: $showQRGenerator) {
            QRGeneratorView(initialIsFilterActive: isFilterActive,
                            initialFilterFrom: filterFrom,
                            initialFilterTo: filterTo,
                            initialSearchText: searchText)
                .environmentObject(api)
        }
    }

    private var searchHeaderField: some View {
        HStack(spacing: 8) {
            // Textfield
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(OuraTheme.Colors.textTertiary)
                    .font(.system(size: 14))
                TextField("Cari produk atau bahan...", text: $searchText)
                    .font(.system(size: 14))
                    .foregroundStyle(OuraTheme.Colors.textPrimary)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .focused($isSearchFocused)
                if !searchText.isEmpty {
                    Button { searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(OuraTheme.Colors.textTertiary)
                            .font(.system(size: 14))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(OuraTheme.Colors.surfaceCard)
            .clipShape(RoundedRectangle(cornerRadius: OuraTheme.Radius.medium))
            .overlay(
                RoundedRectangle(cornerRadius: OuraTheme.Radius.medium)
                    .stroke(OuraTheme.Colors.border, lineWidth: 0.75)
            )
            
            // X button (Cancel/Clear search)
            if isSearchFocused {
                Button {
                    searchText = ""
                    isSearchFocused = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(OuraTheme.Colors.textPrimary)
                        .frame(width: 32, height: 32)
                        .background(OuraTheme.Colors.border)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .transition(.scale.combined(with: .opacity))
            }
            
            // Shortcut QR Generator button (only visible when search is active/focused)
            if isSearchFocused {
                Button {
                    showQRGenerator = true
                } label: {
                    Image(systemName: "qrcode")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(OuraTheme.Colors.accent)
                        .frame(width: 32, height: 32)
                        .background(OuraTheme.Colors.accentLight)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Shortcut QR")
                .transition(.scale.combined(with: .opacity))
            }
        }
    }

    private var summaryHeaderView: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                statCard(
                    icon: "tag.fill",
                    title: "Total Produk",
                    value: "\(totalProductsCount)",
                    color: OuraTheme.Colors.blueAccent,
                    bg: OuraTheme.Colors.blueBg
                )

                statCard(
                    icon: "square.grid.2x2.fill",
                    title: "Total Varian",
                    value: "\(totalVarianCount) var",
                    color: OuraTheme.Colors.purple,
                    bg: OuraTheme.Colors.purpleBg
                )
            }

            HStack(spacing: 8) {
                statCard(
                    icon: "shippingbox.fill",
                    title: "Total Stok",
                    value: "\(totalStockQty) pcs",
                    color: OuraTheme.Colors.accent,
                    bg: OuraTheme.Colors.accentLight
                )

                statCard(
                    icon: "slash.circle.fill",
                    title: "Stok Kosong",
                    value: "\(outOfStockCount) var",
                    color: OuraTheme.Colors.dangerText,
                    bg: OuraTheme.Colors.dangerBg
                )
            }
        }
    }

    private func statCard(icon: String, title: String, value: String, color: Color, bg: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(color)
                    .frame(width: 20, height: 20)
                    .background(bg)
                    .clipShape(RoundedRectangle(cornerRadius: 6))

                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(OuraTheme.Colors.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }

            Text(value)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(OuraTheme.Colors.textPrimary)
                .lineLimit(1)
                    .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .ouraCard()
    }

    // v3.60: banner full-width Nilai Modal + Potensi Omset (frontend-only).
    private var stockValueBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                stockValueColumn(
                    icon: "banknote.fill",
                    title: "Nilai Modal",
                    value: stockValuation.modal.rupiahFormatted,
                    color: OuraTheme.Colors.accent,
                    bg: OuraTheme.Colors.accentLight
                )
                stockValueColumn(
                    icon: "tag.fill",
                    title: "Potensi Omset",
                    value: stockValuation.omset.rupiahFormatted,
                    color: OuraTheme.Colors.blueAccent,
                    bg: OuraTheme.Colors.blueBg
                )
            }
            if stockValuation.fallbackModal > 0 || stockValuation.unpriced > 0 {
                footnoteText
            }
        }
        .padding(OuraTheme.Spacing.cardPad)
        .ouraCard()
    }

    private func stockValueColumn(icon: String, title: String, value: String, color: Color, bg: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(color)
                    .frame(width: 20, height: 20)
                    .background(bg)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(OuraTheme.Colors.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            Text(value)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(OuraTheme.Colors.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var footnoteText: some View {
        var parts: [String] = []
        if stockValuation.fallbackModal > 0 {
            parts.append("*\(stockValuation.fallbackModal) varian pakai harga jual sbg modal")
        }
        if stockValuation.unpriced > 0 {
            parts.append("\(stockValuation.unpriced) varian tanpa harga tak terhitung")
        }
        return Text(parts.joined(separator: "; "))
            .font(.system(size: 10))
            .foregroundStyle(OuraTheme.Colors.textTertiary)
            .lineLimit(2)
    }

    private var dateFilterSection: some View {
        VStack(spacing: 10) {
            Toggle(isOn: $isFilterActive.animation()) {
                HStack(spacing: 8) {
                    Image(systemName: "calendar.badge.clock")
                        .font(.system(size: 14))
                        .foregroundStyle(isFilterActive ? OuraTheme.Colors.greenAccent : OuraTheme.Colors.textSecondary)
                    Text("Filter berdasarkan Tanggal Masuk Stok")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(OuraTheme.Colors.textPrimary)
                }
            }
            .tint(OuraTheme.Colors.greenAccent)
            
            if isFilterActive {
                DateRangeField(from: $filterFrom, to: $filterTo) {
                    requestReload(force: true)
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(OuraTheme.Spacing.cardPad)
        .ouraCard()
    }

    // v3.87: Binding adaptor — ChipSingleSelect pakai ProductCategory? (nil = all),
    // sementara state pakai ProductCategory (.all = default).
    private var selectedCategoryBinding: Binding<ProductCategory?> {
        Binding(
            get: { selectedCategory == .all ? nil : selectedCategory },
            set: { selectedCategory = $0 ?? .all }
        )
    }

    // v3.88: Chip single-select filter kategori (all / pouch / scrunchie) — compact, dengan tombol "All" yang bisa diklik.
    private var categoryFilterSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Kategori")
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(OuraTheme.Colors.textSecondary)
                .padding(.horizontal, OuraTheme.Spacing.cardPad)
                .padding(.top, 4)

            ChipSingleSelect(
                label: "",
                selected: selectedCategoryBinding,
                options: ProductCategory.allCases.map {
                    (value: $0, title: $0.title)
                },
                compact: true
            )
            .padding(.horizontal, OuraTheme.Spacing.cardPad)
            .padding(.bottom, 8)
        }
    }

    // v3.87: Distribusi jumlah size per varian di atas list produk.
    private var sizeDistributionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Size per Varian")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(OuraTheme.Colors.textSecondary)
                .padding(.horizontal, OuraTheme.Spacing.cardPad)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(sizeCountByLabel, id: \.label) { item in
                        VStack(spacing: 4) {
                            Text(item.label)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(OuraTheme.Colors.textPrimary)
                            Text("\(item.count)")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(item.count > 0 ? OuraTheme.Colors.accent : OuraTheme.Colors.textTertiary)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(OuraTheme.Colors.surfaceSheet)
                        .clipShape(Capsule())
                        .overlay(
                            Capsule().stroke(OuraTheme.Colors.border, lineWidth: 1)
                        )
                    }
                }
                .padding(.horizontal, OuraTheme.Spacing.cardPad)
                .padding(.bottom, OuraTheme.Spacing.cardPad)
            }
        }
        .padding(.top, 8)
        .ouraCard()
    }

    private var productList: some View {
        VStack(spacing: 12) {
                // Indikator refresh non-blocking saat soft reload background.
                if isRefreshing {
                    HStack(spacing: 8) {
                        ProgressView().scaleEffect(0.8)
                        Text("Memperbarui…")
                            .font(.system(size: 12))
                            .foregroundStyle(OuraTheme.Colors.textTertiary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                    .transition(.opacity)
                }

                // v3.87: Distribusi jumlah size per varian
                if !filteredProductsToDisplay.isEmpty {
                    sizeDistributionSection
                }

                summaryHeaderView
                    .padding(.bottom, 4)

                if !filteredProductsToDisplay.isEmpty {
                    stockValueBanner
                }

                dateFilterSection

                if filteredProductsToDisplay.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 40))
                            .foregroundStyle(OuraTheme.Colors.textTertiary)
                            .padding(.top, 40)
                        Text("Produk tidak ditemukan")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(OuraTheme.Colors.textSecondary)
                        Text("Coba ganti kata kunci pencarian atau matikan/ubah rentang tanggal filter.")
                            .font(.system(size: 13))
                            .foregroundStyle(OuraTheme.Colors.textTertiary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 32)
                    }
                    .frame(maxWidth: .infinity)
                } else {
                    ForEach(filteredProductsToDisplay) { product in
                        let sizes = allSizes.filter { s in
                            s.productId == product.id && !s.isArchived && (!isFilterActive || additionsByVariant[s.id] != nil)
                        }
                        ProductGroupRow(
                            product: product,
                            sizes: sizes,
                            additionsByVariant: additionsByVariant,
                            onProductChanged: { requestReload() }
                        )
                        .onAppear {
                            // v3.67: prefetch saat 5 baris terakhir tampil, bukan
                            // hanya baris terakhir persis. onAppear baris terakhir
                            // bersifat satu-kali: kalau terkonsumsi saat
                            // isLoadingMore masih true (bulk lambat), pagination
                            // macet permanen. Threshold membuat stall mustahil
                            // tanpa scroll balik yang disengaja.
                            let list = filteredProductsToDisplay
                            if let idx = list.firstIndex(where: { $0.id == product.id }),
                               idx >= max(0, list.count - 5),
                               hasMorePages && !isLoadingMore {
                                Task { await loadMoreProducts() }
                            }
                        }
                    }

                    if isLoadingMore {
                        HStack {
                            Spacer()
                            ProgressView()
                                .padding(.vertical, 12)
                            Spacer()
                        }
                    }
                }
            }
            .padding(.horizontal, OuraTheme.Spacing.horizontal)
            .padding(.top, 12)
            .padding(.bottom, 100)
    }

    private var emptyView: some View {
        VStack(spacing: 12) {
            Image(systemName: "tag")
                .font(.system(size: 40))
                .foregroundStyle(OuraTheme.Colors.textTertiary)
            Text(searchText.isEmpty ? "Belum ada produk" : "Produk tidak ditemukan")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(OuraTheme.Colors.textSecondary)
            if searchText.isEmpty {
                Text("Tambah produk untuk mulai mencatat penjualan")
                    .font(.system(size: 13))
                    .foregroundStyle(OuraTheme.Colors.textTertiary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Debounced entry point for non-async callers (onDismiss, onProductChanged).
    /// Cancels any in-flight reload and skips bursts < 1s apart unless forced.
    private func requestReload(force: Bool = false) {
        if !force, let last = lastLoadAt, Date().timeIntervalSince(last) < 1.0 { return }
        loadTask?.cancel()
        loadTask = Task { await loadFirstPage(force: force) }
    }

    private func loadFirstPage(force: Bool = false) async {
        // Single-flight: ignore overlapping reloads (e.g. pop from detail fires
        // onProductChanged while .task/refresh is still running).
        if (isLoading || isRefreshing) && !force { return }
        if !force, let last = lastLoadAt, Date().timeIntervalSince(last) < 1.0 { return }
        if Task.isCancelled { return }
        // Soft reload: kalau cache sudah ada, jangan tampilkan full-screen spinner.
        // Tampilkan data lama + indikator kecil, swap saat fetch selesai.
        let silent = !products.isEmpty
        if silent {
            isRefreshing = true
        } else {
            isLoading = true
        }
        lastLoadAt = Date()
        defer {
            isLoading = false
            isRefreshing = false
        }
        currentPage = 1

        // v3.81: Muat statistik dari endpoint terpisah PARALLEL dengan halaman pertama,
        // agar angka total / nilai modal / potensi omset tampil instan tanpa menunggu
        // list produk selesai load semua halaman.
        // v3.87: kirim parameter category agar stats difilter per kategori.
        async let statsFetched: ProductStats? = try? await api.getProductStats(category: selectedCategory.rawValue)

        // v3.57 fix: date filter was invisible for products beyond page 1
        // (SCRSATARMPIN at 45/67, size 239/441) because we only fetched page 1
        // (20 products / 60 sizes) then filtered locally against additionsByVariant.
        // When isFilterActive, fetch ledger first then load ALL pages so every
        // product with stock additions is present for filtering.
        if isFilterActive {
            var ledgerAdditions: [UUID: Int] = [:]
            do {
                let entries = try await api.getStockLedger(from: filterFrom, to: filterTo)
                ledgerAdditions = Dictionary(grouping: entries, by: { $0.productSizeId })
                    .mapValues { entries in entries.reduce(0) { $0 + $1.changeQty } }
                    .filter { $0.value > 0 }
            } catch {
                print("⚠️ [v3.57] Gagal memuat stock ledger dari backend: \(error)")
            }
            if Task.isCancelled { return }
            additionsByVariant = ledgerAdditions

            // Load full dataset so filter can find products beyond page 1.
            // 67 products / 441 sizes → ~3 + 8 requests, acceptable vs missing results.
            // v3.87: kirim parameter category agar data yang difilter tanggal juga
            // difilter per kategori.
            let allProds = await fetchAllProducts(category: selectedCategory.rawValue)
            let allSz = await fetchAllProductSizes()
            if Task.isCancelled { return }
            if !allProds.isEmpty { products = allProds }
            if !allSz.isEmpty { allSizes = allSz }
            // v3.75: warm QR catalog
            QRCatalogStore.shared.store(products: products, sizesByProduct: Dictionary(grouping: allSizes.filter { !$0.isArchived }, by: { $0.productId }))
            totalPages = 1
            hasMorePages = false
        } else if !searchText.isEmpty {
            // v3.81: Pencarian via backend ?search=, hanya halaman 1 (bukan
            // fetchAllProducts load-all-then-filter client-side). Backend sudah
            // filter Product.name.ilike server-side, jadi list muncul cepat tanpa
            // memuat semua halaman. Pagination tetap berjalan normal.
            guard let resP = try? await api.getProducts(page: 1, limit: limit, search: searchText, category: selectedCategory.rawValue) else {
                // Gagal jangan kosongkan cache yang tampil; stats masih di-set di bawah.
                productStats = try? await statsFetched
                return
            }
            if Task.isCancelled { return }

            let pageSizes = await fetchAllSizesBulk()
            if Task.isCancelled { return }
            products = resP.data
            totalPages = resP.totalPages
            hasMorePages = (resP.nextPage != nil)

            if !pageSizes.isEmpty {
                let wanted = Set(resP.data.map(\.id))
                allSizes = pageSizes.filter { wanted.contains($0.productId) }
            }
            // v3.75: warm QR catalog
            QRCatalogStore.shared.store(products: products, sizesByProduct: Dictionary(grouping: allSizes.filter { !$0.isArchived }, by: { $0.productId }))
            additionsByVariant = [:]
        } else {
            // Default (tanpa search, tanpa filter tanggal): halaman 1 dengan pagination.
            // v3.87: kirim parameter category untuk filter server-side.
            guard let resP = try? await api.getProducts(page: 1, limit: limit, search: nil, category: selectedCategory.rawValue) else {
                productStats = try? await statsFetched
                return
            }
            if Task.isCancelled { return }

            // v3.67: assign products + sizes TOGETHER after the bulk (atomic seperti
            // 2184526) agar kartu tidak sempat kosong dan trigger last-row tetap waras.
            let pageSizes = await fetchAllSizesBulk()
            if Task.isCancelled { return }
            products = resP.data
            totalPages = resP.totalPages
            hasMorePages = (resP.nextPage != nil)

            if !pageSizes.isEmpty {
                let wanted = Set(resP.data.map(\.id))
                allSizes = pageSizes.filter { wanted.contains($0.productId) }
            }
            // v3.75: warm QR catalog
            QRCatalogStore.shared.store(products: products, sizesByProduct: Dictionary(grouping: allSizes.filter { !$0.isArchived }, by: { $0.productId }))

            additionsByVariant = [:]
        }

        // v3.81: Simpan statistik (selalu di-set, meskipun fetch produk gagal transient).
        productStats = try? await statsFetched
    }

    // v3.66: single bulk sizes fetch with sequential pages (1 connection at a
    // time). Replaces the N-parallel per-SKU TaskGroup burst that saturated
    // the DB pool on FastAPI Cloud (us-east-1 → Seoul RTT × 20 parallel).
    // Callers correlate client-side by productId — same rows, no extra requests.
    private func fetchAllSizesBulk() async -> [ProductSizeDetail] {
        var result: [ProductSizeDetail] = []
        var page = 1
        while true {
            if Task.isCancelled { break }
            guard let res = try? await api.getAllProductSizes(page: page, limit: 500) else { break }
            result.append(contentsOf: res.data)
            if res.nextPage == nil { break }
            page += 1
            if page > 10 { break } // safety guard (10×500 rows)
        }
        return result
    }

    // v3.57 helper: fetch all pages sequentially (used only when date filter active)
    // v3.87: terima parameter category untuk filter server-side per halaman.
    private func fetchAllProducts(category: String? = nil) async -> [Product] {
        var result: [Product] = []
        var page = 1
        while true {
            if Task.isCancelled { break }
            guard let res = try? await api.getProducts(page: page, limit: limit, category: category) else { break }
            result.append(contentsOf: res.data)
            if res.nextPage == nil { break }
            page += 1
            if page > 50 { break } // safety guard
        }
        return result
    }

    private func fetchAllProductSizes() async -> [ProductSizeDetail] {
        // v3.66: delegate to the bulk helper (fewer sequential requests, same rows).
        await fetchAllSizesBulk()
    }

    private func loadMoreProducts() async {
        // v3.57: when date filter active we already loaded full dataset, no pagination needed
        guard !isFilterActive else { return }
        guard !isLoadingMore && hasMorePages else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        let nextPage = currentPage + 1

        do {
            // v3.81: saat search aktif, kirim parameter search ke halaman berikutnya
            // agar hasil tetap difilter server-side (bukan load-all client-side).
            // v3.87: kirim parameter category untuk filter server-side.
            let resP = try await api.getProducts(page: nextPage, limit: limit,
                                                 search: searchText.isEmpty ? nil : searchText,
                                                 category: selectedCategory.rawValue)
            if Task.isCancelled { return }

            let newProducts = resP.data.filter { newP in !products.contains(where: { $0.id == newP.id }) }
            // v3.67: fetch sizes SEBELUM append (atomic seperti 2184526). Append
            // duluan langsung menggeser `filtered.last` ke baris baru; user yang
            // scroll cepat sampai bawah selama bulk (~detik) akan menghanguskan
            // onAppear satu-kali baris terakhir saat isLoadingMore masih true —
            // pagination macet permanen di 40 (tepat satu loadMore). Bulk tetap
            // sequential/ramah-pool seperti v3.66.
            let wanted = Set(newProducts.map(\.id))
            let bulk = await fetchAllSizesBulk()
            if Task.isCancelled { return }
            let newSizes = bulk.filter { wanted.contains($0.productId) }
                .filter { ns in !allSizes.contains(where: { $0.id == ns.id }) }

            // Publish atomic: produk + varian + state halaman bersamaan agar
            // onAppear baris terakhir selalu fresh setelah load selesai.
            products.append(contentsOf: newProducts)
            // Jangan wipe saat bulk gagal transient (bulk==[] padahal halaman
            // punya varian): pertahankan cache lama, bukan kosongkan semua kartu.
            if !bulk.isEmpty {
                allSizes.append(contentsOf: newSizes)
            }

            currentPage = nextPage
            totalPages = resP.totalPages
            hasMorePages = (resP.nextPage != nil)
        } catch {
            print("⚠️ [v3.56] Error loadMoreProducts: \(error)")
        }
    }
}

// MARK: - Product group row

/// v3.66: bounds concurrent per-card gallery fallback fetches (reference:
/// 2184526 display behavior). The list cover (`product.coverImageURL`,
/// backend v3.65) is primary and costs 0 requests; this limiter only guards
/// the fallback path so it can never become an N-parallel burst again.
private actor CoverFetchLimiter {
    static let shared = CoverFetchLimiter()
    private var running = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private let maxConcurrent = 3

    func acquire() async {
        if running < maxConcurrent {
            running += 1
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        if !waiters.isEmpty {
            waiters.removeFirst().resume()
        } else {
            running = max(0, running - 1)
        }
    }
}

private struct ProductGroupRow: View {
    @EnvironmentObject private var api: APIService
    @AppStorage("eventPriceAdjustmentActive") private var isEventActive: Bool = false
    @AppStorage("eventPriceAdjustmentScrunchie") private var eventAdjustmentScrunchie: Double = 0.0
    @AppStorage("eventPriceAdjustmentPouch") private var eventAdjustmentPouch: Double = 0.0
    @AppStorage("eventPriceAdjustmentAll") private var eventAdjustmentAll: Double = 0.0

    let product: Product
    let sizes: [ProductSizeDetail]
    var additionsByVariant: [UUID: Int] = [:]
    let onProductChanged: () -> Void

    @State private var selectedGroupForUpload: SizeGroup? = nil
    @State private var targetSizeDetail: ProductSizeDetail? = nil
    @State private var showVariantSelection = false
    @State private var selectedPhotos: [PhotosPickerItem] = []
    @State private var isPhotoPickerPresented = false
    @State private var isUploading = false
    @State private var showPhotoSourceDialog = false
    @State private var showCamera = false
    @State private var capturedCameraImage: UIImage?
    // v3.66: seeded from GET /products cover (0 requests). Falls back to one
    // bounded gallery fetch (reference 2184526 behavior) when the list has
    // no cover (old backend / product without gallery cover yet).
    @State private var coverURL: String? = nil
    // Cover efektif: hasil fetch fallback (galeri) didahulukan, lalu cover
    // bawaan list. WAJIB dibaca UI — baca product.coverImageURL saja akan
    // membuat hasil fallback tidak pernah tampil (placeholder permanen).
    private var effectiveCover: String? { coverURL ?? product.coverImageURL }
    private enum PhotoSource { case gallery, camera }
    @State private var pendingPhotoSource: PhotoSource = .gallery

    private struct SizeGroup: Identifiable {
        let sizeLabel: String
        let variants: [ProductSizeDetail]
        let productCategory: String?
        var id: String { sizeLabel }
        var totalStock: Int { variants.reduce(0) { $0 + $1.currentStockQty } }
        // Falls back to all variants when none have a fabric variant name (e.g. a size created
        // without a resep) -- filtering to only fabric variants would leave this empty, silently
        // zeroing out lowestPrice/isAnyHabis/isAnyMenipis below even when the size does have data.
        // Matches ProdukSizeGroup.displayVariants in ProdukDetailView.swift.
        var displayVariants: [ProductSizeDetail] {
            let withFabric = variants.filter { $0.fabricVariantName != nil }
            return withFabric.isEmpty ? variants : withFabric
        }
        var isAnyHabis: Bool { displayVariants.contains { $0.currentStockQty == 0 } }
        var isAnyMenipis: Bool { displayVariants.contains { $0.isLowStock && $0.currentStockQty > 0 } }
        var lowestPrice: Double? {
            let basePrice = displayVariants.compactMap { $0.sellingPrice }.min()
            guard let basePrice = basePrice else { return nil }
            let adj = EventPriceAdjustmentHelper.adjustment(
                forCategory: productCategory,
                sizeLabel: sizeLabel,
                isActive: UserDefaults.standard.bool(forKey: "eventPriceAdjustmentActive"),
                scrunchie: UserDefaults.standard.double(forKey: "eventPriceAdjustmentScrunchie"),
                pouch: UserDefaults.standard.double(forKey: "eventPriceAdjustmentPouch"),
                all: UserDefaults.standard.double(forKey: "eventPriceAdjustmentAll"))
            return basePrice + adj
        }
        // Flags a size that's completely unconfigured — no stock and no price set on any variant —
        // e.g. right after "Simpan Tanpa Resep" before the user has filled anything in.
        var needsSetup: Bool { totalStock == 0 && lowestPrice == nil }
        var imageCount: Int { variants.compactMap { $0.images }.flatMap { $0 }.count }
    }

    private var groups: [SizeGroup] {
        Dictionary(grouping: sizes, by: \.sizeLabel)
            .map { label, variants in
                SizeGroup(
                    sizeLabel: label,
                    variants: variants.sorted { $0.displayLabel < $1.displayLabel },
                    productCategory: product.category
                )
            }
            .sorted { sizeLabelSortKey($0.sizeLabel) < sizeLabelSortKey($1.sizeLabel) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header → ProdukDetailView (product management)
            NavigationLink(destination: ProdukDetailView(product: product, onProductChanged: onProductChanged)) {
                HStack {
                    // Cover list (0 req) + fallback galeri bounded (2184526).
                    if let cover = effectiveCover, let url = URL(string: cover) {
                        AsyncImage(url: url) { image in
                            image.resizable().aspectRatio(contentMode: .fill)
                        } placeholder: {
                            ZStack { Color.gray.opacity(0.1); ProgressView().scaleEffect(0.6) }
                        }
                        .frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    } else {
                        ZStack {
                            OuraTheme.Colors.border
                            Image(systemName: "photo")
                                .font(.system(size: 16))
                                .foregroundStyle(OuraTheme.Colors.textTertiary)
                        }
                        .frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(product.name)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(OuraTheme.Colors.textPrimary)
                        HStack(spacing: 6) {
                            Text(product.sku)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(OuraTheme.Colors.textTertiary)
                                .padding(.horizontal, 7).padding(.vertical, 2)
                                .background(OuraTheme.Colors.border)
                                .clipShape(Capsule())
                            
                            if let cat = product.category, !cat.isEmpty {
                                let isPouch = cat.lowercased() == "pouch"
                                Text(cat.capitalized)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(isPouch ? OuraTheme.Colors.blueAccent : OuraTheme.Colors.accent)
                                    .padding(.horizontal, 7).padding(.vertical, 2)
                                    .background(isPouch ? OuraTheme.Colors.blueBg : OuraTheme.Colors.accentLight)
                                    .clipShape(Capsule())
                            }
                            if product.isBundle {
                                Text("PAKET")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 7).padding(.vertical, 2)
                                    .background(OuraTheme.Colors.purple)
                                    .clipShape(Capsule())
                            }
                        }
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(OuraTheme.Colors.textTertiary)
                }
                .padding(OuraTheme.Spacing.cardPad)
            }
            .buttonStyle(.plain)

            if !groups.isEmpty {
                Divider().overlay(OuraTheme.Colors.separator)
                    .padding(.horizontal, OuraTheme.Spacing.cardPad)

                VStack(spacing: 0) {
                    ForEach(groups) { group in
                        let groupAdditions = group.variants.reduce(0) { $0 + (additionsByVariant[$1.id] ?? 0) }
                        
                        // Each size label row → ProdukSizeGroupView (fabric variants)
                        NavigationLink(destination: ProdukSizeGroupView(product: product, sizeLabel: group.sizeLabel, onProductChanged: onProductChanged)) {
                            HStack(spacing: 10) {
                                HStack(spacing: 6) {
                                    Rectangle()
                                        .fill(OuraTheme.Colors.border)
                                        .frame(width: 2, height: 14)
                                        .clipShape(Capsule())
                                    Text(group.sizeLabel)
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(OuraTheme.Colors.textPrimary)
                                    if group.needsSetup {
                                        Image(systemName: "star.fill")
                                            .font(.system(size: 8))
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
                                    if groupAdditions > 0 {
                                        OuraTag(text: "+\(groupAdditions) masuk",
                                                color: OuraTheme.Colors.greenAccent,
                                                bg: OuraTheme.Colors.greenBg)
                                    } else if group.isAnyHabis {
                                        OuraTag(text: "Habis",
                                                color: OuraTheme.Colors.dangerText,
                                                bg: OuraTheme.Colors.dangerBg)
                                    } else if group.isAnyMenipis {
                                        OuraTag(text: "Menipis",
                                                color: OuraTheme.Colors.warningText,
                                                bg: OuraTheme.Colors.warningBg)
                                    }
                                    if group.displayVariants.count > 1 {
                                        Text("\(group.displayVariants.count) varian")
                                            .font(.system(size: 11))
                                            .foregroundStyle(OuraTheme.Colors.textTertiary)
                                    }
                                }
                                Spacer()
                                VStack(alignment: .trailing, spacing: 1) {
                                    if let price = group.lowestPrice {
                                        Text(price.rupiahFormatted)
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(OuraTheme.Colors.textPrimary)

                                        let isEventActive = UserDefaults.standard.bool(forKey: "eventPriceAdjustmentActive")
                                        if isEventActive {
                                            let scrunchieAmt = UserDefaults.standard.double(forKey: "eventPriceAdjustmentScrunchie")
                                            let pouchAmt = UserDefaults.standard.double(forKey: "eventPriceAdjustmentPouch")
                                            let allAmt = UserDefaults.standard.double(forKey: "eventPriceAdjustmentAll")
                                            let adjAmt = EventPriceAdjustmentHelper.adjustment(
                                                forCategory: group.productCategory,
                                                sizeLabel: group.sizeLabel,
                                                isActive: isEventActive,
                                                scrunchie: scrunchieAmt,
                                                pouch: pouchAmt,
                                                all: allAmt)
                                            if adjAmt > 0 {
                                                Text("Event +\(adjAmt.rupiahFormatted)")
                                                    .font(.system(size: 9))
                                                    .foregroundStyle(OuraTheme.Colors.accent)
                                            }
                                        }
                                    } else {
                                        Text("Belum ada harga")
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundStyle(OuraTheme.Colors.warningText)
                                    }
                                    Text("\(group.totalStock) pcs")
                                        .font(.system(size: 11))
                                        .foregroundStyle(OuraTheme.Colors.textTertiary)
                                }
                            }
                            .padding(.horizontal, OuraTheme.Spacing.cardPad)
                            .padding(.vertical, 9)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button {
                                selectedGroupForUpload = group
                                triggerUpload(for: group)
                            } label: {
                                Label("Unggah Foto Varian", systemImage: "photo.badge.plus")
                            }
                        }

                        if group.id != groups.last?.id {
                            Divider()
                                .padding(.leading, OuraTheme.Spacing.cardPad + 18)
                                .overlay(OuraTheme.Colors.separator)
                        }
                    }
                }
            }
        }
        .ouraCard()
        .task {
            // Primary: list cover (free). Fallback: single gallery fetch per
            // card, concurrency-capped so visible cards can never re-create
            // the N-parallel burst.
            if coverURL == nil { coverURL = product.coverImageURL }
            if coverURL == nil {
                await CoverFetchLimiter.shared.acquire()
                if coverURL == nil && !Task.isCancelled {
                    let gallery = (try? await api.getProductImages(sku: product.sku)) ?? []
                    let sorted = gallery.sorted { $0.sortOrder < $1.sortOrder }
                    coverURL = sorted.first(where: { $0.isCover })?.imageUrl ?? sorted.first?.imageUrl
                }
                await CoverFetchLimiter.shared.release()
            }
        }
        .confirmationDialog("Pilih Sumber Foto", isPresented: $showPhotoSourceDialog, titleVisibility: .visible) {
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button("Ambil Foto") {
                    pendingPhotoSource = .camera
                    presentPhotoPickerAfterSource()
                }
            }
            Button("Pilih dari Galeri") {
                pendingPhotoSource = .gallery
                presentPhotoPickerAfterSource()
            }
            Button("Batal", role: .cancel) {}
        } message: {
            Text("Pilih cara menambahkan foto varian")
        }
        .confirmationDialog("Pilih Varian Kain", isPresented: $showVariantSelection, titleVisibility: .visible) {
            if let group = selectedGroupForUpload {
                ForEach(group.variants) { variant in
                    Button(variant.fabricVariantName ?? "Default") {
                        targetSizeDetail = variant
                        if pendingPhotoSource == .camera {
                            showCamera = true
                        } else {
                            isPhotoPickerPresented = true
                        }
                    }
                }
                Button("Batal", role: .cancel) {}
            }
        } message: {
            Text("Pilih varian kain untuk ukuran \(selectedGroupForUpload?.sizeLabel ?? "")")
        }
        .photosPicker(isPresented: $isPhotoPickerPresented, selection: $selectedPhotos, maxSelectionCount: 5, matching: .images)
        .sheet(isPresented: $showCamera) {
            CameraPicker(selectedImage: $capturedCameraImage)
                .ignoresSafeArea()
        }
        .onChange(of: selectedPhotos) { newItems in
            Task {
                await handlePhotoSelection(newItems)
            }
        }
        .onChange(of: capturedCameraImage) { newImage in
            guard let img = newImage else { return }
            Task { await handleCameraCapture(img) }
            capturedCameraImage = nil
        }
    }

    private func triggerUpload(for group: SizeGroup) {
        selectedGroupForUpload = group
        showPhotoSourceDialog = true
    }

    private func presentPhotoPickerAfterSource() {
        guard let group = selectedGroupForUpload else { return }
        if group.variants.count == 1 {
            targetSizeDetail = group.variants[0]
            if pendingPhotoSource == .camera {
                showCamera = true
            } else {
                isPhotoPickerPresented = true
            }
        } else if group.variants.count > 1 {
            showVariantSelection = true
        }
    }

    private func handlePhotoSelection(_ newItems: [PhotosPickerItem]) async {
        guard let variant = targetSizeDetail, !newItems.isEmpty else { return }
        
        isUploading = true
        defer {
            isUploading = false
            selectedPhotos = []
            targetSizeDetail = nil
        }
        
        for item in newItems {
            guard let data = try? await item.loadTransferable(type: Data.self),
                  let uiImage = UIImage(data: data) else { continue }
            
            guard let compressedData = ImageCompressor.compressToJPEG(image: uiImage) else { continue }
            
            do {
                _ = try await api.uploadProductSizeImage(sku: variant.productSku, sizeId: variant.id, imageData: compressedData)
            } catch {
                print("⚠️ Gagal mengunggah foto: \(error)")
            }
        }
        
        onProductChanged()
    }

    private func handleCameraCapture(_ image: UIImage) async {
        guard let variant = targetSizeDetail else { return }
        isUploading = true
        defer {
            isUploading = false
            targetSizeDetail = nil
        }
        guard let compressedData = ImageCompressor.compressToJPEG(image: image) else {
            print("⚠️ Gagal mengompresi gambar kamera")
            return
        }
        do {
            _ = try await api.uploadProductSizeImage(sku: variant.productSku, sizeId: variant.id, imageData: compressedData)
        } catch {
            print("⚠️ Gagal mengunggah foto kamera: \(error)")
        }
        onProductChanged()
    }
}

