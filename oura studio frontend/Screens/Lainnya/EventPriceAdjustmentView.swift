import SwiftUI

struct EventPriceAdjustmentView: View {
    @Environment(\.dismiss) private var dismiss

    @AppStorage("eventPriceAdjustmentActive") private var isEventActive: Bool = false
    @AppStorage("eventPriceAdjustmentScrunchie") private var eventAdjustmentScrunchie: Double = 0.0
    @AppStorage("eventPriceAdjustmentPouch") private var eventAdjustmentPouch: Double = 0.0
    @AppStorage("eventPriceAdjustmentAll") private var eventAdjustmentAll: Double = 0.0

    /// Ukuran yang bisa diatur intercept-nya (hanya berlaku kategori Scrunchie & All).
    private let sizeLabels = ["XS", "S", "M", "L", "XL", "XXL"]

    private func sizeBinding(for label: String) -> Binding<Double?> {
        Binding<Double?>(
            get: { EventPriceAdjustmentHelper.sizeIntercept(forSizeLabel: label) },
            set: { EventPriceAdjustmentHelper.setSizeIntercept($0, forSizeLabel: label) }
        )
    }

    private var scrunchieBinding: Binding<Double?> {
        Binding(
            get: { eventAdjustmentScrunchie == 0 ? nil : eventAdjustmentScrunchie },
            set: { eventAdjustmentScrunchie = $0 ?? 0.0 }
        )
    }

    private var pouchBinding: Binding<Double?> {
        Binding(
            get: { eventAdjustmentPouch == 0 ? nil : eventAdjustmentPouch },
            set: { eventAdjustmentPouch = $0 ?? 0.0 }
        )
    }

    private var allBinding: Binding<Double?> {
        Binding(
            get: { eventAdjustmentAll == 0 ? nil : eventAdjustmentAll },
            set: { eventAdjustmentAll = $0 ?? 0.0 }
        )
    }

    var body: some View {
        Form {
            Section(header: Text("Pengaturan Harga Event")) {
                Toggle(isOn: $isEventActive) {
                    Text("Aktifkan Penyesuaian Harga Event")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(OuraTheme.Colors.textPrimary)
                }
                .tint(OuraTheme.Colors.accent)

                CurrencyInputField(label: "Jumlah Penyesuaian Harga - Scrunchie (Rp)", value: scrunchieBinding)
                    .disabled(!isEventActive)
                    .opacity(isEventActive ? 1.0 : 0.6)

                CurrencyInputField(label: "Jumlah Penyesuaian Harga - Pouch (Rp)", value: pouchBinding)
                    .disabled(!isEventActive)
                    .opacity(isEventActive ? 1.0 : 0.6)

                CurrencyInputField(label: "Jumlah Penyesuaian Harga - All / Lainnya (Rp)", value: allBinding)
                    .disabled(!isEventActive)
                    .opacity(isEventActive ? 1.0 : 0.6)

                Section(header: Text("Penyesuaian per Ukuran (Scrunchie & All)")) {
                    Text("Opsional. Kosongkan = pakai nominal kategori di atas. Tidak berlaku untuk Pouch.")
                        .font(.system(size: 12))
                        .foregroundStyle(OuraTheme.Colors.textSecondary)

                    ForEach(sizeLabels, id: \.self) { label in
                        CurrencyInputField(
                            label: "Harga Event - \(label) (Rp)",
                            value: sizeBinding(for: label)
                        )
                        .disabled(!isEventActive)
                        .opacity(isEventActive ? 1.0 : 0.6)
                    }
                }
            }

            Section {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "info.circle.fill")
                            .foregroundStyle(OuraTheme.Colors.accent)
                        Text("Informasi")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(OuraTheme.Colors.textPrimary)
                    }
                    Text("Penyesuaian harga ini bersifat sementara dan dipisah per kategori produk. Produk kategori Scrunchie menggunakan nominal Scrunchie, produk kategori Pouch menggunakan nominal Pouch, dan produk tanpa kategori (atau kategori lain) menggunakan nominal All. Untuk kategori Scrunchie dan All, boleh diatur penyesuaian per ukuran (XS…XXL); bila ukuran tersebut belum diisi, harga akan mengikuti nominal kategori Scrunchie atau All. Produk kategori Pouch TIDAK menggunakan penyesuaian per ukuran. Harga di daftar produk, detail produk, scan QR, dan pencatatan penjualan akan ditambahkan dengan nominal yang sesuai selama toggle aktif.")
                        .font(.system(size: 12))
                        .foregroundStyle(OuraTheme.Colors.textSecondary)
                        .lineSpacing(4)
                }
                .padding(.vertical, 4)
            }
        }
        .scrollContentBackground(.hidden)
        .background(OuraTheme.Colors.background)
        .navigationTitle("Ubah Harga Event")
        .navigationBarTitleDisplayMode(.inline)
    }
}
