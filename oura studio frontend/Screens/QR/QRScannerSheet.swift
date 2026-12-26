import SwiftUI
import VisionKit
import Vision

// MARK: - Scan Mode

enum QRScanMode {
    case any
    case sellOnly
    case stockInOnly
    case addToExistingSale // NEW: For adding to an already open sales sheet
}

// MARK: - Scan State

private enum ScanState: Equatable {
    case scanning
    case resolving
    case resolved(ProductSizeDetail)
    case error(String)

    static func == (lhs: ScanState, rhs: ScanState) -> Bool {
        switch (lhs, rhs) {
        case (.scanning, .scanning):         return true
        case (.resolving, .resolving):       return true
        case (.error(let a), .error(let b)): return a == b
        case (.resolved(let a), .resolved(let b)): return a.id == b.id
        default: return false
        }
    }
}

// MARK: - Cart Item

private struct CartItem: Identifiable {
    let id = UUID()
    var size: ProductSizeDetail
    var qty: Int
    var unitPrice: Double
    // v3.68-fix: true bila kasir mengubah harga manual di baris keranjang.
    // Harga manual TIDAK PERNAH ditimpa revalidasi server otomatis.
    var priceEdited: Bool = false

    init(size: ProductSizeDetail) {
        self.size = size
        self.qty = 1
        self.unitPrice = size.sellingPrice ?? 0
    }
}

// MARK: - Toast Message Struct
private struct ToastMessage: Identifiable {
    let id = UUID()
    let text: String
    let iconName: String
    let iconColor: Color
}

// MARK: - Sheet

struct QRScannerSheet: View {
    @EnvironmentObject private var api: APIService
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var tsplPrinterService: TSPLPrinterService
    @Environment(\.dismiss) private var dismiss

    let mode: QRScanMode
    var onProductScanned: ((ProductSizeDetail) -> Void)? = nil // NEW: Callback for addToExistingSale mode

    @State private var scanState: ScanState = .scanning
    @State private var showSellSheet = false
    @State private var showStockSheet = false
    @State private var isShowingPrintPreview = false
    @State private var resolvedSize: ProductSizeDetail? = nil

    // Intercept harga event (logika sama dengan ProdukDetailView / ProdukListView / TambahPenjualanSheet,
    // tidak ada logic baru). Satu sumber kebenaran di UserDefaults via @AppStorage kunci yang sama.
    @AppStorage("eventPriceAdjustmentActive") private var isEventActive: Bool = false
    @AppStorage("eventPriceAdjustmentScrunchie") private var eventAdjustmentScrunchie: Double = 0.0
    @AppStorage("eventPriceAdjustmentPouch") private var eventAdjustmentPouch: Double = 0.0
    @AppStorage("eventPriceAdjustmentAll") private var eventAdjustmentAll: Double = 0.0

    /// Penyesuaian harga event untuk suatu ukuran (logic yang sudah ada di EventPriceAdjustmentHelper).
    private func eventAdjustment(for size: ProductSizeDetail) -> Double {
        EventPriceAdjustmentHelper.adjustment(
            forCategory: size.productCategory,
            sizeLabel: size.sizeLabel,
            isActive: isEventActive,
            scrunchie: eventAdjustmentScrunchie,
            pouch: eventAdjustmentPouch,
            all: eventAdjustmentAll)
    }

    // Cart mode (sellOnly)
    @State private var cartItems: [CartItem] = []
    @State private var showCheckoutSheet = false
    @State private var cartToast: ToastMessage? = nil // Changed to ToastMessage

    // v3.68: instant scan cache — preload katalog sekali, lookup lokal per scan.
    @StateObject private var cache = QRProductCache.shared
    @State private var revalidationNotice: String? = nil

    private var isScanning: Bool {
        scanState == .scanning && !showCheckoutSheet
    }

    private var cartTotal: Double {
        cartItems.reduce(0) { $0 + $1.unitPrice * Double($1.qty) }
    }

    private var cartItemCount: Int {
        cartItems.reduce(0) { $0 + $1.qty }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                if DataScannerViewController.isSupported && DataScannerViewController.isAvailable {
                    DataScannerRepresentable(isActive: isScanning, onScan: handleRawScan)
                        .ignoresSafeArea()
                } else {
                    unsupportedView
                }

                // MARK: - Conditional overlay based on mode
                if mode == .sellOnly {
                    cartModeOverlay
                } else if mode == .addToExistingSale { // NEW: Overlay for addToExistingSale mode
                    VStack {
                        Spacer()
                        addToExistingSaleOverlay
                            .animation(.easeInOut(duration: 0.25), value: scanState)
                    }
                } else { // Existing bottomOverlay for .any, .stockInOnly
                    VStack {
                        Spacer()
                        bottomOverlay
                            .animation(.easeInOut(duration: 0.25), value: scanState)
                    }
                }
            }
            .navigationTitle(mode == .sellOnly ? "Scan & Jual" : "Scan QR Produk")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Tutup") { dismiss() }
                        .foregroundStyle(OuraTheme.Colors.accent)
                }
            }
            // v3.68: preload katalog sekali (skip jika masih fresh TTL 5 mnt).
            .task { await cache.preload(api: api) }
        }
        .sheet(isPresented: $showCheckoutSheet) {
            QRCartCheckoutSheet(
                cartItems: $cartItems,
                onSuccess: {
                    appState.dashboardNeedsRefresh = true
                    dismiss()
                }
            )
            .environmentObject(api)
        }
        .sheet(isPresented: $showSellSheet, onDismiss: {
            if scanState != .scanning { scanState = .scanning }
        }) {
            if let size = resolvedSize {
                ScanToSellSheet(size: size, dismissParent: { dismiss() })
                    .environmentObject(api)
            }
        }
        .sheet(isPresented: $showStockSheet, onDismiss: {
            if scanState != .scanning { scanState = .scanning }
        }) {
            if let size = resolvedSize {
                ScanToStockSheet(size: size, dismissParent: { dismiss() })
                    .environmentObject(api)
            }
        }
    }

    // MARK: - Cart mode overlay

    private var cartModeOverlay: some View {
        ZStack(alignment: .top) {
            // Toast at top
            VStack {
                if let toast = cartToast {
                    HStack(spacing: 8) {
                        Image(systemName: toast.iconName) // Dynamic icon
                            .font(.system(size: 14))
                            .foregroundStyle(toast.iconColor) // Dynamic color
                        Text(toast.text)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Color.black.opacity(0.72))
                    .clipShape(Capsule())
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
                Spacer()
            }
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: cartToast != nil)
            .zIndex(10)

            // Bottom area
            VStack(spacing: 0) {
                Spacer()

                switch scanState {
                case .resolving:
                    resolvingCard
                        .transition(.opacity)
                        .animation(.easeInOut(duration: 0.2), value: scanState)
                case .error(let msg):
                    errorCard(msg)
                        .transition(.opacity)
                        .animation(.easeInOut(duration: 0.2), value: scanState)
                default:
                    EmptyView()
                }

                if cartItems.isEmpty {
                    scanHint
                } else {
                    cartBar
                }

                // v3.68: status katalog cache (tap = force refresh) + notice revalidasi.
                if let notice = revalidationNotice {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 11))
                        Text(notice)
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(Color.orange)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.orange.opacity(0.12))
                    .clipShape(Capsule())
                    .padding(.bottom, 6)
                }
                cacheChip
            }
        }
    }

    // v3.68: chip status katalog — tidak blokir kamera, tap untuk refresh paksa.
    private var cacheChip: some View {
        Button {
            Task { await cache.preload(api: api, force: true) }
        } label: {
            HStack(spacing: 6) {
                if cache.isLoading {
                    ProgressView().scaleEffect(0.7)
                } else {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 10))
                }
                Text(cache.isLoading
                     ? "Memuat katalog…"
                     : "Katalog \(cache.ageText) • \(cache.count) varian")
                    .font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(OuraTheme.Colors.textSecondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.ultraThinMaterial)
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .padding(.bottom, 8)
    }

    // MARK: - Cart bar

    private var cartBar: some View {
        Button { showCheckoutSheet = true } label: {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(OuraTheme.Colors.accent)
                        .frame(width: 34, height: 34)
                    Image(systemName: "cart.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(.white)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text("\(cartItemCount) item")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(OuraTheme.Colors.textPrimary)
                    Text(cartTotal.rupiahFormatted)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(OuraTheme.Colors.accent)
                }

                Spacer()

                HStack(spacing: 5) {
                    Text("Checkout")
                        .font(.system(size: 14, weight: .semibold))
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(OuraTheme.Colors.accentGradient)
                .clipShape(Capsule())
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(.ultraThinMaterial)
            .clipShape(RoundedRectangle(cornerRadius: OuraTheme.Radius.large))
            .padding(.horizontal, 12)
            .padding(.bottom, 44)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Bottom overlay (non-cart mode)

    @ViewBuilder
    private var bottomOverlay: some View {
        switch scanState {
        case .scanning:
            scanHint
        case .resolving:
            resolvingCard
        case .resolved(let size):
            resolvedCard(size)
        case .error(let msg):
            errorCard(msg)
        }
    }

    // MARK: - NEW: Overlay for addToExistingSale mode
    @ViewBuilder
    private var addToExistingSaleOverlay: some View {
        switch scanState {
        case .scanning:
            VStack(spacing: 0) {
                scanHintForAddToExistingSale
                cacheChip
            }
        case .resolving:
            resolvingCard
        case .error(let msg):
            errorCard(msg)
        case .resolved(_): // Resolved state is transient for this mode, immediately goes back to scanning
            EmptyView()
        }
    }

    private var scanHint: some View {
        HStack(spacing: 10) {
            Image(systemName: "qrcode.viewfinder")
                .font(.system(size: 18))
                .foregroundStyle(OuraTheme.Colors.accent)
            Text(mode == .sellOnly
                 ? "Scan QR untuk tambah ke keranjang"
                 : "Arahkan kamera ke QR code produk")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(OuraTheme.Colors.textPrimary)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: OuraTheme.Radius.large))
        .padding(.bottom, 44)
    }

    // MARK: - NEW: Scan hint for addToExistingSale mode
    private var scanHintForAddToExistingSale: some View {
        HStack(spacing: 10) {
            Image(systemName: "qrcode.viewfinder")
                .font(.system(size: 18))
                .foregroundStyle(OuraTheme.Colors.accent)
            Text("Scan QR untuk tambah produk ke penjualan")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(OuraTheme.Colors.textPrimary)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: OuraTheme.Radius.large))
        .padding(.bottom, 44)
    }

    private var resolvingCard: some View {
        HStack(spacing: 12) {
            ProgressView()
            Text("Mencari produk...")
                .font(.system(size: 14))
                .foregroundStyle(OuraTheme.Colors.textSecondary)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(OuraTheme.Colors.surfaceCard)
        .clipShape(RoundedRectangle(cornerRadius: OuraTheme.Radius.large))
        .overlay(RoundedRectangle(cornerRadius: OuraTheme.Radius.large)
            .stroke(OuraTheme.Colors.border, lineWidth: 1))
        .padding(.horizontal, 16)
        .padding(.bottom, 44)
    }

    private func resolvedCard(_ size: ProductSizeDetail) -> some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(OuraTheme.Colors.border)
                .frame(width: 36, height: 4)
                .padding(.top, 10)

            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(size.productName)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(OuraTheme.Colors.textPrimary)
                    HStack(spacing: 6) {
                        Text(size.displayLabel)
                            .font(.system(size: 14))
                            .foregroundStyle(OuraTheme.Colors.textSecondary)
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
                            .accessibilityLabel("\(images.count) foto tersedia")
                        }
                    }
                    HStack(spacing: 16) {
                        Label("Stok: \(size.currentStockQty) pcs", systemImage: "cube.box")
                        if let price = size.sellingPrice, price > 0 {
                            // Harga yang ditampilkan = harga asli + intercept event, konsisten
                            // dengan halaman detail produk, daftar produk, dan kasir.
                            let displayPrice = price + eventAdjustment(for: size)
                            Label(displayPrice.rupiahFormatted, systemImage: "tag")
                                .foregroundStyle(OuraTheme.Colors.textPrimary)
                            if isEventActive, eventAdjustment(for: size) > 0 {
                                Text("Event +\(eventAdjustment(for: size).rupiahFormatted)")
                                    .font(.system(size: 10))
                                    .foregroundStyle(OuraTheme.Colors.accent)
                            }
                        }
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(OuraTheme.Colors.textTertiary)
                }

                // Direct link to variant detail.
                // If parent provides onProductScanned (ProdukListView), tapping dismisses scanner
                // and pushes detail in the main NavigationStack. Otherwise fallback to inline
                // NavigationLink inside the scanner sheet's NavigationStack.
                Group {
                    if onProductScanned != nil {
                        Button {
                            let captured = size
                            dismiss()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                onProductScanned?(captured)
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "eye.fill")
                                    .font(.system(size: 12))
                                Text("Lihat Detail Varian")
                                    .font(.system(size: 13, weight: .semibold))
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 11, weight: .semibold))
                            }
                            .foregroundStyle(OuraTheme.Colors.accent)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(OuraTheme.Colors.accentLight)
                            .clipShape(RoundedRectangle(cornerRadius: OuraTheme.Radius.medium))
                            .overlay(RoundedRectangle(cornerRadius: OuraTheme.Radius.medium)
                                .stroke(OuraTheme.Colors.accent.opacity(0.18), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    } else {
                        NavigationLink(destination: ProdukSizeDetailView(productSize: size).environmentObject(api)) {
                            HStack(spacing: 8) {
                                Image(systemName: "eye.fill")
                                    .font(.system(size: 12))
                                Text("Lihat Detail Varian")
                                    .font(.system(size: 13, weight: .semibold))
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 11, weight: .semibold))
                            }
                            .foregroundStyle(OuraTheme.Colors.accent)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(OuraTheme.Colors.accentLight)
                            .clipShape(RoundedRectangle(cornerRadius: OuraTheme.Radius.medium))
                            .overlay(RoundedRectangle(cornerRadius: OuraTheme.Radius.medium)
                                .stroke(OuraTheme.Colors.accent.opacity(0.18), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .accessibilityLabel("Lihat Detail Varian")

                // Button to Print QR Code Label
                Button {
                    isShowingPrintPreview = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "printer")
                            .font(.system(size: 12))
                        Text("Cetak QR Code Label")
                            .font(.system(size: 13, weight: .semibold))
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(OuraTheme.Colors.accent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(OuraTheme.Colors.accentLight)
                    .clipShape(RoundedRectangle(cornerRadius: OuraTheme.Radius.medium))
                    .overlay(RoundedRectangle(cornerRadius: OuraTheme.Radius.medium)
                        .stroke(OuraTheme.Colors.accent.opacity(0.18), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Cetak QR Code Label")
                .sheet(isPresented: $isShowingPrintPreview) {
                    PrintPreviewSheet(productName: size.productName, sizes: [size])
                        .environmentObject(tsplPrinterService)
                }

                if size.isArchived {
                    Text("Varian ini sudah dinonaktifkan.")
                        .font(.system(size: 13))
                        .foregroundStyle(OuraTheme.Colors.dangerText)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(OuraTheme.Colors.dangerBg)
                        .clipShape(RoundedRectangle(cornerRadius: OuraTheme.Radius.medium))
                }

                if !size.isArchived {
                    VStack(spacing: 10) {
                        if mode != .stockInOnly {
                            Button {
                                resolvedSize = size
                                showSellSheet = true
                            } label: {
                                Text(size.currentStockQty > 0 ? "Catat Penjualan" : "Stok Habis")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 48)
                                    .background(size.currentStockQty > 0
                                        ? OuraTheme.Colors.accentGradient
                                        : LinearGradient(colors: [OuraTheme.Colors.textDisabled],
                                                         startPoint: .leading, endPoint: .trailing))
                                    .clipShape(RoundedRectangle(cornerRadius: OuraTheme.Radius.large))
                            }
                            .buttonStyle(.plain)
                            .disabled(size.currentStockQty == 0)
                        }

                        if mode != .sellOnly {
                            Button {
                                resolvedSize = size
                                showStockSheet = true
                            } label: {
                                Text("Stok Masuk")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(OuraTheme.Colors.accent)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 48)
                                    .background(OuraTheme.Colors.surfaceSheet)
                                    .clipShape(RoundedRectangle(cornerRadius: OuraTheme.Radius.large))
                                    .overlay(RoundedRectangle(cornerRadius: OuraTheme.Radius.large)
                                        .stroke(OuraTheme.Colors.border, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Button { scanState = .scanning } label: {
                    Text("Scan Lagi")
                        .font(.system(size: 14))
                        .foregroundStyle(OuraTheme.Colors.textSecondary)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
            }
            .padding(16)
        }
        .background(OuraTheme.Colors.background)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(color: .black.opacity(0.15), radius: 20, y: -4)
    }

    private func errorCard(_ msg: String) -> some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(OuraTheme.Colors.border)
                .frame(width: 36, height: 4)
                .padding(.top, 10)

            VStack(spacing: 14) {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(OuraTheme.Colors.dangerText)
                    Text(msg)
                        .font(.system(size: 14))
                        .foregroundStyle(OuraTheme.Colors.textPrimary)
                    Spacer()
                }
                .padding(12)
                .background(OuraTheme.Colors.dangerBg)
                .clipShape(RoundedRectangle(cornerRadius: OuraTheme.Radius.medium))

                Button { scanState = .scanning } label: {
                    Text("Scan Lagi")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(OuraTheme.Colors.accent)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(OuraTheme.Colors.surfaceSheet)
                        .clipShape(RoundedRectangle(cornerRadius: OuraTheme.Radius.large))
                        .overlay(RoundedRectangle(cornerRadius: OuraTheme.Radius.large)
                            .stroke(OuraTheme.Colors.border, lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
            .padding(16)
        }
        .background(OuraTheme.Colors.background)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(color: .black.opacity(0.15), radius: 20, y: -4)
    }

    private var unsupportedView: some View {
        VStack(spacing: 16) {
            Image(systemName: "camera.slash")
                .font(.system(size: 48))
                .foregroundStyle(OuraTheme.Colors.textTertiary)
            Text("Kamera tidak tersedia")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(OuraTheme.Colors.textPrimary)
            Text("Fitur scan membutuhkan iOS 16+ dan izin kamera.")
                .font(.system(size: 14))
                .foregroundStyle(OuraTheme.Colors.textSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(OuraTheme.Colors.background)
    }

    // MARK: - Logic

    // v3.68: cache-first scan. Cache-hit → sinkron, tanpa `.resolving`,
    // kamera tetap aktif (throughput <50ms). Cache-miss → fallback 1× fetch.
    private func handleRawScan(_ raw: String) {
        guard scanState == .scanning else { return }
        guard let parsed = cache.parseQR(raw) else { return } // QR asing: abaikan
        let id = parsed.id
        if let cached = cache.lookup(id) {
            deliverScanned(cached, embeddedPrice: parsed.embeddedPrice)
        } else {
            scanState = .resolving
            Task { await resolveMiss(id, embeddedPrice: parsed.embeddedPrice) }
        }
    }

    /// Jalur cepat sinkron untuk cache-hit — tidak menyentuh `.resolving`
    /// agar `isScanning` tetap true dan kamera jalan terus.
    private func deliverScanned(_ size: ProductSizeDetail, embeddedPrice: Double?) {
        // v3.69: bila label v2 membawa harga tapi cache belum punya harga,
        // pakai harga label sebagai prefill + tandai sampai terverifikasi.
        let effective: ProductSizeDetail
        let fromLabel: Bool
        if let emb = embeddedPrice, emb > 0, (size.sellingPrice ?? 0) <= 0 {
            effective = size.withSellingPrice(emb)
            fromLabel = true
        } else {
            effective = size
            fromLabel = false
        }
        if mode == .sellOnly {
            addToCart(effective, priceOverride: embeddedPrice)
            if fromLabel { showEmbeddedNotice(for: effective) }
            triggerBackgroundRevalidate(id: size.id)
        } else if mode == .addToExistingSale {
            // Beep ditangani oleh TambahPenjualanSheet.handleScannedProduct
            // (beda nada success vs stok habis), jadi di sini tidak bunyi ganda.
            onProductScanned?(effective)
            dismiss()
        } else {
            ScanFeedback.success()
            scanState = .resolved(effective)
            if fromLabel { showEmbeddedNotice(for: effective) }
            triggerBackgroundRefreshSingle(id: size.id)
        }
    }

    /// Badge "harga dari label" — dikoreksi/dihapus saat revalidasi selesai.
    private func showEmbeddedNotice(for size: ProductSizeDetail) {
        revalidationNotice = "Harga \(size.displayLabel) dari label, memverifikasi…"
        Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            await MainActor.run { revalidationNotice = nil }
        }
    }

    /// Fallback untuk cache-miss: 1× `GET /product-sizes/{id}`, lalu insert ke cache.
    private func resolveMiss(_ id: UUID, embeddedPrice: Double?) async {
        do {
            let size = try await api.getProductSizeById(id: id)
            cache.upsert(size)
            cache.noteRevalidated(id)
            deliverScannedAfterMiss(size, embeddedPrice: embeddedPrice)
        } catch {
            ScanFeedback.error()
            scanState = .error("Produk tidak ditemukan. QR mungkin sudah tidak aktif.")
        }
    }

    private func deliverScannedAfterMiss(_ size: ProductSizeDetail, embeddedPrice: Double?) {
        // v3.69: prefill harga label bila server belum punya harga.
        let effective: ProductSizeDetail
        if let emb = embeddedPrice, emb > 0, (size.sellingPrice ?? 0) <= 0 {
            effective = size.withSellingPrice(emb)
        } else {
            effective = size
        }
        if mode == .sellOnly {
            addToCart(effective, priceOverride: embeddedPrice)
        } else if mode == .addToExistingSale {
            onProductScanned?(effective)
            dismiss()
        } else {
            ScanFeedback.success()
            scanState = .resolved(effective)
        }
    }

    /// Revalidasi senyap 1 id (debounced 60 dtk). Jika harga/stok berubah,
    /// update baris keranjang + tampilkan notice kuning.
    private func triggerBackgroundRevalidate(id: UUID) {
        guard cache.shouldRevalidate(id) else { return }
        Task {
            let fresh = await cache.revalidateSmart(ids: [id], api: api)
            guard let d = fresh[id] else { return }
            await MainActor.run { applyFreshDetail(d) }
        }
    }

    /// Refresh senyap untuk mode single (.any/.stockInOnly): update kartu resolved.
    private func triggerBackgroundRefreshSingle(id: UUID) {
        guard cache.shouldRevalidate(id) else { return }
        Task {
            let fresh = await cache.revalidateSmart(ids: [id], api: api)
            guard let d = fresh[id] else { return }
            await MainActor.run {
                if case .resolved(let cur) = scanState, cur.id == d.id {
                    scanState = .resolved(d)
                }
            }
        }
    }

    /// Terapkan detail fresh ke baris keranjang: pertahankan qty & harga editan
    /// user, clamp qty bila stok server menyusut.
    private func applyFreshDetail(_ d: ProductSizeDetail) {
        guard let idx = cartItems.firstIndex(where: { $0.size.id == d.id }) else { return }
        let keptQty = cartItems[idx].qty
        let keptPrice = cartItems[idx].unitPrice
        let wasEdited = cartItems[idx].priceEdited
        cartItems[idx].size = d
        cartItems[idx].qty = min(keptQty, max(1, d.currentStockQty))
        // v3.68-fix: ikuti harga server hanya bila kasir belum edit manual.
        if !wasEdited, let freshPrice = d.sellingPrice, freshPrice > 0 {
            cartItems[idx].unitPrice = freshPrice
        }
        let clamped = keptQty != cartItems[idx].qty
        let priceChanged = cartItems[idx].unitPrice != keptPrice
        if clamped || priceChanged {
            revalidationNotice = "Stok/harga \(d.displayLabel) diperbarui dari server."
            Task {
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                await MainActor.run { revalidationNotice = nil }
            }
        }
    }

    private func resolve(_ id: UUID) async {
        // Legacy path dipertahankan untuk kompatibilitas; alur baru via resolveMiss.
        await resolveMiss(id, embeddedPrice: nil)
    }

    // v3.68: priceOverride = harga embedded dari label `oura2:` — dipakai hanya
    // bila cache/server belum punya harga (sellingPrice nil/0).
    private func addToCart(_ size: ProductSizeDetail, priceOverride: Double? = nil) {
        guard size.currentStockQty >= 1 else {
            ScanFeedback.error()
            cartToast = ToastMessage(
                text: "Stok habis — \(size.productName) belum diisi stok",
                iconName: "xmark.circle.fill",
                iconColor: OuraTheme.Colors.dangerText
            )
            scanState = .scanning
            scheduleToastDismiss()
            return
        }
        if let idx = cartItems.firstIndex(where: { $0.size.id == size.id }) {
            let newQty = cartItems[idx].qty + 1
            guard newQty <= size.currentStockQty else {
                ScanFeedback.error()
                cartToast = ToastMessage(
                    text: "Stok \(size.displayLabel) sudah penuh (\(size.currentStockQty) pcs)",
                    iconName: "xmark.circle.fill",
                    iconColor: OuraTheme.Colors.dangerText
                )
                scanState = .scanning
                scheduleToastDismiss()
                return
            }
            cartItems[idx].qty = newQty
            ScanFeedback.success()
            cartToast = ToastMessage(
                text: "\(size.productName) · \(size.displayLabel) (\(newQty)×)",
                iconName: "checkmark.circle.fill",
                iconColor: OuraTheme.Colors.greenAccent
            )
        } else {
            var item = CartItem(size: size)
            if (size.sellingPrice ?? 0) <= 0, let override = priceOverride, override > 0 {
                item.unitPrice = override // prefill sementara dari label oura2, revalidasi menyusul
            }
            cartItems.append(item)
            ScanFeedback.success()
            cartToast = ToastMessage(
                text: "\(size.productName) · \(size.displayLabel) ditambahkan",
                iconName: "checkmark.circle.fill",
                iconColor: OuraTheme.Colors.greenAccent
            )
        }
        scanState = .scanning
        scheduleToastDismiss()
    }

    private func scheduleToastDismiss() {
        Task {
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            withAnimation { cartToast = nil }
        }
    }
}

// MARK: - QR Cart Checkout Sheet

private struct QRCartCheckoutSheet: View {
    @EnvironmentObject private var api: APIService
    @Environment(\.dismiss) private var dismiss

    @Binding var cartItems: [CartItem]
    let onSuccess: () -> Void

    @AppStorage("qr_lastPaymentMethod") private var lastMethodRaw: String = PaymentMethod.cash.rawValue
    @State private var selectedMethod: PaymentMethod = .cash
    @State private var customerName: String = ""
    @State private var isSaving = false
    @State private var isRefreshing = false // v3.68: revalidasi stok pra-checkout
    @State private var errorMsg: String?

    private var total: Double {
        cartItems.reduce(0) { $0 + $1.unitPrice * Double($1.qty) }
    }

    private var canCheckout: Bool {
        !cartItems.isEmpty && !isSaving && !isRefreshing && cartItems.allSatisfy { $0.unitPrice > 0 }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach($cartItems) { $item in
                        CartItemRowView(item: $item, onRemove: {
                            cartItems.removeAll { $0.id == $item.wrappedValue.id }
                        })
                    }
                    .onDelete { cartItems.remove(atOffsets: $0) }
                } header: {
                    OuraSectionHeader(title: "Produk (\(cartItems.reduce(0) { $0 + $1.qty }) item)")
                }
                .listSectionSeparator(.hidden)

                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Metode Bayar")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(OuraTheme.Colors.textSecondary)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(PaymentMethod.allCases, id: \.self) { method in
                                    let selected = selectedMethod == method
                                    Button {
                                        selectedMethod = method
                                        lastMethodRaw = method.rawValue
                                    } label: {
                                        Text(method.displayName)
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(selected ? .white : OuraTheme.Colors.textSecondary)
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 7)
                                            .background(selected ? OuraTheme.Colors.accent : OuraTheme.Colors.surfaceSheet)
                                            .clipShape(Capsule())
                                            .overlay(Capsule()
                                                .stroke(selected ? Color.clear : OuraTheme.Colors.border, lineWidth: 1))
                                    }
                                    .buttonStyle(.plain)
                                    .animation(.easeInOut(duration: 0.15), value: selectedMethod)
                                }
                            }
                            .padding(.horizontal, 1)
                        }
                    }
                    .listRowBackground(OuraTheme.Colors.surfaceCard)
                    .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))

                    TextField("Nama pembeli (opsional)", text: $customerName)
                        .font(.system(size: 14))
                        .foregroundStyle(OuraTheme.Colors.textPrimary)
                        .listRowBackground(OuraTheme.Colors.surfaceCard)
                        .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
                } header: {
                    OuraSectionHeader(title: "Pembayaran")
                }
                .listSectionSeparator(.hidden)

                Section {
                    HStack {
                        Text("Total")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(OuraTheme.Colors.textPrimary)
                        Spacer()
                        Text(total.rupiahFormatted)
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(OuraTheme.Colors.accent)
                    }
                    .listRowBackground(OuraTheme.Colors.surfaceCard)
                    .listRowInsets(EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16))
                }
                .listSectionSeparator(.hidden)

                if cartItems.contains(where: { $0.size.latestHppBreakdown == nil }) {
                    Section {
                        Label {
                            Text("Satu atau lebih produk belum punya riwayat batch produksi. Profit akan dihitung dari estimasi resep pola, bukan HPP aktual.")
                                .font(.system(size: 12))
                                .foregroundStyle(OuraTheme.Colors.textSecondary)
                        } icon: {
                            Image(systemName: "info.circle")
                                .foregroundStyle(OuraTheme.Colors.textTertiary)
                                .font(.system(size: 14))
                        }
                        .listRowBackground(OuraTheme.Colors.surfaceSheet)
                        .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
                    }
                }

                if let err = errorMsg {
                    Section {
                        Text(err)
                            .font(.system(size: 13))
                            .foregroundStyle(OuraTheme.Colors.dangerText)
                            .listRowBackground(OuraTheme.Colors.dangerBg)
                            .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(OuraTheme.Colors.background)
            .navigationTitle("Checkout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Kembali") { dismiss() }
                        .foregroundStyle(OuraTheme.Colors.accent)
                }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 0) {
                    Divider().overlay(OuraTheme.Colors.separator)
                    Button {
                        Task { await checkout() }
                    } label: {
                        Group {
                            if isSaving {
                                ProgressView().tint(.white)
                            } else if isRefreshing {
                                Text("Memverifikasi stok…")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(.white)
                            } else {
                                Text("Konfirmasi Pembayaran · \(total.rupiahFormatted)")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(.white)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .background(canCheckout
                            ? OuraTheme.Colors.accentGradient
                            : LinearGradient(colors: [OuraTheme.Colors.border],
                                             startPoint: .leading, endPoint: .trailing))
                        .clipShape(RoundedRectangle(cornerRadius: OuraTheme.Radius.large))
                    }
                    .buttonStyle(.plain)
                    .disabled(!canCheckout)
                    .padding(16)
                }
                .background(OuraTheme.Colors.background)
            }
        }
        .onAppear {
            selectedMethod = PaymentMethod(rawValue: lastMethodRaw) ?? .cash
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func checkout() async {
        isSaving = true
        errorMsg = nil
        defer { isSaving = false }

        // v3.68: revalidasi stok server best-effort sebelum POST (cache bisa basi).
        // Clamp qty yang melebihi stok server; minta konfirmasi ulang via tap kedua.
        isRefreshing = true
        let fresh = await QRProductCache.shared.revalidateSmart(
            ids: cartItems.map { $0.size.id }, api: api)
        isRefreshing = false
        if !fresh.isEmpty {
            var clamped: [String] = []
            var removed: [String] = []
            var priceNotes: [String] = []
            for idx in cartItems.indices {
                guard let d = fresh[cartItems[idx].size.id] else { continue }
                cartItems[idx].size = d
                if d.currentStockQty <= 0 {
                    removed.append(d.displayLabel)
                } else if cartItems[idx].qty > d.currentStockQty {
                    cartItems[idx].qty = d.currentStockQty
                    clamped.append("\(d.displayLabel) → \(d.currentStockQty) pcs")
                }
                // v3.68-fix: koreksi harga server hanya bila kasir belum edit
                // manual. Harga manual (priceEdited) tidak pernah disentuh dan
                // tidak memblokir checkout (keputusan eksplisit kasir).
                if !cartItems[idx].priceEdited,
                   let fp = d.sellingPrice, fp > 0,
                   cartItems[idx].unitPrice != fp {
                    let old = cartItems[idx].unitPrice
                    cartItems[idx].unitPrice = fp
                    priceNotes.append(old > 0
                        ? "\(d.displayLabel): \(old.rupiahFormatted) → \(fp.rupiahFormatted)"
                        : "\(d.displayLabel): harga \(fp.rupiahFormatted)")
                }
            }
            cartItems.removeAll { item in
                guard let d = fresh[item.size.id] else { return false }
                return d.currentStockQty <= 0
            }
            if !removed.isEmpty || !clamped.isEmpty || !priceNotes.isEmpty {
                var parts: [String] = []
                if !removed.isEmpty { parts.append("Stok habis, dihapus: \(removed.joined(separator: ", "))") }
                if !clamped.isEmpty { parts.append("Disesuaikan: \(clamped.joined(separator: ", "))") }
                if !priceNotes.isEmpty { parts.append("Harga diperbarui: \(priceNotes.joined(separator: "; "))") }
                errorMsg = parts.joined(separator: ". ") + ". Tekan Konfirmasi lagi untuk lanjut."
                if cartItems.isEmpty { return }
                return
            }
        }

        let reqItems = cartItems.map {
            CreateSalesOrderRequest.ItemInput(
                productSizeId: $0.size.id,
                qty: $0.qty,
                unitPrice: $0.unitPrice,
                discount: nil
            )
        }

        let req = CreateSalesOrderRequest(
            customerName: customerName.trimmingCharacters(in: .whitespaces).isEmpty ? nil : customerName,
            paymentMethod: selectedMethod.rawValue,
            marketplaceFeePct: selectedMethod == .marketplace ? 0.05 : nil,
            items: reqItems
        )

        do {
            let order = try await api.createSalesOrder(req)
            _ = try? await api.markSalesOrderPaid(id: order.id)
            await MainActor.run { QRProductCache.shared.invalidate() } // v3.68: stok berubah → cache basi
            cartItems.removeAll()
            dismiss()
            onSuccess()
        } catch let e as APIError {
            errorMsg = e.errorDescription
        } catch {
            errorMsg = error.localizedDescription
        }
    }
}

// MARK: - Cart Item Row

private struct CartItemRowView: View {
    @Binding var item: CartItem
    let onRemove: () -> Void

    @State private var priceDigits: String = ""
    @FocusState private var priceFocused: Bool

    private var displayPrice: String {
        guard !priceDigits.isEmpty, let num = Double(priceDigits) else { return "" }
        let fmt = NumberFormatter()
        fmt.numberStyle = .decimal
        fmt.groupingSeparator = "."
        fmt.maximumFractionDigits = 0
        return fmt.string(from: NSNumber(value: num)) ?? priceDigits
    }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.size.productName)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(OuraTheme.Colors.textPrimary)
                Text(item.size.displayLabel)
                    .font(.system(size: 12))
                    .foregroundStyle(OuraTheme.Colors.textSecondary)

                if item.unitPrice > 0 && !priceFocused {
                    Text(item.unitPrice.rupiahFormatted)
                        .font(.system(size: 12))
                        .foregroundStyle(OuraTheme.Colors.textTertiary)
                } else {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(.orange)
                        HStack(spacing: 3) {
                            Text("Rp")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(OuraTheme.Colors.textTertiary)
                            TextField("Isi harga...", text: Binding(
                                get: { displayPrice },
                                set: { newVal in
                                    let raw = newVal.filter { $0.isNumber }
                                    priceDigits = raw
                                    item.unitPrice = Double(raw) ?? 0
                                    item.priceEdited = true // v3.68-fix: edit manual menang atas server
                                }
                            ))
                            .focused($priceFocused)
                            .keyboardType(.numberPad)
                            .font(.system(size: 13))
                            .foregroundStyle(OuraTheme.Colors.textPrimary)
                            .frame(minWidth: 80)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.orange.opacity(0.08))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6)
                            .stroke(Color.orange.opacity(0.35), lineWidth: 1))
                    }
                }
            }

            Spacer()

            HStack(spacing: 4) {
                Button {
                    if item.qty > 1 {
                        item.qty -= 1
                    } else {
                        onRemove()
                    }
                } label: {
                    Image(systemName: item.qty > 1 ? "minus.circle" : "trash.circle")
                        .font(.system(size: 24))
                        .foregroundStyle(item.qty > 1
                            ? OuraTheme.Colors.accent
                            : OuraTheme.Colors.dangerText)
                }
                .buttonStyle(.plain)

                Text("\(item.qty)")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(OuraTheme.Colors.textPrimary)
                    .frame(minWidth: 30, alignment: .center)

                Button {
                    guard item.qty < item.size.currentStockQty else { return }
                    item.qty += 1
                } label: {
                    Image(systemName: "plus.circle")
                        .font(.system(size: 24))
                        .foregroundStyle(item.qty < item.size.currentStockQty
                            ? OuraTheme.Colors.accent
                            : OuraTheme.Colors.border)
                }
                .buttonStyle(.plain)
                .disabled(item.qty >= item.size.currentStockQty)
            }
        }
        .listRowBackground(OuraTheme.Colors.surfaceCard)
        .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
        .onAppear {
            if item.unitPrice > 0 { priceDigits = String(Int(item.unitPrice)) }
        }
    }
}

// MARK: - DataScanner wrapper
// Now lives in DataScannerRepresentable.swift (shared with StokOpnameScannerView)
