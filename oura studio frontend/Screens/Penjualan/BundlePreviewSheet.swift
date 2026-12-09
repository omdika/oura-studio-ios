import SwiftUI

/// Sheet preview anggota bundling sebelum ditambahkan ke keranjang penjualan.
struct BundlePreviewSheet: View {
    let bundleSize: ProductSizeDetail?
    let members: [ProductSizeDetail]
    let onConfirm: () -> Void
    let onCancel: () -> Void

    @Environment(\.dismiss) private var dismiss

    private var totalPaket: Int {
        guard !members.isEmpty else { return 0 }
        return members.reduce(Int.max) { current, m in
            min(current, m.currentStockQty)
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                if let bundle = bundleSize {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(bundle.productName)
                            .font(.title2.weight(.bold))
                        Text("Paket · \(bundle.displayLabel)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Text("Stok paket tersedia: \(totalPaket) paket")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.green)
                    }
                    .padding(.top)

                    Divider()

                    VStack(alignment: .leading, spacing: 12) {
                        Text("Isi paket yang akan dijual (1 paket):")
                            .font(.headline)

                        ForEach(members) { member in
                            HStack {
                                Text(member.displayLabel)
                                Spacer()
                                Text("× 1 pcs")
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                    .padding(.horizontal)

                    Spacer()

                    VStack(spacing: 12) {
                        Button("Tambah ke Keranjang") {
                            onConfirm()
                            dismiss()
                        }
                        .font(.headline)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(OuraTheme.Colors.accent)
                        .clipShape(RoundedRectangle(cornerRadius: OuraTheme.Radius.medium))

                        Button("Batal") {
                            onCancel()
                            dismiss()
                        }
                        .font(.headline)
                        .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal)
                    .padding(.bottom, 20)
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "square.fill.on.square.fill")
                            .font(.system(size: 50))
                            .foregroundStyle(.secondary)
                        Text("Bundling tidak ditemukan")
                            .font(.title2.weight(.bold))
                        Text("Tidak dapat memuat detail paket bundling.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, 40)
                }
            }
            .navigationTitle("Detail Paket")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Batal") {
                        onCancel()
                        dismiss()
                    }
                }
            }
        }
    }
}
