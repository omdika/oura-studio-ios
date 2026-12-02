import Foundation

/// Titik tunggal logika penyesuaian harga event (event price adjustment).
///
/// Semua nilai dibaca/ditulis ke UserDefaults dengan kunci yang sama seperti
/// @AppStorage yang sudah dipakai tiap layar, sehingga satu sumber kebenaran.
///
/// Logika resolusi harga per ukuran:
///   1. Toggle OFF → 0 (tanpa penyesuaian).
///   2. Kategori Pouch → nominal Pouch saja (TIDAK pernah pakai intercept per ukuran).
///   3. Kategori Scrunchie / All (termasuk produk yang belum dikategorikan):
///      - Jika ada intercept per ukuran (size label, mis. XS…XXL) yang != 0 → pakai itu.
///      - Lainnya → turun ke nominal kategori (Scrunchie atau All).
struct EventPriceAdjustmentHelper {

    // MARK: - UserDefaults keys (sama dengan @AppStorage di layar)
    private static let activeKey   = "eventPriceAdjustmentActive"
    private static let scrunchieKey = "eventPriceAdjustmentScrunchie"
    private static let pouchKey    = "eventPriceAdjustmentPouch"
    private static let allKey      = "eventPriceAdjustmentAll"
    // Intercept opsional per ukuran, berlaku untuk kategori Scrunchie dan All.
    // Key = label ukuran (uppercase, trim), mis. "XS", "S", "M", "L", "XL", "XXL".
    private static let sizeBySizeKey = "eventPriceAdjustmentSizeBySize"

    private static let defaults = UserDefaults.standard

    // MARK: - Nilai kategori (baca langsung UserDefaults = sama store dengan @AppStorage)
    static var isActive: Bool   { defaults.bool(forKey: activeKey) }
    static var scrunchie: Double { defaults.double(forKey: scrunchieKey) }
    static var pouch: Double    { defaults.double(forKey: pouchKey) }
    static var all: Double      { defaults.double(forKey: allKey) }

    // MARK: - Intercept per ukuran (opsional)
    static var sizeBySize: [String: Double] {
        get {
            guard let data = defaults.data(forKey: sizeBySizeKey),
                  let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Double]
            else { return [:] }
            return dict
        }
        set {
            if let data = try? JSONSerialization.data(withJSONObject: newValue) {
                defaults.set(data, forKey: sizeBySizeKey)
            }
        }
    }

    /// Ambil intercept untuk suatu ukuran. Mengembalikan nil kalau belum diisi / 0
    /// (berarti "pakai nominal kategori", bukan pakai 0 paksa).
    static func sizeIntercept(forSizeLabel label: String) -> Double? {
        let key = normalizeSizeLabel(label)
        let amt = sizeBySize[key]
        return (amt ?? 0) == 0 ? nil : amt
    }

    static func setSizeIntercept(_ amount: Double?, forSizeLabel label: String) {
        var dict = sizeBySize
        let key = normalizeSizeLabel(label)
        if let amount = amount, amount != 0 {
            dict[key] = amount
        } else {
            dict.removeValue(forKey: key)
        }
        sizeBySize = dict
    }

    private static func normalizeSizeLabel(_ label: String) -> String {
        label.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    // MARK: - Resolusi penyesuaian harga
    /// Hitung penyesuaian harga untuk satu ukuran produk.
    /// Parameter nilai kategori dilewatkan dari layar (agar @AppStorage tetap
    /// memicu re-render UI saat toggle/nominal diubah).
    static func adjustment(
        forCategory category: String?,
        sizeLabel: String?,
        isActive: Bool,
        scrunchie: Double,
        pouch: Double,
        all: Double
    ) -> Double {
        guard isActive else { return 0.0 }

        let cat = (category ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        switch cat {
        case "pouch":
            // Pouch tidak pernah menggunakan intercept per ukuran.
            return pouch

        case "scrunchie":
            if let amt = sizeIntercept(forSizeLabel: sizeLabel ?? "") {
                return amt
            }
            return scrunchie

        default: // "all" / belum dikategorikan / kategori lain
            if let amt = sizeIntercept(forSizeLabel: sizeLabel ?? "") {
                return amt
            }
            return all
        }
    }
}
