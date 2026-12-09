import SwiftUI

struct TambahPenjualanSheet: View {
    @EnvironmentObject private var api: APIService
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @AppStorage("eventPriceAdjustmentActive") private var isEventActive: Bool = false
    @AppStorage("eventPriceAdjustmentScrunchie") private var eventAdjustmentScrunchie: Double = 0.0
    @AppStorage("eventPriceAdjustmentPouch") private var eventAdjustmentPouch: Double = 0.0
    @AppStorage("eventPriceAdjustmentAll") private var eventAdjustmentAll: Double = 0.0
    @AppStorage("isAutoPrintEnabled") private var isAutoPrintEnabled: Bool = false
    // v3.64: mode diskon global (default flat / tidak dikali qty)
    @AppStorage("discountMultiplyByQty") private var discountMultiplyByQty: Bool = false

    var onSave: (() -> Void)? = nil
    /// Jika true, sheet QR scanner langsung dibuka saat sheet muncul.
    /// Dipakai oleh tombol "Scan & Jual" di dashboard.
    var autoStartScan: Bool = false

    @State private var availableSizes: [ProductSizeDetail] = []
    @State private var customerName: String = ""
    @State private var selectedMethod: PaymentMethod = .cash
    @State private var marketplaceFeePct: Double? = nil
    @State private var items: [SaleItem] = []
    @State private var isOrderPaid: Bool = true
    @State private var showProductPicker = false
    @State private var isSaving = false
    @State private var errorMsg: String?
    @State private var stockAdjustTarget: SaleItem? = nil

    // MARK: - QR Scan additions
    @State private var showQRScanner = false
    @State private var scanToast: ToastMessage? = nil
    @State private var didAutoStartScan = false

    // v3.96: preview bundling
    @State private var bundlePreviewSize: ProductSizeDetail? = nil
    @State private var bundlePreviewMembers: [ProductSizeDetail] = []
    @State private var showBundlePreviewSheet = false

    private struct SaleItem: Identifiable {
        let id = UUID()
        var sizeId: UUID
        var productSku: String
        var displayName: String
        var maxQty: Int
        var qty: Double? = 1
        var unitPrice: Double? = nil
        var discount: Double? = nil
        // v3.68-fix: true bila kasir mengubah harga manual di field.
        // Harga manual TIDAK PERNAH ditimpa revalidasi server otomatis.
        var priceEdited: Bool = false
    }

    private var selectedSizeIds: Set<UUID> { Set(items.map { $0.sizeId }) }

    /// Resolve kategori produk untuk sizeId. Lookup O(1) dari kamus AppState.
    /// Kalau cache miss, kick off async fallback GET /products/{id} dan update kamus.
    /// Return nil kalau belum ada (akan pakai field "all" sebagai default).
    private func categoryForProductId(_ id: UUID) -> String? {
        if let cat = appState.productCategoryById[id] {
            return cat
        }
        // Cache miss → ambil dari server (background), update kamus untuk scan berikutnya
        Task { [weak appState] in
            do {
                let product = try await api.getProductById(id: id)
                await MainActor.run {
                    appState?.productCategoryById[id] = product.category
                }
            } catch {
                // Fallback gagal → tetap pakai "all"
            }
        }
        return nil
    }

    /// Hitung adjustment harga berdasarkan kategori + ukuran produk.
    /// - Pouch: nominal Pouch saja (tidak ada intercept per ukuran).
    /// - Scrunchie / All: intercept per ukuran (kalau ada) → turun ke nominal kategori.
    /// Return 0 jika toggle OFF.
    private func eventAdjustment(for productId: UUID, sizeLabel: String) -> Double {
        EventPriceAdjustmentHelper.adjustment(
            forCategory: categoryForProductId(productId),
            sizeLabel: sizeLabel,
            isActive: isEventActive,
            scrunchie: eventAdjustmentScrunchie,
            pouch: eventAdjustmentPouch,
            all: eventAdjustmentAll)
    }

    private var totalRevenue: Double {
        items.reduce(0.0) { sum, item in
            // v3.64: flat (default) = harga*qty - diskon; x qty = (harga-diskon)*qty
            let price = item.unitPrice ?? 0
            let disc = item.discount ?? 0
            let qty = item.qty ?? 1
            if discountMultiplyByQty {
                return sum + (price - disc) * qty
            } else {
                return sum + price * qty - disc
            }
        }
    }

    private func isDiscountValid(_ item: SaleItem) -> Bool {
        let disc = item.discount ?? 0
        guard disc >= 0 else { return false }
        guard disc > 0 else { return true }
        let price = item.unitPrice ?? 0
        let qty = item.qty ?? 1
        if discountMultiplyByQty {
            return disc <= price
        } else {
            return disc <= price * qty
        }
    }

    private var canSave: Bool {
        !items.isEmpty &&
        items.allSatisfy {
            let qty = Int($0.qty ?? 0)
            return qty > 0 && qty <= $0.maxQty && ($0.unitPrice ?? 0) > 0 && isDiscountValid($0)
        }
    }

    var body: some View {
        let content = Form {
            Section {
                TextField("Nama pelanggan (opsional)", text: $customerName)
                    .listRowBackground(OuraTheme.Colors.surfaceCard)

                Picker("Pembayaran", selection: $selectedMethod) {
                    ForEach(PaymentMethod.allCases, id: \.rawValue) {
                        Text($0.displayName).tag($0)
                    }
                }
                .tint(OuraTheme.Colors.accent)
                .listRowBackground(OuraTheme.Colors.surfaceCard)

                if selectedMethod == .marketplace {
                    NumericInputField(label: "Fee Marketplace (%)", value: $marketplaceFeePct, unit: "%")
                        .listRowBackground(OuraTheme.Colors.surfaceCard)
                        .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
                }

                Toggle(isOn: $isOrderPaid) {
                    HStack(spacing: 6) {
                        Image(systemName: isOrderPaid ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(isOrderPaid ? OuraTheme.Colors.greenAccent : OuraTheme.Colors.textTertiary)
                            .font(.system(size: 15))
                        Text("Sudah Lunas")
                            .font(.system(size: 15))
                            .foregroundStyle(OuraTheme.Colors.textPrimary)
                    }
                }
                .tint(OuraTheme.Colors.greenAccent)
                .listRowBackground(OuraTheme.Colors.surfaceCard)

                Toggle(isOn: $isAutoPrintEnabled) {
                    HStack(spacing: 6) {
                        Image(systemName: isAutoPrintEnabled ? "printer.fill" : "printer")
                            .foregroundStyle(isAutoPrintEnabled ? OuraTheme.Colors.accent : OuraTheme.Colors.textTertiary)
                            .font(.system(size: 15))
                        Text("Cetak Struk Otomatis")
                            .font(.system(size: 15))
                            .foregroundStyle(OuraTheme.Colors.textPrimary)
                    }
                }
                .tint(OuraTheme.Colors.accent)
                .listRowBackground(OuraTheme.Colors.surfaceCard)
            } header: { OuraSectionHeader(title: "Info Penjualan") }
            .listSectionSeparator(.hidden)

            Section {
                if items.isEmpty {
                    Text("Belum ada produk ditambahkan.")
                        .font(.system(size: 13))
                        .foregroundStyle(OuraTheme.Colors.textSecondary)
                        .listRowBackground(OuraTheme.Colors.background)
                        .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
                }

                ForEach($items) { $item in
                    itemCard(item: $item)
                }

                Button { showProductPicker = true } label: {
                    Label("Tambah Produk", systemImage: "plus.circle.fill")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(OuraTheme.Colors.accent)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .listRowBackground(OuraTheme.Colors.surfaceCard)
                .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
            } header: { OuraSectionHeader(title: "Produk Dijual") }
            .listSectionSeparator(.hidden)

            if totalRevenue > 0 {
                Section {
                    HStack {
                        Text("Total Pendapatan")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(OuraTheme.Colors.textPrimary)
                        Spacer()
                        Text(totalRevenue.rupiahFormatted)
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(OuraTheme.Colors.accent)
                    }
                    .listRowBackground(OuraTheme.Colors.surfaceCard)
                } header: { OuraSectionHeader(title: "Ringkasan") }
                .listSectionSeparator(.hidden)
            }

            if let err = errorMsg {
                Section {
                    Text(err)
                        .font(.system(size: 13))
                        .foregroundStyle(OuraTheme.Colors.dangerText)
                        .listRowBackground(OuraTheme.Colors.dangerBg)
                }
            }

            // Spacer kecil — safeAreaInset sudah menangani ruang floating button,
            // ini hanya memberi napas ekstra agar last item tidak mepet
            Section {
                Color.clear
                    .frame(height: 8)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            .listSectionSeparator(.hidden)
        }
        .scrollContentBackground(.hidden)
        .background(OuraTheme.Colors.background)
        .task { await loadSizes() }
        .sheet(isPresented: $showProductPicker) {
            ProductPickerSheet(
                sizes: availableSizes,
                alreadySelected: selectedSizeIds
            ) { size in
                // v3.96: jika yang dipilih adalah variasi paket bundling,
                // tampilkan preview ekspansi anggota sebelum masuk keranjang.
                if size.isBundle {
                    Task { await showBundlePreview(size: size) }
                } else {
                    addSizeToCart(size: size)
                }
            }
        }
        .sheet(isPresented: $showBundlePreviewSheet) {
            BundlePreviewSheet(
                bundleSize: bundlePreviewSize,
                members: bundlePreviewMembers,
                onConfirm: addBundleMembersToCart,
                onCancel: {
                    bundlePreviewSize = nil
                    bundlePreviewMembers = []
                    showBundlePreviewSheet = false
                }
            )
        }
        .sheet(item: $stockAdjustTarget) { target in
            QuickAdjustStokSheet(
                sizeId: target.sizeId,
                productSku: target.productSku,
                displayName: target.displayName,
                currentStock: target.maxQty
            ) { newQty in
                if let idx = items.firstIndex(where: { $0.id == target.id }) {
                    items[idx].maxQty = newQty
                }
                // v3.68-fix: stok diubah via quick-adjust → segarkan cache.
                Task { await QRProductCache.shared.refreshOne(id: target.sizeId, api: api) }
            }
            .environmentObject(api)
        }

        NavigationStack {
            ZStack {
                content
                    .navigationTitle("Catat Penjualan")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Batal") { dismiss() }.foregroundStyle(OuraTheme.Colors.accent)
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            if isSaving {
                                ProgressView().tint(OuraTheme.Colors.accent)
                            } else {
                                Button("Simpan") { Task { await save() } }
                                    .foregroundStyle(canSave ? OuraTheme.Colors.accent : OuraTheme.Colors.textDisabled)
                                    .disabled(!canSave)
                            }
                        }
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        // Floating Scan QR — center bottom, lebih besar, kontras, auto naik di atas keyboard
                        Button { showQRScanner = true } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "qrcode.viewfinder")
                                    .font(.system(size: 22, weight: .semibold))
                                Text("Scan QR")
                                    .font(.system(size: 16, weight: .bold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 28)
                            .padding(.vertical, 16)
                            .background(OuraTheme.Colors.accentGradient)
                            .clipShape(Capsule())
                            .shadow(color: .black.opacity(0.22), radius: 12, x: 0, y: 6)
                            .shadow(color: OuraTheme.Colors.accent.opacity(0.35), radius: 10, x: 0, y: 4)
                            .overlay(
                                Capsule()
                                    .stroke(Color.white.opacity(0.18), lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Scan QR produk")
                        .frame(maxWidth: .infinity)
                        .padding(.top, 12)
                        .padding(.bottom, 12)
                        .background(.ultraThinMaterial)
                    }

                // MARK: - Scan Toast Overlay (top)
                VStack {
                    if let toast = scanToast {
                        HStack(spacing: 8) {
                            Image(systemName: toast.iconName)
                                .font(.system(size: 14))
                                .foregroundStyle(toast.iconColor)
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
                .animation(.spring(response: 0.3, dampingFraction: 0.7), value: scanToast != nil)
                .zIndex(10)
            }
        }
        .onAppear {
            // Auto-buka kamera QR untuk flow "Scan & Jual" dari dashboard.
            // DispatchQueue + delay agar animasi sheet Catat Penjualan selesai dulu,
            // kalau pakai .task + sleep present nested sheet sering di-drop iOS.
            if autoStartScan && !didAutoStartScan {
                didAutoStartScan = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                    showQRScanner = true
                }
            }
        }
        // QR scanner ditempel di root agar present nested sheet stabil.
        .sheet(isPresented: $showQRScanner) {
            QRScannerSheet(mode: .addToExistingSale) { scannedSize in
                handleScannedProduct(scannedSize)
            }
            .environmentObject(api)
        }
    }

    @ViewBuilder
    private func itemCard(item: Binding<SaleItem>) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.wrappedValue.displayName)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(OuraTheme.Colors.textPrimary)
                    HStack(spacing: 4) {
                        Image(systemName: "cube.box")
                            .font(.system(size: 10))
                        Text("Tersedia: \(item.wrappedValue.maxQty) pcs")
                            .font(.system(size: 12))
                    }
                    .foregroundStyle(OuraTheme.Colors.textTertiary)
                }
                Spacer()
                Button {
                    // Tutup keyboard dulu agar TextField harga/diskon yang sedang
                    // difokus tidak crash saat item ini dihapus dari daftar.
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    items.removeAll { $0.id == item.wrappedValue.id }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(OuraTheme.Colors.textTertiary)
                }
                .buttonStyle(.borderless)
            }

            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Qty")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(OuraTheme.Colors.textSecondary)
                    HStack(spacing: 0) {
                        Button {
                            let cur = Int(item.wrappedValue.qty ?? 1)
                            if cur > 1 { item.wrappedValue.qty = Double(cur - 1) }
                        } label: {
                            Image(systemName: "chevron.down")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(OuraTheme.Colors.accent)
                                .frame(width: 26, height: 40)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)

                        TextField("", text: Binding(
                            get: { item.wrappedValue.qty.map { "\(Int($0))" } ?? "" },
                            set: { str in
                                if let v = Int(str), v > 0 {
                                    item.wrappedValue.qty = Double(v)
                                } else if str.isEmpty {
                                    item.wrappedValue.qty = nil
                                }
                            }
                        ))
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.center)
                        .font(.system(size: 15))
                        .foregroundStyle(OuraTheme.Colors.textPrimary)
                        .frame(width: 32)

                        Button {
                            let cur = Int(item.wrappedValue.qty ?? 0)
                            item.wrappedValue.qty = Double(cur + 1)
                        } label: {
                            Image(systemName: "chevron.up")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(OuraTheme.Colors.accent)
                                .frame(width: 26, height: 40)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                    }
                    .background(OuraTheme.Colors.surfaceSheet)
                    .clipShape(RoundedRectangle(cornerRadius: OuraTheme.Radius.medium))
                    .overlay(
                        RoundedRectangle(cornerRadius: OuraTheme.Radius.medium)
                            .stroke(OuraTheme.Colors.border, lineWidth: 1)
                    )
                }
                .frame(maxWidth: 90)

                // v3.68-fix: tandai edit manual agar revalidasi server tidak menimpa
                // harga yang kasir sengaja ubah (mis. diskon khusus).
                CurrencyInputField(label: "Harga Satuan", value: Binding(
                    get: { item.wrappedValue.unitPrice },
                    set: { item.wrappedValue.unitPrice = $0; item.wrappedValue.priceEdited = true }
                ))
                CurrencyInputField(label: "Diskon", caption: discountMultiplyByQty ? "× qty" : nil, value: item.discount)
                    .frame(maxWidth: 100)
            }

            // Over-stock warning
            if let qty = item.wrappedValue.qty, Int(qty) > item.wrappedValue.maxQty {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(OuraTheme.Colors.warningText)
                    Text("Stok tidak cukup (tersedia \(item.wrappedValue.maxQty) pcs)")
                        .font(.system(size: 12))
                        .foregroundStyle(OuraTheme.Colors.warningText)
                    Spacer()
                    Button("Tambah Stok") {
                        stockAdjustTarget = item.wrappedValue
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(OuraTheme.Colors.accent)
                    .buttonStyle(.borderless)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(OuraTheme.Colors.warningBg)
                .clipShape(RoundedRectangle(cornerRadius: OuraTheme.Radius.small))
            }
        }
        .listRowBackground(OuraTheme.Colors.surfaceCard)
        .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
    }

    private func loadSizes() async {
        let all = (try? await api.getAllProductSizes()) ?? []
        QRProductCache.shared.upsertMany(all) // v3.68-fix: pemanasan cache gratis
        availableSizes = all.filter { !$0.isArchived && $0.currentStockQty > 0 }
    }

    // v3.96: preview anggota bundling sebelum masuk keranjang.

    private func showBundlePreview(size: ProductSizeDetail) async {
        // Ambil detail bundling dari backend untuk daftar anggota.
        do {
            let bundle = try await api.getProductBundle(sku: size.productSku)
            let memberSizes = bundle?.items.compactMap { item in
                // Untuk mock, buat ProductSizeDetail sederhana dari bundle item
                ProductSizeDetail(
                    id: item.productSizeId,
                    productId: size.productId,
                    productSku: size.productSku,
                    productName: size.productName,
                    sizeLabel: item.sizeLabel,
                    fabricVariantName: item.fabricVariantName,
                    reorderMinQty: nil,
                    isArchived: false,
                    currentStockQty: item.currentStockQty,
                    productionStockQty: 0,
                    manualStockQty: 0,
                    latestHppBreakdown: nil,
                    sellingPrice: size.sellingPrice,
                    marginPct: size.marginPct,
                    manualHppFabric: nil,
                    manualHppPooled: nil,
                    manualHppHardware: nil,
                    manualHppLabor: nil,
                    manualHppOverhead: nil,
                    images: nil,
                    isBundle: size.isBundle,
                    packagingCost: size.packagingCost
                )
            } ?? []
            await MainActor.run {
                self.bundlePreviewSize = size
                self.bundlePreviewMembers = memberSizes
                self.showBundlePreviewSheet = true
            }
        } catch {
            await MainActor.run {
                self.errorMsg = "Gagal memuat detail bundling: \(error.localizedDescription)"
            }
        }
    }

    private func addSizeToCart(size: ProductSizeDetail) {
        let basePrice = size.sellingPrice ?? 0.0
        let finalPrice = basePrice + eventAdjustment(for: size.productId, sizeLabel: size.sizeLabel)
        items.append(SaleItem(
            sizeId: size.id,
            productSku: size.productSku,
            displayName: "\(size.productName) · \(size.displayLabel)",
            maxQty: size.currentStockQty,
            qty: 1,
            unitPrice: size.sellingPrice != nil ? finalPrice : nil,
            discount: nil
        ))
    }

    private func addBundleMembersToCart() {
        guard let bundleSize = bundlePreviewSize else { return }
        let basePrice = bundleSize.sellingPrice ?? 0.0
        let finalPrice = basePrice + eventAdjustment(for: bundleSize.productId, sizeLabel: bundleSize.sizeLabel)

        for member in bundlePreviewMembers {
            items.append(SaleItem(
                sizeId: member.id,
                productSku: member.productSku,
                displayName: "\(member.productName) · \(member.displayLabel) (dari paket)",
                maxQty: member.currentStockQty,
                qty: 1,
                unitPrice: member.sellingPrice != nil ? member.sellingPrice! + eventAdjustment(for: member.productId, sizeLabel: member.sizeLabel) : nil,
                discount: nil
            ))
        }
        bundlePreviewSize = nil
        bundlePreviewMembers = []
        showBundlePreviewSheet = false
    }

    // MARK: - Handle Scanned Product
    private func handleScannedProduct(_ size: ProductSizeDetail) {
        // v3.96: jika yang di-scan adalah variasi paket bundling,
        // tampilkan preview anggota sebelum masuk keranjang.
        if size.isBundle {
            Task { await showBundlePreview(size: size) }
            return
        }

        // Check stock availability — beep error jika stok kosong
        guard size.currentStockQty > 0 else {
            ScanFeedback.error()
            scanToast = ToastMessage(
                text: "Stok habis untuk \(size.displayLabel)",
                iconName: "xmark.circle.fill",
                iconColor: OuraTheme.Colors.dangerText
            )
            scheduleToastDismiss()
            return
        }

        if let index = items.firstIndex(where: { $0.sizeId == size.id }) {
            // Product already in list, increment quantity
            let currentQty = Int(items[index].qty ?? 0)
            if currentQty < size.currentStockQty {
                items[index].qty = Double(currentQty + 1)
                ScanFeedback.success()
                scanToast = ToastMessage(
                    text: "Kuantitas \(size.displayLabel) bertambah (\(currentQty + 1)×)",
                    iconName: "checkmark.circle.fill",
                    iconColor: OuraTheme.Colors.greenAccent
                )
            } else {
                ScanFeedback.error()
                scanToast = ToastMessage(
                    text: "Stok penuh untuk \(size.displayLabel) (\(size.currentStockQty) pcs)",
                    iconName: "xmark.circle.fill",
                    iconColor: OuraTheme.Colors.dangerText
                )
            }
        } else {
            // New product, add to list
            let basePrice = size.sellingPrice ?? 0.0
            let finalPrice = basePrice + eventAdjustment(for: size.productId, sizeLabel: size.sizeLabel)
            items.append(SaleItem(
                sizeId: size.id,
                productSku: size.productSku,
                displayName: "\(size.productName) · \(size.displayLabel)",
                maxQty: size.currentStockQty,
                qty: 1,
                unitPrice: size.sellingPrice != nil ? finalPrice : nil,
                discount: nil
            ))
            ScanFeedback.success()
            scanToast = ToastMessage(
                text: "\(size.productName) · \(size.displayLabel) ditambahkan",
                iconName: "checkmark.circle.fill",
                iconColor: OuraTheme.Colors.greenAccent
            )
        }
        scheduleToastDismiss()
        // v3.68-fix: harga/stok dari cache bisa basi (TTL 5 mnt). Refresh 1× ke
        // server; koreksi otomatis hanya bila kasir belum edit manual.
        refreshScannedPrice(sizeId: size.id)
    }

    /// Refresh pasca-scan: update maxQty + harga (bila belum diedit manual).
    /// Best-effort, tidak blokir UI.
    private func refreshScannedPrice(sizeId: UUID) {
        Task {
            guard let fresh = await QRProductCache.shared.refreshOne(id: sizeId, api: api) else { return }
            guard let idx = items.firstIndex(where: { $0.sizeId == sizeId }) else { return }
            items[idx].maxQty = fresh.currentStockQty
            if !items[idx].priceEdited,
               let fp = fresh.sellingPrice, fp > 0 {
                let finalPrice = fp + eventAdjustment(for: fresh.productId, sizeLabel: fresh.sizeLabel)
                if items[idx].unitPrice != finalPrice {
                    let old = items[idx].unitPrice ?? 0
                    items[idx].unitPrice = finalPrice
                    scanToast = ToastMessage(
                        text: old > 0
                            ? "Harga \(fresh.displayLabel) diperbarui \(old.rupiahFormatted) → \(finalPrice.rupiahFormatted)"
                            : "Harga \(fresh.displayLabel): \(finalPrice.rupiahFormatted)",
                        iconName: "arrow.triangle.2.circlepath",
                        iconColor: OuraTheme.Colors.warningText
                    )
                    scheduleToastDismiss()
                }
            }
        }
    }

    private func scheduleToastDismiss() {
        Task {
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            withAnimation { scanToast = nil }
        }
    }

    private func save() async {
        isSaving = true; errorMsg = nil; defer { isSaving = false }

        // v3.68-fix: revalidasi stok + harga server sebelum POST (cache bisa basi).
        // Koreksi otomatis hanya untuk item yang TIDAK diedit manual; harga manual
        // kasir tidak pernah disentuh. Bila ada koreksi → minta tap Simpan ke-2.
        let fresh = await QRProductCache.shared.revalidateSmart(
            ids: items.map { $0.sizeId }, api: api)
        if !fresh.isEmpty {
            var notes: [String] = []
            for idx in items.indices {
                guard let d = fresh[items[idx].sizeId] else { continue }
                if items[idx].maxQty != d.currentStockQty {
                    items[idx].maxQty = d.currentStockQty
                    if let q = items[idx].qty, Int(q) > d.currentStockQty {
                        items[idx].qty = Double(d.currentStockQty)
                        notes.append("\(items[idx].displayName): qty → \(d.currentStockQty) pcs (stok server)")
                    }
                }
                if !items[idx].priceEdited,
                   let fp = d.sellingPrice, fp > 0 {
                    let finalPrice = fp + eventAdjustment(for: d.productId, sizeLabel: d.sizeLabel)
                    if items[idx].unitPrice != finalPrice {
                        let old = items[idx].unitPrice ?? 0
                        items[idx].unitPrice = finalPrice
                        notes.append(old > 0
                            ? "\(items[idx].displayName): \(old.rupiahFormatted) → \(finalPrice.rupiahFormatted)"
                            : "\(items[idx].displayName): harga \(finalPrice.rupiahFormatted)")
                    }
                }
            }
            if !notes.isEmpty {
                errorMsg = "Diperbarui dari server — " + notes.joined(separator: "; ")
                    + ". Periksa lagi lalu tekan Simpan."
                return
            }
        }

        let reqItems = items.compactMap { item -> CreateSalesOrderRequest.ItemInput? in
            guard let qty = item.qty, qty > 0, Int(qty) <= item.maxQty,
                  let price = item.unitPrice, price > 0
            else { return nil }
            // v3.64: backend mengartikan discount = per-pcs.
            // Mode flat: konversi ke per-pcs agar total backend tetap benar.
            let disc = item.discount ?? 0
            let discountToSend: Double? = disc > 0
                ? (discountMultiplyByQty ? disc : disc / max(1, qty))
                : nil
            return CreateSalesOrderRequest.ItemInput(
                productSizeId: item.sizeId,
                qty: Int(qty),
                unitPrice: price,
                discount: discountToSend
            )
        }
        let req = CreateSalesOrderRequest(
            customerName: customerName.isEmpty ? nil : customerName,
            paymentMethod: selectedMethod.rawValue,
            marketplaceFeePct: selectedMethod == .marketplace ? marketplaceFeePct.map { $0 / 100 } : nil,
            items: reqItems
        )
        do {
            let order = try await api.createSalesOrder(req)
            var finalOrder = order
            if isOrderPaid {
                if let paidOrder = try? await api.markSalesOrderPaid(id: order.id) {
                    finalOrder = paidOrder
                }
            }
            if isAutoPrintEnabled {
                appState.tsplPrinterService.printReceipt(order: finalOrder)
            }
            QRProductCache.shared.invalidate() // v3.68-fix: stok berubah → cache basi
            onSave?()
            appState.dashboardNeedsRefresh = true
            dismiss()
        } catch let e as APIError { errorMsg = e.errorDescription }
        catch { errorMsg = error.localizedDescription }
    }
}

// MARK: - Quick stock adjustment sheet

private struct QuickAdjustStokSheet: View {
    @EnvironmentObject private var api: APIService
    @Environment(\.dismiss) private var dismiss

    let sizeId: UUID
    let productSku: String
    let displayName: String
    let currentStock: Int
    let onSuccess: (Int) -> Void

    @State private var addQty: Double? = nil
    @State private var isSaving = false
    @State private var errorMsg: String? = nil

    private var addQtyInt: Int { Int(addQty ?? 0) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Produk", value: displayName)
                        .listRowBackground(OuraTheme.Colors.surfaceCard)
                    LabeledContent("Stok saat ini") {
                        Text("\(currentStock) pcs")
                            .foregroundStyle(OuraTheme.Colors.textPrimary)
                    }
                    .listRowBackground(OuraTheme.Colors.surfaceCard)
                } header: { OuraSectionHeader(title: "Info Stok") }

                Section {
                    NumericInputField(label: "Jumlah yang ditambah (pcs)", value: $addQty)
                        .listRowBackground(OuraTheme.Colors.surfaceCard)
                        .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
                } header: { OuraSectionHeader(title: "Tambah Stok") }
                  footer: {
                      if addQtyInt > 0 {
                          Text("Stok baru: \(currentStock + addQtyInt) pcs")
                              .font(.system(size: 12))
                              .foregroundStyle(OuraTheme.Colors.textSecondary)
                      }
                  }

                if let err = errorMsg {
                    Section {
                        Text(err)
                            .font(.system(size: 13))
                            .foregroundStyle(OuraTheme.Colors.dangerText)
                            .listRowBackground(OuraTheme.Colors.dangerBg)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(OuraTheme.Colors.background)
            .navigationTitle("Tambah Stok")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Batal") { dismiss() }.foregroundStyle(OuraTheme.Colors.accent)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Simpan") { Task { await save() } }
                        .foregroundStyle(addQtyInt > 0 && !isSaving ? OuraTheme.Colors.accent : OuraTheme.Colors.textDisabled)
                        .disabled(addQtyInt <= 0 || isSaving)
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func save() async {
        guard addQtyInt > 0 else { return }
        isSaving = true; errorMsg = nil; defer { isSaving = false }
        do {
            let updated = try await api.adjustStock(
                sku: productSku,
                sizeId: sizeId,
                qty: addQtyInt,
                reason: "sales_adjustment"
            )
            onSuccess(updated.currentStockQty)
            dismiss()
        } catch let e as APIError { errorMsg = e.errorDescription }
        catch { errorMsg = error.localizedDescription }
    }
}

// MARK: - Product picker bottom sheet

private struct ProductPickerSheet: View {
    let sizes: [ProductSizeDetail]
    let alreadySelected: Set<UUID>
    let onSelect: (ProductSizeDetail) -> Void

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var api: APIService
    @EnvironmentObject private var appState: AppState
    @State private var searchText = ""
    @State private var productsFromSearch: [ProductSizeDetail] = []
    @State private var isLoading = false
    @State private var searchTask: Task<Void, Never>? = nil
    @AppStorage("eventPriceAdjustmentActive") private var isEventActive: Bool = false
    @AppStorage("eventPriceAdjustmentScrunchie") private var eventAdjustmentScrunchie: Double = 0.0
    @AppStorage("eventPriceAdjustmentPouch") private var eventAdjustmentPouch: Double = 0.0
    @AppStorage("eventPriceAdjustmentAll") private var eventAdjustmentAll: Double = 0.0

    private var pickable: [ProductSizeDetail] {
        sizes.filter { !alreadySelected.contains($0.id) }
    }

    private var filtered: [ProductSizeDetail] {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return pickable }
        return productsFromSearch.filter { !alreadySelected.contains($0.id) }
    }

    private var groups: [(sku: String, productName: String, sizes: [ProductSizeDetail])] {
        var dict: [String: [ProductSizeDetail]] = [:]
        for s in filtered { dict[s.productSku, default: []].append(s) }
        return dict.map { (sku: $0.key, productName: $0.value.first?.productName ?? $0.key, sizes: $0.value) }
            .sorted { $0.productName < $1.productName }
    }

    /// Penyesuaian harga berdasarkan kategori + ukuran produk dari kamus AppState.
    /// Pouch: nominal Pouch saja (tidak ada intercept per ukuran).
    private func eventAdjustment(for productId: UUID, sizeLabel: String) -> Double {
        EventPriceAdjustmentHelper.adjustment(
            forCategory: appState.productCategoryById[productId] ?? nil,
            sizeLabel: sizeLabel,
            isActive: isEventActive,
            scrunchie: eventAdjustmentScrunchie,
            pouch: eventAdjustmentPouch,
            all: eventAdjustmentAll)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 14))
                        .foregroundStyle(OuraTheme.Colors.textTertiary)
                    TextField("Cari produk / SKU...", text: $searchText)
                        .font(.system(size: 15))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(OuraTheme.Colors.surfaceSheet)
                .clipShape(RoundedRectangle(cornerRadius: OuraTheme.Radius.medium))
                .overlay(RoundedRectangle(cornerRadius: OuraTheme.Radius.medium).stroke(OuraTheme.Colors.border, lineWidth: 1))
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                if isLoading {
                    HStack {
                        ProgressView()
                            .scaleEffect(0.8)
                        Text("Mencari…")
                            .font(.system(size: 13))
                            .foregroundStyle(OuraTheme.Colors.textSecondary)
                    }
                    .padding(.vertical, 8)
                }

                Divider().overlay(OuraTheme.Colors.separator)

                if groups.isEmpty {
                    Spacer()
                    VStack(spacing: 10) {
                        Image(systemName: "cube.box")
                            .font(.system(size: 36))
                            .foregroundStyle(OuraTheme.Colors.textTertiary)
                        Text(searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? (sizes.isEmpty ? "Belum ada stok produk." : "Tidak ada hasil pencarian.")
                            : "Tidak ada hasil pencarian.")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(OuraTheme.Colors.textSecondary)
                        if sizes.isEmpty {
                            Text("Konfirmasi batch produksi terlebih dahulu\ndi Tab Produksi → Produksi.")
                                .font(.system(size: 12))
                                .foregroundStyle(OuraTheme.Colors.textTertiary)
                                .multilineTextAlignment(.center)
                        }
                    }
                    Spacer()
                } else {
                    List {
                        ForEach(groups, id: \.sku) { group in
                            Section {
                                ForEach(group.sizes, id: \.id) { size in
                                    Button {
                                        onSelect(size)
                                        dismiss()
                                    } label: {
                                        HStack(spacing: 12) {
                                            VStack(alignment: .leading, spacing: 3) {
                                                Text(size.displayLabel)
                                                    .font(.system(size: 15))
                                                    .foregroundStyle(OuraTheme.Colors.textPrimary)
                                                if let price = size.sellingPrice {
                                                    let displayedPrice = price + eventAdjustment(for: size.productId, sizeLabel: size.sizeLabel)
                                                    Text(displayedPrice.rupiahFormatted)
                                                        .font(.system(size: 12))
                                                        .foregroundStyle(OuraTheme.Colors.textSecondary)
                                                }
                                            }
                                            Spacer()
                                            Text("\(size.currentStockQty) pcs")
                                                .font(.system(size: 12, weight: .semibold))
                                                .foregroundStyle(size.isLowStock ? OuraTheme.Colors.warningText : OuraTheme.Colors.greenAccent)
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 4)
                                                .background(size.isLowStock ? OuraTheme.Colors.warningBg : OuraTheme.Colors.greenBg)
                                                .clipShape(Capsule())
                                        }
                                    }
                                    .buttonStyle(.plain)
                                    .listRowBackground(OuraTheme.Colors.surfaceCard)
                                }
                            } header: {
                                Text("\(group.productName) • \(group.sku)".uppercased())
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(OuraTheme.Colors.textTertiary)
                                    .kerning(0.8)
                            }
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .background(OuraTheme.Colors.background)
                }
            }
            .background(OuraTheme.Colors.background)
            .navigationTitle("Pilih Produk")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Batal") { dismiss() }.foregroundStyle(OuraTheme.Colors.accent)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onChange(of: searchText) { newValue in
            searchTask?.cancel()
            searchTask = Task {
                try? await Task.sleep(nanoseconds: 400_000_000) // debounce 400ms
                guard !Task.isCancelled else { return }
                let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty {
                    await MainActor.run {
                        productsFromSearch = []
                        isLoading = false
                    }
                    return
                }
                await MainActor.run { isLoading = true }
                do {
                    let res = try await api.getAllProductSizes(page: 1, limit: 50, search: trimmed, all: false)
                    await MainActor.run {
                        productsFromSearch = res.data
                        isLoading = false
                    }
                } catch {
                    await MainActor.run { isLoading = false }
                }
            }
        }
    }
}

// MARK: - Toast Message Struct
private struct ToastMessage: Identifiable {
    let id = UUID()
    let text: String
    let iconName: String
    let iconColor: Color
}

// MARK: - View Extension for Keyboard Dismissal
extension View {
    func hideKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}
