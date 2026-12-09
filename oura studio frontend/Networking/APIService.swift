import Foundation
import Combine

enum APIError: LocalizedError {
    case invalidURL
    case unauthorized
    case serverError(Int, String)
    case decodingError(Error)
    case networkError(Error)
    case conflict(String)
    case notFound

    var errorDescription: String? {
        switch self {
        case .invalidURL:             return "URL tidak valid"
        case .unauthorized:           return "Sesi kadaluarsa. Silakan masuk kembali."
        case .serverError(_, let m):  return m
        case .decodingError(let e):   return "Decode error: \(e.localizedDescription)"
        case .networkError(let e):    return "Koneksi gagal: \(e.localizedDescription)"
        case .conflict(let m):        return m
        case .notFound:               return "Data tidak ditemukan"
        }
    }
}

class APIService: ObservableObject {
    static let shared = APIService()

    var baseURL: String = AppConfig.apiBaseURL
    var authToken: String? = nil
    @Published var useMock: Bool = false
    var onUnauthorized: (() -> Void)? = nil

    private var session: URLSession = .shared

    private let dateFmt: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private lazy var decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let str = try container.decode(String.self)
            
            // Try standard ISO8601 with/without timezone and fractional seconds
            let isoFormatter = ISO8601DateFormatter()
            isoFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = isoFormatter.date(from: str) {
                return date
            }
            
            let isoFormatterNoMillis = ISO8601DateFormatter()
            isoFormatterNoMillis.formatOptions = [.withInternetDateTime]
            if let date = isoFormatterNoMillis.date(from: str) {
                return date
            }

            // Fallback to custom DateFormatter patterns for various backend datetime string outputs
            let fmts: [String] = [
                "yyyy-MM-dd'T'HH:mm:ss.SSSSSSZ",
                "yyyy-MM-dd'T'HH:mm:ss.SSSSSS",
                "yyyy-MM-dd'T'HH:mm:ss.SSSZ",
                "yyyy-MM-dd'T'HH:mm:ss.SSS",
                "yyyy-MM-dd'T'HH:mm:ssZ",
                "yyyy-MM-dd'T'HH:mm:ss",
                "yyyy-MM-dd HH:mm:ss.SSSSSS",
                "yyyy-MM-dd HH:mm:ss.SSS",
                "yyyy-MM-dd HH:mm:ss",
                "yyyy-MM-dd"
            ]
            
            for format in fmts {
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.dateFormat = format
                formatter.timeZone = TimeZone(secondsFromGMT: 0)
                if let date = formatter.date(from: str) {
                    return date
                }
            }
            
            throw DecodingError.dataCorruptedError(in: container,
                debugDescription: "Cannot parse date: \(str)")
        }
        return d
    }()

    private lazy var encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    // MARK: - Core HTTP helpers

    init() {
        let config = URLSessionConfiguration.default
        config.urlCache = URLCache(memoryCapacity: 8 * 1024 * 1024, diskCapacity: 50 * 1024 * 1024, diskPath: "oura_api_cache")
        config.requestCachePolicy = .useProtocolCachePolicy
        self.session = URLSession(configuration: config)
    }

    private func buildRequest(_ method: String, path: String, bodyData: Data? = nil) throws -> URLRequest {
        guard let url = URL(string: baseURL + path) else { throw APIError.invalidURL }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token = authToken {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        req.httpBody = bodyData
        return req
    }

    private func execute(_ method: String, path: String, bodyData: Data? = nil) async throws -> Data {
        do {
            let req = try buildRequest(method, path: path, bodyData: bodyData)
            let (data, response) = try await session.data(for: req)
            if let http = response as? HTTPURLResponse {
                if http.statusCode == 401 {
                    if path.hasPrefix("/auth") {
                        let msg = (try? decoder.decode([String: String].self, from: data))?["detail"] ?? "Gagal verifikasi kredensial"
                        throw APIError.serverError(401, msg)
                    } else {
                        DispatchQueue.main.async { self.onUnauthorized?() }
                        throw APIError.unauthorized
                    }
                }
                if http.statusCode == 409 {
                    let msg = (try? decoder.decode([String: String].self, from: data))?["detail"] ?? "Konflik"
                    throw APIError.conflict(msg)
                }
                if http.statusCode >= 400 {
                    let msg = (try? decoder.decode([String: String].self, from: data))?["detail"] ?? "Server error"
                    throw APIError.serverError(http.statusCode, msg)
                }
            }
            return data
        } catch let e as APIError { throw e }
        // Task dibatalkan (pindah tab/halaman, .task di-cancel SwiftUI) BUKAN gangguan
        // jaringan — teruskan sebagai CancellationError agar caller bisa mengabaikannya
        // diam-diam, bukan menampilkannya sebagai "Koneksi gagal: cancelled".
        catch let e as CancellationError { throw e }
        catch let e as URLError where e.code == .cancelled { throw CancellationError() }
        catch { throw APIError.networkError(error) }
    }

    // Central decode with detailed console logging on failure.
    private func loggedDecode<T: Decodable>(_ type: T.Type, from data: Data, path: String) throws -> T {
        do {
            return try decoder.decode(type, from: data)
        } catch let e as DecodingError {
            let raw = String(data: data, encoding: .utf8) ?? "<non-utf8>"
            var detail = ""
            switch e {
            case .keyNotFound(let key, let ctx):
                detail = "keyNotFound '\(key.stringValue)' at [\(ctx.codingPath.map(\.stringValue).joined(separator: "."))]"
            case .valueNotFound(let t, let ctx):
                detail = "valueNotFound \(t) at [\(ctx.codingPath.map(\.stringValue).joined(separator: "."))]"
            case .typeMismatch(let t, let ctx):
                detail = "typeMismatch expected \(t) at [\(ctx.codingPath.map(\.stringValue).joined(separator: "."))]"
            case .dataCorrupted(let ctx):
                detail = "dataCorrupted: \(ctx.debugDescription)"
            @unknown default:
                detail = "\(e)"
            }
            print("🔴 [API] DecodingError \(path) → \(type): \(detail)")
            print("🔴 [API] Raw response: \(raw.prefix(800))")
            throw APIError.decodingError(NSError(
                domain: "APIDecoding",
                code: 0,
                userInfo: [NSLocalizedDescriptionKey: detail]
            ))
        } catch {
            throw APIError.decodingError(error)
        }
    }

    private func get<T: Decodable>(path: String) async throws -> T {
        let data = try await execute("GET", path: path)
        return try loggedDecode(T.self, from: data, path: path)
    }

    private func post<B: Encodable, T: Decodable>(path: String, body: B) async throws -> T {
        let data = try await execute("POST", path: path, bodyData: try encoder.encode(body))
        return try loggedDecode(T.self, from: data, path: path)
    }

    private func postVoid<B: Encodable>(path: String, body: B) async throws {
        _ = try await execute("POST", path: path, bodyData: try encoder.encode(body))
    }

    private func postNoBody<T: Decodable>(path: String) async throws -> T {
        let data = try await execute("POST", path: path)
        return try loggedDecode(T.self, from: data, path: path)
    }

    private func postNoBodyVoid(path: String) async throws {
        _ = try await execute("POST", path: path)
    }

    private func patch<B: Encodable, T: Decodable>(path: String, body: B) async throws -> T {
        let data = try await execute("PATCH", path: path, bodyData: try encoder.encode(body))
        return try loggedDecode(T.self, from: data, path: path)
    }

    private func patchVoid<B: Encodable>(path: String, body: B) async throws {
        _ = try await execute("PATCH", path: path, bodyData: try encoder.encode(body))
    }

    private func delete(path: String) async throws {
        _ = try await execute("DELETE", path: path)
    }

    // MARK: - Auth

    func loginWithGoogle(idToken: String?, invitationToken: String? = nil) async throws -> LoginResponse {
        if useMock { return try await MockAPIService.shared.loginWithGoogle(idToken: idToken) }
        guard let token = idToken else { throw APIError.serverError(0, "Google ID token kosong") }
        return try await post(path: "/auth/google", body: GoogleLoginRequest(idToken: token, invitationToken: invitationToken))
    }

    func verifyInvite(email: String, code: String) async throws -> VerifyInviteResponse {
        if useMock { return VerifyInviteResponse(invitationToken: "mock-invitation-token-\(UUID())") }
        return try await post(path: "/auth/verify-invite", body: VerifyInviteRequest(email: email, code: code))
    }

    // MARK: - Materials

    func getMaterials(search: String? = nil) async throws -> [Material] {
        if useMock { return try await MockAPIService.shared.getMaterials(search: search) }
        let q = search.flatMap { $0.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) }.map { "?search=\($0)" } ?? ""
        return try await get(path: "/materials\(q)")
    }

    func getMaterial(id: UUID) async throws -> Material {
        if useMock { return try await MockAPIService.shared.getMaterial(id: id) }
        return try await get(path: "/materials/\(id)")
    }

    func createMaterial(_ req: CreateMaterialRequest) async throws -> Material {
        if useMock { return try await MockAPIService.shared.createMaterial(req) }
        return try await post(path: "/materials", body: req)
    }

    func patchMaterial(id: UUID, _ req: PatchMaterialRequest) async throws -> Material {
        if useMock { return try await MockAPIService.shared.patchMaterial(id: id, req) }
        return try await patch(path: "/materials/\(id)", body: req)
    }

    func archiveMaterial(id: UUID) async throws -> Material {
        try await patchMaterial(id: id, PatchMaterialRequest(isArchived: true))
    }

    func unarchiveMaterial(id: UUID) async throws -> Material {
        try await patchMaterial(id: id, PatchMaterialRequest(isArchived: false))
    }

    func getPurchases(materialId: UUID) async throws -> [MaterialPurchase] {
        if useMock { return try await MockAPIService.shared.getPurchases(materialId: materialId) }
        return try await get(path: "/materials/\(materialId)/purchases")
    }

    func createPurchase(materialId: UUID, _ req: CreatePurchaseRequest) async throws -> MaterialPurchase {
        if useMock { return try await MockAPIService.shared.createPurchase(materialId: materialId, req) }
        return try await post(path: "/materials/\(materialId)/purchases", body: req)
    }

    func patchPurchase(materialId: UUID, purchaseId: UUID, _ req: PatchPurchaseRequest) async throws -> MaterialPurchase {
        if useMock { return try await MockAPIService.shared.patchPurchase(materialId: materialId, purchaseId: purchaseId, req) }
        return try await patch(path: "/materials/\(materialId)/purchases/\(purchaseId)", body: req)
    }

    func deletePurchase(materialId: UUID, purchaseId: UUID) async throws {
        if useMock { return try await MockAPIService.shared.deletePurchase(materialId: materialId, purchaseId: purchaseId) }
        try await delete(path: "/materials/\(materialId)/purchases/\(purchaseId)")
    }

    // MARK: - Suppliers

    func getSuppliers(search: String? = nil) async throws -> [Supplier] {
        if useMock { return try await MockAPIService.shared.getSuppliers(search: search) }
        let q = search.flatMap { $0.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) }.map { "?search=\($0)" } ?? ""
        return try await get(path: "/suppliers\(q)")
    }

    func createSupplier(name: String) async throws -> Supplier {
        if useMock { return try await MockAPIService.shared.createSupplier(name: name) }
        return try await post(path: "/suppliers", body: CreateSupplierRequest(name: name))
    }

    // MARK: - Products

    func getProducts(page: Int = 1, limit: Int = 50, search: String? = nil, category: String? = nil) async throws -> PaginatedResponse<Product> {
        if useMock { return try await MockAPIService.shared.getProducts(page: page, limit: limit, search: search) }
        var path = "/products?page=\(page)&limit=\(limit)"
        if let q = search?.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            path += "&search=\(q)"
        }
        if let cat = category, cat.lowercased() != "all" {
            path += "&category=\(cat.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? cat)"
        }
        return try await get(path: path)
    }

    // v3.81: Statistik ringkasan produk dari endpoint terpisah (bukan dari pagination list)
    // agar tampil instan tanpa menunggu semua halaman produk dimuat.
    func getProductStats(category: String? = nil) async throws -> ProductStats {
        if useMock { return try await MockAPIService.shared.getProductStats() }
        var path = "/products/stats"
        if let cat = category, cat.lowercased() != "all" {
            path += "?category=\(cat.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? cat)"
        }
        return try await get(path: path)
    }

    func getProducts() async throws -> [Product] {
        if useMock { return try await MockAPIService.shared.getProducts() }
        // Paginate semua produk (tanpa limit 500) untuk membangun kamus kategori lengkap.
        var all: [Product] = []
        var page = 1
        while page <= 20 {
            let res: PaginatedResponse<Product> = try await get(path: "/products?page=\(page)&limit=500")
            all.append(contentsOf: res.data)
            if res.nextPage == nil || res.data.isEmpty { break }
            page += 1
        }
        return all
    }

    /// Ambil satu produk berdasarkan ID (termasuk kategori). Digunakan sebagai fallback
    /// saat produk belum ada di kamus preload (mis. produk baru / di luar 500 pertama).
    func getProductById(id: UUID) async throws -> Product {
        if useMock { return try await MockAPIService.shared.getProductById(id: id) }
        return try await get(path: "/products/\(id.uuidString)")
    }

    func createProduct(name: String, sku: String? = nil, category: String? = nil) async throws -> Product {
        if useMock { return try await MockAPIService.shared.createProduct(name: name, sku: sku, category: category) }
        return try await post(path: "/products", body: CreateProductRequest(name: name, sku: sku, category: category))
    }

    func getProductSizes(sku: String, productName: String? = nil) async throws -> [ProductSizeDetail] {
        if useMock { return try await MockAPIService.shared.getProductSizes(sku: sku) }
        let basic: [ProductSizeBasic] = try await get(path: "/products/\(sku)/sizes")
        // Skip extra GET /products?page=1&limit=500 when caller already knows the name
        // (e.g. ProdukDetailView passes product.name). Falls back to resolve for legacy callers.
        let name: String
        if let productName { name = productName } else { name = await resolveProductName(sku: sku) }
        return basic.map { sizeDetailFromBasic($0, sku: sku, productName: name) }
    }

    func createProductSize(sku: String, sizeLabel: String, fabricVariantName: String? = nil, reorderMinQty: Double? = nil, productName: String? = nil) async throws -> ProductSizeDetail {
        if useMock { return try await MockAPIService.shared.createProductSize(sku: sku, sizeLabel: sizeLabel, fabricVariantName: fabricVariantName, reorderMinQty: reorderMinQty) }
        let basic: ProductSizeBasic = try await post(path: "/products/\(sku)/sizes", body: CreateProductSizeRequest(sizeLabel: sizeLabel, fabricVariantName: fabricVariantName, reorderMinQty: reorderMinQty))
        let name: String
        if let productName { name = productName } else { name = await resolveProductName(sku: sku) }
        return sizeDetailFromBasic(basic, sku: sku, productName: name)
    }

    func patchProductSize(sku: String, sizeId: UUID, _ req: PatchProductSizeRequest, productName: String? = nil) async throws -> ProductSizeDetail {
        if useMock { return try await MockAPIService.shared.patchProductSize(sku: sku, sizeId: sizeId, req) }
        let basic: ProductSizeBasic = try await patch(path: "/products/\(sku)/sizes/\(sizeId.uuidString)", body: req)
        let name: String
        if let productName { name = productName } else { name = await resolveProductName(sku: sku) }
        return sizeDetailFromBasic(basic, sku: sku, productName: name)
    }

    func getPriceAdvisor(sku: String, sizeId: UUID, _ req: PriceAdvisorRequest) async throws -> PriceAdvisorResponse {
        if useMock { return try await MockAPIService.shared.getPriceAdvisor(sku: sku, sizeId: sizeId, req) }
        return try await post(path: "/products/\(sku)/sizes/\(sizeId.uuidString)/price-advisor", body: req)
    }

    func patchProduct(sku: String, name: String, category: String? = nil) async throws -> Product {
        if useMock { return try await MockAPIService.shared.patchProduct(sku: sku, name: name, category: category) }
        return try await patch(path: "/products/\(sku)", body: PatchProductRequest(name: name, category: category))
    }

    func downloadShopeeBulkUploadExcel(productIds: [UUID]? = nil) async throws -> URL {
        if useMock { return try await MockAPIService.shared.downloadShopeeBulkUploadExcel(productIds: productIds) }
        guard var components = URLComponents(string: baseURL + "/products/shopee-bulk-upload") else {
            throw APIError.invalidURL
        }
        
        // v3.79: sertakan daftar ID produk terpilih sebagai query parameter (opsional).
        if let productIds, !productIds.isEmpty {
            components.queryItems = [
                URLQueryItem(name: "product_ids", value: productIds.map { $0.uuidString }.joined(separator: ","))
            ]
        }
        
        guard let url = components.url else {
            throw APIError.invalidURL
        }
        
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        if let token = KeychainManager.loadToken() {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        
        // Wait, execute or download? URLSession.shared.download is used to get a file on disk
        let (tempLocalURL, response) = try await URLSession.shared.download(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw APIError.serverError(500, "Koneksi ke server gagal")
        }
        guard httpResponse.statusCode == 200 else {
            throw APIError.serverError(httpResponse.statusCode, "Gagal mengunduh file template Shopee (Status: \(httpResponse.statusCode))")
        }
        
        let fileManager = FileManager.default
        let documentsURL = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let destinationURL = documentsURL.appendingPathComponent("Shopee_Mass_Upload_\(Int(Date().timeIntervalSince1970)).xlsx")
        
        if fileManager.fileExists(atPath: destinationURL.path) {
            try? fileManager.removeItem(at: destinationURL)
        }
        try fileManager.moveItem(at: tempLocalURL, to: destinationURL)
        
        return destinationURL
    }

    // Soft-archives a product via PATCH (backend requires name alongside is_archived).
    // Do NOT use DELETE — it hard-deletes and cascades to sizes and pattern specs.
    func archiveProduct(sku: String, currentName: String) async throws {
        if useMock { return try await MockAPIService.shared.archiveProduct(sku: sku) }
        let _: Product = try await patch(path: "/products/\(sku)",
                                         body: ArchiveProductRequest(name: currentName, isArchived: true))
    }

    func archiveProductSize(sku: String, sizeId: UUID) async throws {
        if useMock { return try await MockAPIService.shared.archiveProductSize(sku: sku, sizeId: sizeId) }
        let _: ProductSizeBasic = try await patch(path: "/products/\(sku)/sizes/\(sizeId.uuidString)",
                                                   body: PatchProductSizeRequest(isArchived: true))
    }

    // MARK: - Produk Bundling (v3.96)

    func patchProductBundle(sku: String, name: String, category: String?, isBundle: Bool?, packagingCost: Double?) async throws -> Product {
        if useMock { return try await MockAPIService.shared.patchProductBundle(sku: sku, name: name, category: category, isBundle: isBundle, packagingCost: packagingCost) }
        return try await patch(path: "/products/\(sku)",
                               body: PatchProductBundleRequest(name: name, category: category, isBundle: isBundle, packagingCost: packagingCost))
    }

    func getProductBundle(sku: String) async throws -> BundleOut? {
        if useMock { return try await MockAPIService.shared.getProductBundle(sku: sku) }
        return try await get(path: "/products/\(sku)/bundle")
    }

    func addBundleItem(sku: String, productSizeId: UUID, qtyPerPack: Int? = nil) async throws -> ProductBundleItem {
        if useMock { return try await MockAPIService.shared.addBundleItem(sku: sku, productSizeId: productSizeId, qtyPerPack: qtyPerPack) }
        let req = BundleItemCreateRequest(productSizeId: productSizeId, qtyPerPack: qtyPerPack)
        return try await post(path: "/products/\(sku)/bundle/items", body: req)
    }

    func deleteBundleItem(sku: String, bundleItemId: UUID) async throws {
        if useMock { return try await MockAPIService.shared.deleteBundleItem(sku: sku, bundleItemId: bundleItemId) }
        try await delete(path: "/products/\(sku)/bundle/items/\(bundleItemId.uuidString)")
    }

    func removeBundleFlag(sku: String) async throws -> Bool {
        if useMock { return try await MockAPIService.shared.removeBundleFlag(sku: sku) }
        try await delete(path: "/products/\(sku)/bundle")
        return true
    }

    func adjustStock(sku: String, sizeId: UUID, qty: Int, reason: String, note: String? = nil) async throws -> ProductSizeDetail {
        if useMock { return try await MockAPIService.shared.adjustStock(sku: sku, sizeId: sizeId, qty: qty, reason: reason, note: note) }
        let req = StockAdjustmentRequest(productSizeId: sizeId, changeQty: qty, reason: reason, note: note)
        let _: StockAdjustmentLedgerEntry = try await post(path: "/stock/adjustments", body: req)
        return try await getProductSizeById(id: sizeId)
    }

    // MARK: - Stock Opname (v3.89)

    func getStockOpnameSessions(status: String? = nil, from: Date? = nil, to: Date? = nil, page: Int = 1, limit: Int = 50) async throws -> PaginatedResponse<StockOpnameSession> {
        if useMock { return try await MockAPIService.shared.getStockOpnameSessions() }
        var path = "/stock-opname/sessions?page=\(page)&limit=\(limit)"
        if let s = status { path += "&status=\(s.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? s)" }
        if let f = from { path += "&from=\(f.timeIntervalSince1970)" }
        if let t = to { path += "&to=\(t.timeIntervalSince1970)" }
        return try await get(path: path)
    }

    func getStockOpnameSession(id: UUID) async throws -> StockOpnameSession {
        if useMock { return try await MockAPIService.shared.getStockOpnameSession(id: id) }
        return try await get(path: "/stock-opname/sessions/\(id.uuidString)")
    }

    // Note: backend returns StockOpnameSessionDetailOut which includes items enriched.
    // Frontend model alias: StockOpnameSession with items.
    func createStockOpnameSession(note: String?) async throws -> StockOpnameSession {
        if useMock { return try await MockAPIService.shared.createStockOpnameSession(note: note) }
        let req = CreateStockOpnameSessionRequest(note: note)
        return try await post(path: "/stock-opname/sessions", body: req)
    }

    func addStockOpnameItem(sessionId: UUID, productSizeId: UUID, scannedQty: Double?, note: String?) async throws -> StockOpnameItem {
        if useMock { return try await MockAPIService.shared.addStockOpnameItem(sessionId: sessionId, productSizeId: productSizeId, scannedQty: scannedQty, note: note) }
        let req = AddStockOpnameItemRequest(productSizeId: productSizeId, scannedQty: scannedQty, note: note)
        return try await post(path: "/stock-opname/sessions/\(sessionId.uuidString)/items", body: req)
    }

    func updateStockOpnameItem(sessionId: UUID, itemId: UUID, scannedQty: Double?, note: String?) async throws -> StockOpnameItem {
        if useMock { return try await MockAPIService.shared.updateStockOpnameItem(sessionId: sessionId, itemId: itemId, scannedQty: scannedQty, note: note) }
        let req = UpdateStockOpnameItemRequest(scannedQty: scannedQty, note: note)
        return try await patch(path: "/stock-opname/sessions/\(sessionId.uuidString)/items/\(itemId.uuidString)", body: req)
    }

    func deleteStockOpnameItem(sessionId: UUID, itemId: UUID) async throws {
        if useMock { return try await MockAPIService.shared.deleteStockOpnameItem(sessionId: sessionId, itemId: itemId) }
        try await delete(path: "/stock-opname/sessions/\(sessionId.uuidString)/items/\(itemId.uuidString)")
    }

    func completeStockOpnameSession(sessionId: UUID) async throws -> CompleteStockOpnameResponse {
        if useMock { return try await MockAPIService.shared.completeStockOpnameSession(sessionId: sessionId) }
        return try await postNoBody(path: "/stock-opname/sessions/\(sessionId.uuidString)/complete")
    }

    func cancelStockOpnameSession(sessionId: UUID) async throws -> StockOpnameSession {
        if useMock { return try await MockAPIService.shared.cancelStockOpnameSession(sessionId: sessionId) }
        return try await postNoBody(path: "/stock-opname/sessions/\(sessionId.uuidString)/cancel")
    }

    func resumeStockOpnameSession(sessionId: UUID) async throws -> StockOpnameSession {
        if useMock { return try await MockAPIService.shared.resumeStockOpnameSession(sessionId: sessionId) }
        return try await postNoBody(path: "/stock-opname/sessions/\(sessionId.uuidString)/resume")
    }

    func addStockFromBahan(sku: String, sizeId: UUID, qty: Int, specId: UUID, productName: String? = nil) async throws -> ProductSizeDetail {
        if useMock { return try await MockAPIService.shared.addStockFromBahan(sku: sku, sizeId: sizeId, qty: qty, specId: specId) }
        struct Req: Encodable { let qty: Int; let specId: UUID; enum CodingKeys: String, CodingKey { case qty; case specId = "spec_id" } }
        let basic: ProductSizeBasic = try await post(path: "/products/\(sku)/sizes/\(sizeId.uuidString)/stock-from-bahan",
                                                     body: Req(qty: qty, specId: specId))
        let name: String
        if let productName { name = productName } else { name = await resolveProductName(sku: sku) }
        return sizeDetailFromBasic(basic, sku: sku, productName: name)
    }

    func uploadProductSizeImage(sku: String, sizeId: UUID, imageData: Data) async throws -> ProductSizeImage {
        if useMock { return try await MockAPIService.shared.uploadProductSizeImage(sku: sku, sizeId: sizeId, imageData: imageData) }
        
        let boundary = "Boundary-\(UUID().uuidString)"
        guard let url = URL(string: baseURL + "/products/\(sku)/sizes/\(sizeId.uuidString)/images") else { throw APIError.invalidURL }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        if let token = authToken {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        
        var body = Data()
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"image.jpg\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: image/jpeg\r\n\r\n".data(using: .utf8)!)
        body.append(imageData)
        body.append("\r\n".data(using: .utf8)!)
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)
        
        request.httpBody = body
        
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse {
            if http.statusCode == 401 {
                DispatchQueue.main.async { self.onUnauthorized?() }
                throw APIError.unauthorized
            }
            if http.statusCode >= 400 {
                let msg = (try? decoder.decode([String: String].self, from: data))?["detail"] ?? "Server error"
                throw APIError.serverError(http.statusCode, msg)
            }
        }
        
        return try loggedDecode(ProductSizeImage.self, from: data, path: "/products/\(sku)/sizes/\(sizeId.uuidString)/images")
    }

    func deleteProductSizeImage(sku: String, sizeId: UUID, imageId: UUID) async throws {
        if useMock { return try await MockAPIService.shared.deleteProductSizeImage(sku: sku, sizeId: sizeId, imageId: imageId) }
        try await delete(path: "/products/\(sku)/sizes/\(sizeId.uuidString)/images/\(imageId.uuidString)")
    }

    // MARK: - v3.62 Galeri Utama + wakil Shopee

    func getProductImages(sku: String) async throws -> [ProductImage] {
        if useMock { return try await MockAPIService.shared.getProductImages(sku: sku) }
        return try await get(path: "/products/\(sku)/images")
    }

    func uploadProductImage(sku: String, imageData: Data) async throws -> ProductImage {
        if useMock { return try await MockAPIService.shared.uploadProductImage(sku: sku, imageData: imageData) }
        let boundary = "Boundary-\(UUID().uuidString)"
        guard let url = URL(string: baseURL + "/products/\(sku)/images") else { throw APIError.invalidURL }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        if let token = authToken {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        var body = Data()
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"image.jpg\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: image/jpeg\r\n\r\n".data(using: .utf8)!)
        body.append(imageData)
        body.append("\r\n".data(using: .utf8)!)
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)
        request.httpBody = body
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse {
            if http.statusCode == 401 {
                DispatchQueue.main.async { self.onUnauthorized?() }
                throw APIError.unauthorized
            }
            if http.statusCode == 409 { throw APIError.serverError(http.statusCode, "Galeri utama penuh (maks 9 foto)") }
            if http.statusCode >= 400 {
                let msg = (try? decoder.decode([String: String].self, from: data))?["detail"] ?? "Server error"
                throw APIError.serverError(http.statusCode, msg)
            }
        }
        return try loggedDecode(ProductImage.self, from: data, path: "/products/\(sku)/images")
    }

    func patchProductImage(sku: String, imageId: UUID, isCover: Bool? = nil, sortOrder: Int? = nil) async throws -> ProductImage {
        if useMock { return try await MockAPIService.shared.patchProductImage(sku: sku, imageId: imageId, isCover: isCover, sortOrder: sortOrder) }
        struct Req: Encodable {
            let isCover: Bool?
            let sortOrder: Int?
            enum CodingKeys: String, CodingKey { case isCover = "is_cover"; case sortOrder = "sort_order" }
        }
        return try await patch(path: "/products/\(sku)/images/\(imageId.uuidString)", body: Req(isCover: isCover, sortOrder: sortOrder))
    }

    func deleteProductImage(sku: String, imageId: UUID) async throws {
        if useMock { return try await MockAPIService.shared.deleteProductImage(sku: sku, imageId: imageId) }
        try await delete(path: "/products/\(sku)/images/\(imageId.uuidString)")
    }

    func selectSizeShopeeImage(sku: String, sizeId: UUID, imageId: UUID, selected: Bool) async throws -> SizeImageSelectResponse {
        if useMock { return try await MockAPIService.shared.selectSizeShopeeImage(sku: sku, sizeId: sizeId, imageId: imageId, selected: selected) }
        struct Req: Encodable { let selected: Bool }
        return try await patch(path: "/products/\(sku)/sizes/\(sizeId.uuidString)/images/\(imageId.uuidString)/select", body: Req(selected: selected))
    }

    func getShopeePayload(sku: String) async throws -> ShopeePayload {
        if useMock { return try await MockAPIService.shared.getShopeePayload(sku: sku) }
        return try await get(path: "/products/\(sku)/shopee-payload")
    }

    // v3.62: copy a gallery photo into a size variant (becomes Shopee wakil).
    func assignGalleryImageToSize(sku: String, sizeId: UUID, galleryImageId: UUID, setAsWakil: Bool = true) async throws -> SizeImageSelectResponse {
        if useMock { return try await MockAPIService.shared.assignGalleryImageToSize(sku: sku, sizeId: sizeId, galleryImageId: galleryImageId, setAsWakil: setAsWakil) }
        struct Req: Encodable {
            let galleryImageId: UUID
            let setAsWakil: Bool
            enum CodingKeys: String, CodingKey { case galleryImageId = "gallery_image_id"; case setAsWakil = "set_as_wakil" }
        }
        return try await post(path: "/products/\(sku)/sizes/\(sizeId.uuidString)/images/from-gallery",
                              body: Req(galleryImageId: galleryImageId, setAsWakil: setAsWakil))
    }

    func getMaterialUsage(materialId: UUID) async throws -> [MaterialUsageEntry] {
        if useMock { return try await MockAPIService.shared.getMaterialUsage(materialId: materialId) }
        return try await get(path: "/materials/\(materialId)/usage")
    }

    func getFabricFamilies() async throws -> [String] {
        if useMock { return try await MockAPIService.shared.getFabricFamilies() }
        return try await get(path: "/materials/families")
    }

    func addStockManual(sku: String, sizeId: UUID, qty: Int, materialId: UUID, cutWidthCm: Double, cutLengthCm: Double, productName: String? = nil) async throws -> ProductSizeDetail {
        if useMock { return try await MockAPIService.shared.addStockManual(sku: sku, sizeId: sizeId, qty: qty, materialId: materialId, cutWidthCm: cutWidthCm, cutLengthCm: cutLengthCm) }
        struct Req: Encodable {
            let qty: Int; let materialId: UUID; let cutWidthCm: Double; let cutLengthCm: Double
            enum CodingKeys: String, CodingKey { case qty; case materialId = "material_id"; case cutWidthCm = "cut_width_cm"; case cutLengthCm = "cut_length_cm" }
        }
        let basic: ProductSizeBasic = try await post(path: "/products/\(sku)/sizes/\(sizeId.uuidString)/stock-manual",
                                                     body: Req(qty: qty, materialId: materialId, cutWidthCm: cutWidthCm, cutLengthCm: cutLengthCm))
        let name: String
        if let productName { name = productName } else { name = await resolveProductName(sku: sku) }
        return sizeDetailFromBasic(basic, sku: sku, productName: name)
    }

    func getAllProductSizes(page: Int = 1, limit: Int = 50) async throws -> PaginatedResponse<ProductSizeDetail> {
        if useMock { return try await MockAPIService.shared.getAllProductSizes(page: page, limit: limit) }
        return try await get(path: "/product-sizes?page=\(page)&limit=\(limit)")
    }

    // v3.85: server-side search support
    func getAllProductSizes(page: Int = 1, limit: Int = 50, search: String? = nil, all: Bool = false) async throws -> PaginatedResponse<ProductSizeDetail> {
        if useMock { return try await MockAPIService.shared.getAllProductSizes(page: page, limit: limit, search: search, all: all) }
        var path = "/product-sizes?page=\(page)&limit=\(limit)"
        if let q = search?.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            path += "&search=\(q)"
        }
        if all { path += "&all=true" }
        return try await get(path: path)
    }

    func getAllProductSizes() async throws -> [ProductSizeDetail] {
        if useMock { return try await MockAPIService.shared.getAllProductSizes() }
        var all: [ProductSizeDetail] = []
        var page = 1
        while page <= 20 {
            let res: PaginatedResponse<ProductSizeDetail> = try await get(path: "/product-sizes?page=\(page)&limit=500")
            all.append(contentsOf: res.data)
            if res.nextPage == nil || res.data.isEmpty { break }
            page += 1
        }
        return all
    }

    func getProductSizeById(id: UUID) async throws -> ProductSizeDetail {
        if useMock { return try await MockAPIService.shared.getProductSizeById(id: id) }
        return try await get(path: "/product-sizes/\(id.uuidString)")
    }

    // MARK: - v3.69 Slim scan endpoints

    func getSlimProductSizes() async throws -> [ProductSizeSlim] {
        if useMock { return try await MockAPIService.shared.getSlimProductSizes() }
        var all: [ProductSizeSlim] = []
        var page = 1
        while page <= 10 {
            do {
                let res: PaginatedResponse<ProductSizeSlim> = try await get(path: "/product-sizes/slim?page=\(page)&limit=500&with_total=false")
                all.append(contentsOf: res.data)
                if res.nextPage == nil { break }
                page += 1
            } catch {
                // fallback kompatibilitas backend lama
                let res: PaginatedResponse<ProductSizeSlim> = try await get(path: "/product-sizes/slim?page=\(page)&limit=500")
                all.append(contentsOf: res.data)
                if res.nextPage == nil { break }
                page += 1
            }
        }
        if all.isEmpty {
            // terakhir fallback ke full jika slim tidak tersedia
            do {
                let res: PaginatedResponse<ProductSizeSlim> = try await get(path: "/product-sizes/slim?page=1&limit=500")
                all = res.data
            } catch {
                let full: PaginatedResponse<ProductSizeDetail> = try await get(path: "/product-sizes?page=1&limit=500")
                return full.data.map { ProductSizeSlim(detail: $0) }
            }
        }
        return all
    }

    /// Batch slim resolve. Backend lama (belum deploy v3.69) menjawab 404
    /// (path tak dikenal) atau 422 (`scan-resolve` tertelan path `{size_id}` +
    /// gagal validasi UUID) — caller (`revalidateSmart`) fallback ke N× full.
    func scanResolve(ids: [UUID]) async throws -> ScanResolveResponse {
        if useMock { return try await MockAPIService.shared.scanResolve(ids: ids) }
        guard !ids.isEmpty else { return ScanResolveResponse(items: [], missingIds: []) }
        let csv = ids.map { $0.uuidString }.joined(separator: ",")
        return try await get(path: "/product-sizes/scan-resolve?ids=\(csv)")
    }

    func getStockLedger(from: Date, to: Date) async throws -> [StockAdjustmentLedgerEntry] {
        if useMock { return try await MockAPIService.shared.getStockLedger(from: from, to: to) }
        
        // Defensively shift 'to' by +1 day so that any database query filtering with '<= to_date'
        // (which casts to 'YYYY-MM-DD 00:00:00') correctly includes all entries created during the 'to' day.
        let shiftedTo = Calendar.current.date(byAdding: .day, value: 1, to: to) ?? to
        let q = "?from=\(dateFmt.string(from: from))&to=\(dateFmt.string(from: shiftedTo))"
        return try await get(path: "/stock-ledger\(q)")
    }

    // Converts a flat ProductSizeBasic (list endpoint format) to the enriched ProductSizeDetail
    // the UI expects. stock breakdown fields (production/manual) are not available in list responses.
    private func sizeDetailFromBasic(_ basic: ProductSizeBasic, sku: String, productName: String) -> ProductSizeDetail {
        ProductSizeDetail(
            id: basic.id,
            productId: basic.productId,
            productSku: sku,
            productName: productName,
            sizeLabel: basic.sizeLabel,
            fabricVariantName: basic.fabricVariantName,
            reorderMinQty: basic.reorderMinQty,
            isArchived: basic.isArchived,
            currentStockQty: basic.currentStockQty,
            productionStockQty: basic.productionStockQty ?? 0,
            manualStockQty: basic.manualStockQty ?? 0,
            latestHppBreakdown: basic.latestHppBreakdown,
            sellingPrice: basic.sellingPrice,
            marginPct: basic.marginPct,
            manualHppFabric: basic.manualHppFabric,
            manualHppPooled: basic.manualHppPooled,
            manualHppHardware: basic.manualHppHardware,
            manualHppLabor: basic.manualHppLabor,
            manualHppOverhead: basic.manualHppOverhead,
            images: basic.images,
            isBundle: basic.isBundle,
            packagingCost: basic.packagingCost
        )
    }

    // Looks up a product's display name from /products by SKU. Falls back to the SKU if not found.
    private func resolveProductName(sku: String) async -> String {
        let products: [Product] = (try? await getProducts()) ?? []
        return products.first(where: { $0.sku == sku })?.name ?? sku
    }

    // v3.73: looks up a product's category from /products by SKU. Falls back to nil if not found.
    // Used to gate scrunchie default selling price in ProdukSizeDetailView when the caller
    // (QR/Beranda/Reports entry points) can't pass the category directly.
    func resolveProductCategory(sku: String) async -> String? {
        let products: [Product] = (try? await getProducts()) ?? []
        return products.first(where: { $0.sku == sku })?.category
    }

    // MARK: - Pattern Specs

    func getPatternSpecs(productId: UUID? = nil, size: String? = nil, fabricMaterialId: UUID? = nil) async throws -> [PatternSpec] {
        if useMock { return try await MockAPIService.shared.getPatternSpecs(productId: productId, size: size, fabricMaterialId: fabricMaterialId) }
        var params: [String] = []
        if let p = productId { params.append("product_id=\(p)") }
        if let s = size { params.append("size=\(s)") }
        if let f = fabricMaterialId { params.append("fabric_material_id=\(f)") }
        let q = params.isEmpty ? "" : "?" + params.joined(separator: "&")
        let raw: [BackendPatternSpec] = try await get(path: "/pattern-specs\(q)")
        return try await enrichPatternSpecs(raw)
    }

    func createOrUpdatePatternSpec(_ req: CreatePatternSpecRequest) async throws -> PatternSpec {
        if useMock { return try await MockAPIService.shared.createOrUpdatePatternSpec(req) }

        guard !req.fabrics.isEmpty else {
            throw APIError.serverError(400, "Pilih setidaknya satu kain untuk resep ini")
        }

        let backendReq = BackendCreatePatternSpecRequest(
            productSizeId: req.productSizeId,
            fabrics: req.fabrics.map { f in
                BackendCreatePatternSpecRequest.FabricLayerRequest(
                    materialId: f.materialId,
                    cutWidthCm: f.cutWidthCm,
                    cutHeightCm: f.cutLengthCm,  // UI "panjang" = backend "height"
                    rotationAllowed: f.rotationAllowed,
                    fabricLabel: nil
                )
            },
            estLaborMinutes: req.estLaborMinutes,
            components: req.components
        )

        let raw: BackendPatternSpec = try await post(path: "/pattern-specs", body: backendReq)
        let enriched = try await enrichPatternSpecs([raw])
        guard let spec = enriched.first else { throw APIError.serverError(0, "Gagal memuat resep baru") }
        return spec
    }

    func deletePatternSpec(id: UUID) async throws {
        if useMock { return try await MockAPIService.shared.deletePatternSpec(id: id) }
        try await delete(path: "/pattern-specs/\(id)")
    }

    func deactivatePatternSpec(id: UUID) async throws {
        if useMock { return }
        struct Body: Encodable { let isActive: Bool; enum CodingKeys: String, CodingKey { case isActive = "is_active" } }
        try await patchVoid(path: "/pattern-specs/\(id)", body: Body(isActive: false))
    }

    func getPatternSpecsForSize(productSku: String, sizeLabel: String) async throws -> [PatternSpec] {
        if useMock { return try await MockAPIService.shared.getPatternSpecsForSize(productSku: productSku, sizeLabel: sizeLabel) }
        let skuEnc  = productSku.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? productSku
        let sizeEnc = sizeLabel.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? sizeLabel
        let raw: [BackendPatternSpec] = try await get(path: "/pattern-specs?product_sku=\(skuEnc)&size_label=\(sizeEnc)")
        return try await enrichPatternSpecs(raw)
    }

    // Fetches all products and their sizes, returning a lookup from size UUID to (Product, ProductSizeBasic).
    // Used by enrichPatternSpecs and suggestLayouts to resolve product/size names from IDs.
    private func fetchSizeToProductMap() async throws -> [UUID: (product: Product, size: ProductSizeBasic)] {
        let products: [Product] = try await getProducts()
        var sizeToProduct: [UUID: (product: Product, size: ProductSizeBasic)] = [:]
        await withTaskGroup(of: [(Product, ProductSizeBasic)].self) { group in
            for product in products {
                let sku = product.sku
                let prod = product
                group.addTask {
                    let sizes: [ProductSizeBasic] = (try? await self.get(path: "/products/\(sku)/sizes")) ?? []
                    return sizes.map { (prod, $0) }
                }
            }
            for await pairs in group {
                for (product, size) in pairs {
                    sizeToProduct[size.id] = (product: product, size: size)
                }
            }
        }
        return sizeToProduct
    }

    // Joins raw backend specs with products/sizes to produce fully-enriched PatternSpec objects.
    // v2.4+: backend PatternSpecOut already JOINs Product/ProductSize so product_sku/name/size_label
    // come inline — no N+1. Legacy fetchSizeToProductMap (69 parallel GET /products/{sku}/sizes,
    // ~400ms each, pool exhaustion, 2.95 KiB x 69) is kept only as fallback when enrichment is missing.
    // v2.15+: material names come embedded in each BackendPatternFabric; separate materials fetch only needed for components.
    private func enrichPatternSpecs(_ raw: [BackendPatternSpec]) async throws -> [PatternSpec] {
        guard !raw.isEmpty else { return [] }

        let needsLegacy = raw.contains { $0.productSku == nil || $0.productName == nil || $0.sizeLabel == nil }
        var legacyMap: [UUID: (product: Product, size: ProductSizeBasic)] = [:]
        if needsLegacy {
            legacyMap = (try? await fetchSizeToProductMap()) ?? [:]
        }
        // Fetch materials (for component names) and non-archived product SKUs in parallel.
        // product SKUs are used to hide archived-product recipes when backend hasn't yet
        // filtered them (backend fix in pattern_specs.py adds Product.is_archived filter,
        // but until deployed the remote still returns 15 rows where 13 are on archived products).
        async let materialsTask: [Material] = get(path: "/materials")
        async let productsTask: PaginatedResponse<Product> = get(path: "/products?page=1&limit=500")
        let (materialsResult, productsResult) = await (try? materialsTask, try? productsTask)
        let materials: [Material] = materialsResult ?? []
        let allowedSkus: Set<String>? = productsResult.map { Set($0.data.map { $0.sku }) }

        let matNames = Dictionary(uniqueKeysWithValues: materials.map { ($0.id, $0.name) })

        return raw.compactMap { spec in
            let sku: String
            let name: String
            let label: String
            if let s = spec.productSku, let n = spec.productName, let l = spec.sizeLabel {
                // Hide archived-product recipes (backend still returns them until deployed filter ships).
                if let allowed = allowedSkus, !allowed.contains(s) { return nil }
                sku = s; name = n; label = l
            } else {
                guard let entry = legacyMap[spec.productSizeId] else {
                    print("⚠️ [enrichPatternSpecs] drop \(spec.id) — no enrichment and legacy map miss for \(spec.productSizeId)")
                    return nil
                }
                sku = entry.product.sku; name = entry.product.name; label = entry.size.sizeLabel
            }

            let fabrics = spec.fabrics.map { f in
                PatternFabric(
                    id: f.id,
                    materialId: f.materialId,
                    materialName: f.materialName,
                    fabricFamily: nil,            // populated when backend includes fabric_family in join
                    cutLengthCm: f.cutHeightCm,  // backend "height" = UI "panjang/length"
                    cutWidthCm: f.cutWidthCm,
                    rotationAllowed: f.rotationAllowed
                )
            }

            let comps = spec.components.map { c in
                PatternComponent(
                    id: c.id,
                    patternSpecId: spec.id,
                    materialId: c.materialId,
                    materialName: matNames[c.materialId] ?? "Hardware",
                    qtyPerUnit: c.qtyPerUnit
                )
            }

            return PatternSpec(
                id: spec.id,
                productSizeId: spec.productSizeId,
                productName: name,
                productSku: sku,
                sizeLabel: label,
                fabrics: fabrics,
                estLaborMinutes: spec.estLaborMinutes,
                isActive: spec.isActive,
                effectiveFrom: spec.effectiveFrom,
                effectiveTo: spec.effectiveTo,
                components: comps,
                usedInBatchCount: spec.usedInBatchCount
            )
        }
    }

    // MARK: - Optimizer

    func suggestLayouts(_ req: SuggestOptimizerRequest) async throws -> [OptimizerLayout] {
        if useMock { return try await MockAPIService.shared.suggestLayouts(req) }
        let resp: BackendSuggestOptimizerResponse = try await post(path: "/cutting-optimizer/suggest", body: req)
        // Sebelumnya: fetchSizeToProductMap() = GET /products?page=1 + 69× GET /products/{sku}/sizes
        // (≈ 70 request, pool exhaustion → Hitung tombol spinner sampai 5-10s)
        // Sekarang: hanya fetch ProductSize yang benar-benar ada di response (biasanya 1-2 id)
        // via GET /product-sizes/{id} (1 req per id, paralel). Untuk Optimasi single-spec = 1 req.
        let uniqueIds = Set(resp.layouts.flatMap { $0.items.map { $0.productSizeId } })
        var nameMap: [UUID: (String, String)] = [:] // productSizeId -> (productName, sizeLabel)
        if !uniqueIds.isEmpty {
            await withTaskGroup(of: (UUID, ProductSizeDetail?).self) { group in
                for id in uniqueIds {
                    group.addTask { (id, try? await self.getProductSizeById(id: id)) }
                }
                for await (id, detail) in group {
                    if let d = detail { nameMap[id] = (d.productName, d.sizeLabel) }
                }
            }
        }
        return resp.layouts.map { raw in
            let items = raw.items.map { item in
                let name = nameMap[item.productSizeId]?.0 ?? "Produk"
                let label = nameMap[item.productSizeId]?.1 ?? "-"
                return OptimizerLayoutItem(
                    id: UUID(),
                    productSizeId: item.productSizeId,
                    productName: name,
                    sizeLabel: label,
                    patternSpecId: item.patternSpecId,
                    orientation: item.orientation,
                    qtySuggested: item.qtySuggested,
                    fabricLengthUsedCm: item.fabricLengthUsedCm,
                    costPerPiece: item.costPerPiece
                )
            }
            return OptimizerLayout(
                id: UUID(),
                strategy: raw.strategy,
                wastePct: raw.wastePct,
                items: items,
                totalQty: items.reduce(0) { $0 + $1.qtySuggested },
                estimatedProfit: nil
            )
        }
    }

    func createLayout(_ req: CreateLayoutRequest) async throws -> CuttingLayout {
        if useMock { return try await MockAPIService.shared.createLayout(req) }
        // Backend returns only {"cutting_layout_id": "..."}, not a full CuttingLayout object.
        // Only the id is used downstream (to create a production batch), so we stub the rest.
        let resp: BackendCreateLayoutResponse = try await post(path: "/cutting-optimizer/layouts", body: req)
        return CuttingLayout(
            id: resp.cuttingLayoutId,
            materialPurchaseId: req.materialPurchaseId,
            materialName: "",
            strategy: req.strategy,
            status: "suggested",
            wastePct: nil,
            totalFabricCost: 0,
            createdAt: Date(),
            items: []
        )
    }

    func discardLayout(id: UUID) async throws {
        if useMock { return try await MockAPIService.shared.discardLayout(id: id) }
        try await postNoBodyVoid(path: "/cutting-optimizer/layouts/\(id)/discard")
    }

    // MARK: - Production

    func createProductionBatch(cuttingLayoutIds: [UUID] = []) async throws -> ProductionBatch {
        if useMock { return try await MockAPIService.shared.createProductionBatch(cuttingLayoutIds: cuttingLayoutIds) }
        let raw: BackendProductionBatch = try await post(path: "/production-batches", body: CreateProductionBatchRequest(cuttingLayoutIds: cuttingLayoutIds))
        return try await enrichProductionBatches([raw])[0]
    }

    func updateBatchItem(batchId: UUID, itemId: UUID, qtyActual: Int) async throws -> ProductionBatchItem {
        if useMock { return try await MockAPIService.shared.updateBatchItem(batchId: batchId, itemId: itemId, qtyActual: qtyActual) }
        let raw: BackendProductionBatchItem = try await patch(path: "/production-batches/\(batchId)/items/\(itemId)", body: UpdateBatchItemRequest(qtyActual: qtyActual))
        // Sebelumnya fetchSizeToProductMap (70 req) untuk 1 id — bikin edit qty di Produksi lambat.
        // Sekarang 1 GET /product-sizes/{id} saja.
        var name: String?; var label: String?; var hpp: HPPBreakdown?
        if let pid = raw.productSizeId, let detail = try? await getProductSizeById(id: pid) {
            name = detail.productName; label = detail.sizeLabel; hpp = detail.latestHppBreakdown
        }
        let hppFabricRaw = raw.hppFabric ?? 0
        let effectiveHppFabric = hppFabricRaw > 0 ? hppFabricRaw : (raw.fabricCostPerPiece ?? 0)
        return ProductionBatchItem(
            id: raw.id,
            productionBatchId: batchId,
            productSizeId: raw.productSizeId,
            productName: name ?? "Produk",
            sizeLabel: label ?? "-",
            patternSpecId: raw.patternSpecId,
            qtyActual: raw.qtyActual,
            qtySuggested: raw.qtySuggested,
            hppFabric: effectiveHppFabric,
            hppPooledMaterial: raw.hppPooledMaterial ?? 0,
            hppHardware: raw.hppHardware ?? 0,
            hppLabor: raw.hppLabor ?? 0,
            hppOverhead: raw.hppOverhead ?? 0,
            hppTotal: raw.hppTotal ?? 0,
            latestHppBreakdown: hpp
        )
    }

    func confirmBatch(id: UUID) async throws {
        if useMock { return try await MockAPIService.shared.confirmBatch(id: id) }
        try await postNoBodyVoid(path: "/production-batches/\(id)/confirm")
    }

    func getProductionBatch(id: UUID) async throws -> ProductionBatch {
        if useMock { return try await MockAPIService.shared.getProductionBatch(id: id) }
        let raw: BackendProductionBatch = try await get(path: "/production-batches/\(id)")
        return try await enrichProductionBatches([raw])[0]
    }

    func getProductionBatches(status: String? = nil) async throws -> [ProductionBatch] {
        if useMock { return try await MockAPIService.shared.getProductionBatches(status: status) }
        let q = status.map { "?status=\($0)" } ?? ""
        let raw: [BackendProductionBatch] = try await get(path: "/production-batches\(q)")
        return try await enrichProductionBatches(raw)
    }

    // Maps raw backend batch items to enriched ProductionBatch objects with product/size names.
    // Sebelumnya fetchSizeToProductMap (70 req) untuk tiap create/get batch → "Gunakan Layout Ini" 08.32→08.33 (60s)
    // Sekarang hanya fetch ProductSize yang ada di batch (biasanya 1) via GET /product-sizes/{id} paralel.
    private func enrichProductionBatches(_ raw: [BackendProductionBatch]) async throws -> [ProductionBatch] {
        guard !raw.isEmpty else { return [] }
        let ids = Set(raw.flatMap { $0.items.compactMap { $0.productSizeId } })
        var nameMap: [UUID: (String, String, HPPBreakdown?)] = [:]
        if !ids.isEmpty {
            await withTaskGroup(of: (UUID, ProductSizeDetail?).self) { group in
                for id in ids { group.addTask { (id, try? await self.getProductSizeById(id: id)) } }
                for await (id, detail) in group {
                    if let d = detail { nameMap[id] = (d.productName, d.sizeLabel, d.latestHppBreakdown) }
                }
            }
        }
        return raw.map { batch in
            let items = batch.items.map { item in
                let entry = item.productSizeId.flatMap { nameMap[$0] }
                // hpp_* fields are 0 in draft — use fabric_cost_per_piece as hppFabric estimate
                let hppFabricRaw = item.hppFabric ?? 0
                let fabricCost   = item.fabricCostPerPiece ?? 0
                let effectiveHppFabric = hppFabricRaw > 0 ? hppFabricRaw : fabricCost
                return ProductionBatchItem(
                    id: item.id,
                    productionBatchId: batch.id,
                    productSizeId: item.productSizeId,
                    productName: entry?.0 ?? "Produk",
                    sizeLabel: entry?.1 ?? "-",
                    patternSpecId: item.patternSpecId,
                    qtyActual: item.qtyActual,
                    qtySuggested: item.qtySuggested,
                    hppFabric: effectiveHppFabric,
                    hppPooledMaterial: item.hppPooledMaterial ?? 0,
                    hppHardware: item.hppHardware ?? 0,
                    hppLabor: item.hppLabor ?? 0,
                    hppOverhead: item.hppOverhead ?? 0,
                    hppTotal: item.hppTotal ?? 0,
                    latestHppBreakdown: entry?.2
                )
            }
            return ProductionBatch(
                id: batch.id,
                cuttingLayoutIds: batch.cuttingLayoutIds,
                cuttingLayoutStrategy: batch.cuttingLayoutStrategy,
                materialName: batch.materialName,
                producedAt: batch.producedAt,
                status: batch.status,
                notes: batch.notes,
                items: items
            )
        }
    }

    func deleteProductionBatch(id: UUID) async throws {
        if useMock { return try await MockAPIService.shared.deleteProductionBatch(id: id) }
        try await delete(path: "/production-batches/\(id)")
    }

    // MARK: - Sales

    func getSalesOrders(from: Date? = nil, to: Date? = nil) async throws -> [SalesOrder] {
        if useMock { return try await MockAPIService.shared.getSalesOrders() }
        var path = "/sales-orders"
        if let from = from, let to = to {
            path += "?from=\(dateFmt.string(from: from))&to=\(dateFmt.string(from: to))"
        }
        return try await get(path: path)
    }

    func getSalesOrder(id: UUID) async throws -> SalesOrder {
        if useMock { return try await MockAPIService.shared.getSalesOrder(id: id) }
        return try await get(path: "/sales-orders/\(id)")
    }

    func createSalesOrder(_ req: CreateSalesOrderRequest) async throws -> SalesOrder {
        if useMock { return try await MockAPIService.shared.createSalesOrder(req) }
        return try await post(path: "/sales-orders", body: req)
    }

    func markSalesOrderPaid(id: UUID) async throws -> SalesOrder {
        if useMock { return try await MockAPIService.shared.markSalesOrderPaid(id: id) }
        struct StatusBody: Codable { let status: String }
        return try await patch(path: "/sales-orders/\(id)", body: StatusBody(status: "paid"))
    }

    func cancelSalesOrder(id: UUID, reason: String? = nil) async throws -> SalesOrder {
        if useMock { return try await MockAPIService.shared.cancelSalesOrder(id: id, reason: reason) }
        return try await post(path: "/sales-orders/\(id)/cancel", body: CancelSalesOrderRequest(reason: reason))
    }

    func updateSalesOrder(id: UUID, customerName: String?, paymentMethod: String) async throws -> SalesOrder {
        if useMock { return try await MockAPIService.shared.updateSalesOrder(id: id, customerName: customerName, paymentMethod: paymentMethod) }
        struct Body: Codable {
            let customerName: String?
            let paymentMethod: String
            enum CodingKeys: String, CodingKey {
                case customerName = "customer_name"
                case paymentMethod = "payment_method"
            }
        }
        return try await patch(path: "/sales-orders/\(id)", body: Body(customerName: customerName, paymentMethod: paymentMethod))
    }

    func deleteSalesOrder(id: UUID) async throws {
        if useMock { return try await MockAPIService.shared.deleteSalesOrder(id: id) }
        try await delete(path: "/sales-orders/\(id)")
    }

    // MARK: - Reports

    func getDashboard() async throws -> DashboardSummary {
        if useMock { return try await MockAPIService.shared.getDashboard() }
        return try await get(path: "/reports/dashboard")
    }

    func getSalesReport(from: Date, to: Date, groupBy: String = "day") async throws -> SalesReport {
        if useMock { return try await MockAPIService.shared.getSalesReport(from: from, to: to, groupBy: groupBy) }
        let q = "?from=\(dateFmt.string(from: from))&to=\(dateFmt.string(from: to))&group_by=\(groupBy)"
        return try await get(path: "/reports/sales\(q)")
    }

    func getSalesByProduct(from: Date, to: Date) async throws -> [SalesByProductItem] {
        if useMock { return try await MockAPIService.shared.getSalesByProduct(from: from, to: to) }
        let q = "?from=\(dateFmt.string(from: from))&to=\(dateFmt.string(from: to))"
        return try await get(path: "/reports/sales-by-product\(q)")
    }

    func getMarginRanking() async throws -> [MarginRankingItem] {
        if useMock { return try await MockAPIService.shared.getMarginRanking() }
        return try await get(path: "/reports/margin-ranking?sort=margin_pct")
    }

    func getStockCard(productSizeId: UUID) async throws -> StockCard {
        if useMock { return try await MockAPIService.shared.getStockCard(productSizeId: productSizeId) }
        return try await get(path: "/reports/stock-card/\(productSizeId)")
    }

    func getWasteByMaterial(from: Date, to: Date) async throws -> [WasteByMaterial] {
        if useMock { return try await MockAPIService.shared.getWasteByMaterial(from: from, to: to) }
        let q = "?from=\(dateFmt.string(from: from))&to=\(dateFmt.string(from: to))"
        return try await get(path: "/reports/waste-by-material\(q)")
    }

    func getLowStock() async throws -> [LowStockAlert] {
        if useMock { return try await MockAPIService.shared.getLowStock() }
        return try await get(path: "/reports/low-stock")
    }

    // MARK: - Settings

    func getSettings() async throws -> [SettingItem] {
        if useMock { return try await MockAPIService.shared.getSettings() }
        return try await get(path: "/settings")
    }

    func patchSetting(key: String, value: Double) async throws -> SettingItem {
        if useMock { return try await MockAPIService.shared.patchSetting(key: key, value: value) }
        return try await patch(path: "/settings", body: PatchSettingRequest(key: key, value: value))
    }

    func getGenericSettings() async throws -> [GenericSetting] {
        if useMock { return try await MockAPIService.shared.getGenericSettings() }
        return try await get(path: "/settings/generic") // Assuming a new endpoint for generic settings
    }

    func updateGenericSetting(key: String, value: String) async throws -> GenericSetting {
        if useMock { return try await MockAPIService.shared.updateGenericSetting(key: key, value: value) }
        return try await patch(path: "/settings/generic", body: UpdateSettingRequest(key: key, value: value)) // Assuming a new endpoint for generic settings
    }
}
