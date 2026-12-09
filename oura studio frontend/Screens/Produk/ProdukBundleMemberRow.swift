import SwiftUI

/// Baris satu anggota bundling di `TambahProdukBundlingSheet`.
/// Menampilkan nama produk + ukuran (varian), qty per paket yang diedit, dan tombol hapus.
struct ProdukBundleMemberRow: View {
    let productName: String
    @Binding var item: ProductBundleItem
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .font(.title3)

            VStack(alignment: .leading, spacing: 2) {
                Text(productName)
                    .font(.subheadline.weight(.semibold))
                Text(item.sizeLabel + (item.fabricVariantName.map { " · \($0)" } ?? ""))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 16)

            HStack(spacing: 6) {
                Text("qty/paket")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                NumericInputField(
                    value: Binding(
                        get: { Double(item.qtyPerPack) },
                        set: { item.qtyPerPack = Int($0 ?? 1) }
                    ),
                    placeholder: "1",
                    unit: "pcs"
                )
                .frame(width: 90)
            }

            Button(action: onDelete) {
                Image(systemName: "trash")
                    .foregroundStyle(.red)
                    .font(.title3)
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 12)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color(.secondarySystemBackground))
        )
    }
}
