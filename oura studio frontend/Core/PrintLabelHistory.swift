import SwiftUI
import Combine

/// Riwayat satu kali cetak label harga (disimpan lokal di device agar bisa digunakan kembali).
struct PrintLabelHistoryItem: Codable, Identifiable, Equatable {
    let id: UUID
    let nama: String
    let harga: Double      // rupiah, tanpa desimal
    let qty: Int           // jumlah pcs yang dicetak
    let tanggal: Date      // waktu cetak
}

/// Penyimpan riwayat cetak label harga di local device (UserDefaults sebagai JSON).
@MainActor
final class PrintLabelHistoryStore: ObservableObject {
    static let shared = PrintLabelHistoryStore()

    private let userDefaults = UserDefaults.standard
    private let key = "printLabelHistory"
    private let maxItems = 50

    @Published private(set) var items: [PrintLabelHistoryItem] = []

    private init() {
        load()
    }

    /// Muat riwayat dari UserDefaults saat inisialisasi.
    func load() {
        guard let data = userDefaults.data(forKey: key),
              let decoded = try? JSONDecoder().decode([PrintLabelHistoryItem].self, from: data) else {
            items = []
            return
        }
        items = decoded
    }

    /// Simpan item baru ke posisi terbaru (index 0), trim item terlama bila melebihi maxItems.
    func add(_ item: PrintLabelHistoryItem) {
        items.insert(item, at: 0)
        if items.count > maxItems {
            items = Array(items.prefix(maxItems))
        }
        save()
    }

    /// Hapus item pada index tertentu.
    func remove(atOffsets offsets: IndexSet) {
        items.remove(atOffsets: offsets)
        save()
    }

    /// Hapus semua riwayat.
    func removeAll() {
        items.removeAll()
        save()
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        userDefaults.set(data, forKey: key)
    }
}
