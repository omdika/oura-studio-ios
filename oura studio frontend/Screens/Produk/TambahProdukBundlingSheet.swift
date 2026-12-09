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

    // MARK: Section 2 — Pilih Anggota Produk
    @State private var allSizes: [ProductSizeDetail] = []
    @State private var selectedMembers: [UUID: ProductBundleItem] = [:] // productSizeId -> item
    @State private var isLoadingSizes = false
    @State private var errorMsg: String?

    // MARK: Section 3 — Save state
    @State private var isSaving = false
    @State private var saveError: String?

    private var canSave: Bool {
        !paketName.trimmingCharacters(in: .whitespaces).isEmpty
        && !paketSKU.trimmingCharacters(in: .whitespaces).isEmpty
        && (biayaPengemasan ?? 0) >= 0
        && !selectedMembers.isEmpty
        && selectedMembers.values.allSatisfy { ($0.qtyPerPack ?? 1) >= 1 }
    }

    private var stokPaketTersedia: Int {
        guard !selectedMembers.isEmpty else { return 0 }
        return selectedMembers.values.reduce(Int.max) { current, item in
            let availablePerPack = item.currentStockQty / max(item.qtyPerPack, 1)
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
                Section("Pilih Anggota Produk") {
                    if isLoadingSizes {
                        HStack {
                            ProgressView()
                            Spacer()
                        }
                    } else if let errorMsg {
                        Text(errorMsg)
                            .foregroundStyle(.red)
                    } else if allSizes.isEmpty {
                        Text("Tidak ada produk/varian yang tersedia.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(allSizes.enumerated()), id: \.offset) { idx, size in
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
                                                sizeLabel: size.sizeLabel,
                                                fabricVariantName: size.fabricVariantName,
                                                qtyPerPack: qty,
                                                currentStockQty: size.currentStockQty
                                            )
                                        }
                                    }
                                ),
                                onToggle: {
                                    if selectedMembers[size.id] != nil {
                                        selectedMembers.removeValue(forKey: size.id)
                                    } else {
                                        selectedMembers[size.id] = ProductBundleItem(
                                            bundleItemId: UUID(),
                                            productSizeId: size.id,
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
                }

                // MARK: Section 3
                Section("Ringkasan Paket") {
                    HStack {
                        Text("Stok paket tersedia (perkiraan)")
                        Spacer()
                        Text("\(stokPaketTersedia) paket")
                            .font(.subheadline.weight(.semibold))
                    }
                    ForEach(Array(selectedMembers.values.sorted { $0.sizeLabel < $1.sizeLabel }), id: \.productSizeId) { item in
                        HStack {
                            Text(item.sizeLabel + (item.fabricVariantName.map { " · \($0)" } ?? ""))
                            Spacer()
                            Text("× \(item.qtyPerPack)")
                                .foregroundStyle(.secondary)
                        }
                        .font(.caption)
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
        }
        .alert("Error", isPresented: .constant(saveError != nil)) {
            Button("OK") { saveError = nil }
        } message: {
            Text(saveError ?? "")
        }
    }

    // MARK: - Actions

    private func loadSizes() {
        isLoadingSizes = true
        Task {
            do {
                // Ambil semua ukuran produk non-archived sebagai kandidat anggota bundling.
                let sizes = try await api.getProductSizes(sku: product.sku)
                // Filter hanya yang bisa jadi anggota (non-archived, punya harga jual)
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

            await MainActor.run {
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
private struct BundleMemberSelectRow: View {
    let size: ProductSizeDetail
    let isSelected: Bool
    @Binding var qtyPerPack: Double
    let onToggle: () -> Void

    var body: some View {
        Button(action: onToggle) {
            HStack(spacing: 12) {
                Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                    .foregroundStyle(isSelected ? .green : .secondary)
                    .font(.title3)

                VStack(alignment: .leading, spacing: 2) {
                    Text(size.displayLabel)
                        .font(.subheadline.weight(.semibold))
                    Text("Stok: \(size.currentStockQty) pcs")
                        .font(.caption)
                        .foregroundStyle(.secondary)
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
