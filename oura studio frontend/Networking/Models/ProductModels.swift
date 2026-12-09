import Foundation

struct PaginatedResponse<T: Codable>: Codable {
    let data: [T]
    let totalItems: Int
    let totalPages: Int
    let currentPage: Int
    let nextPage: Int?
    let prevPage: Int?

    enum CodingKeys: String, CodingKey {
        case data
        case totalItems = "total_items"
        case totalPages = "total_pages"
        case currentPage = "current_page"
        case nextPage = "next_page"
        case prevPage = "prev_page"
    }
}

struct Product: Codable, Identifiable, Hashable {
    let id: UUID
    let sku: String
    let name: String
    let isArchived: Bool
    let createdAt: Date
    let category: String?
    // v3.66: gallery cover from GET /products (nil = no photo yet / old payload).
    // MUST be `var`: Swift skips `let ... = nil` in synthesized Decodable
    // (always decodes to nil), which silently killed every list cover.
    // `var ... = nil` decodes correctly in all 3 cases (present/null/missing).
    var coverImageURL: String? = nil
    // v3.96: bundling flag + biaya pengemasan per paket.
    var isBundle: Bool = false
    var packagingCost: Double = 0

    enum CodingKeys: String, CodingKey {
        case id, sku, name
        case isArchived = "is_archived"
        case createdAt = "created_at"
        case category
        case coverImageURL = "cover_image_url"
        case isBundle = "is_bundle"
        case packagingCost = "packaging_cost"
    }
}

// v3.81: Statistik ringkasan produk (dari GET /products/stats), terpisah dari
// pagination list agar tampil instan tanpa menunggu semua halaman dimuat.
struct ProductStats: Codable {
    let totalProduk: Int
    let totalVarian: Int
    let totalStok: Int
    let stokKosong: Int
    let nilaiModal: Double
    let potensiOmset: Double

    enum CodingKeys: String, CodingKey {
        case totalProduk = "total_produk"
        case totalVarian = "total_varian"
        case totalStok = "total_stok"
        case stokKosong = "stok_kosong"
        case nilaiModal = "nilai_modal"
        case potensiOmset = "potensi_omset"
    }
}

struct ProductSize: Codable, Identifiable, Hashable {
    let id: UUID
    let productId: UUID
    let sizeLabel: String
    let reorderMinQty: Double?
    let isArchived: Bool

    enum CodingKeys: String, CodingKey {
        case id
        case productId = "product_id"
        case sizeLabel = "size_label"
        case reorderMinQty = "reorder_min_qty"
        case isArchived = "is_archived"
    }
}

struct ProductSizeImage: Codable, Identifiable, Hashable {
    let id: UUID
    let productSizeId: UUID
    let imageUrl: String
    // v3.62: single Shopee representative per size (exclusive). Optional so old
    // cached payloads without the key still decode.
    let isShopeeSelected: Bool?
    let createdAt: Date

    // Explicit init: Swift doesn't synthesize memberwise params for defaulted
    // properties, so old 4-arg call sites + new 5-arg sites both need this.
    init(id: UUID, productSizeId: UUID, imageUrl: String,
         isShopeeSelected: Bool? = nil, createdAt: Date) {
        self.id = id
        self.productSizeId = productSizeId
        self.imageUrl = imageUrl
        self.isShopeeSelected = isShopeeSelected
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case id
        case productSizeId = "product_size_id"
        case imageUrl      = "image_url"
        case isShopeeSelected = "is_shopee_selected"
        case createdAt     = "created_at"
    }
}

// v3.62: product-level gallery (sort_order 0 == cover, max 9).
struct ProductImage: Codable, Identifiable, Hashable {
    let id: UUID
    let productId: UUID
    let imageUrl: String
    let sortOrder: Int
    let isCover: Bool
    let createdAt: Date

    enum CodingKeys: String, CodingKey {
        case id
        case productId = "product_id"
        case imageUrl  = "image_url"
        case sortOrder = "sort_order"
        case isCover   = "is_cover"
        case createdAt = "created_at"
    }
}

// v3.62: Shopee payload for AI agent (GET /products/{sku}/shopee-payload).
struct ShopeeModel: Codable, Hashable {
    let name: String
    let price: Double
    let stock: Int
    let imageUrl: String?

    enum CodingKeys: String, CodingKey {
        case name, price, stock
        case imageUrl = "image_url"
    }
}

struct ShopeePayload: Codable {
    let images: [String]
    let models: [ShopeeModel]
}

struct SizeImageSelectResponse: Codable {
    let id: UUID
    let productSizeId: UUID
    let imageUrl: String
    let isShopeeSelected: Bool
    let createdAt: Date
    let gallerySynced: Bool
    let galleryReason: String?

    enum CodingKeys: String, CodingKey {
        case id
        case productSizeId = "product_size_id"
        case imageUrl = "image_url"
        case isShopeeSelected = "is_shopee_selected"
        case createdAt = "created_at"
        case gallerySynced = "gallery_synced"
        case galleryReason = "gallery_reason"
    }
}

// Matches the flat list response from GET /products/{sku}/sizes
struct ProductSizeBasic: Codable, Identifiable {
    let id: UUID
    let productId: UUID
    let sizeLabel: String
    let fabricVariantName: String?
    let reorderMinQty: Double?
    let sellingPrice: Double?
    let isArchived: Bool
    let currentStockQty: Int
    let productionStockQty: Int?
    let manualStockQty: Int?
    let latestHppBreakdown: HPPBreakdown?
    let marginPct: Double?
    // v3.19: manual HPP override fields — were missing here, which silently dropped them on every
    // decode of this list/create/patch response shape (see sizeDetailFromBasic in APIService.swift).
    let manualHppFabric: Double?
    let manualHppPooled: Double?
    let manualHppHardware: Double?
    let manualHppLabor: Double?
    let manualHppOverhead: Double?
    let images: [ProductSizeImage]?
    // v3.96: dari produk induk — identifikasi bundling + biaya pengemasan.
    var isBundle: Bool = false
    var packagingCost: Double = 0

    enum CodingKeys: String, CodingKey {
        case id
        case productId           = "product_id"
        case sizeLabel           = "size_label"
        case fabricVariantName   = "fabric_variant_name"
        case reorderMinQty       = "reorder_min_qty"
        case sellingPrice        = "selling_price"
        case isArchived          = "is_archived"
        case currentStockQty     = "current_stock_qty"
        case productionStockQty  = "production_stock_qty"
        case manualStockQty      = "manual_stock_qty"
        case latestHppBreakdown  = "latest_hpp_breakdown"
        case marginPct           = "margin_pct"
        case manualHppFabric     = "manual_hpp_fabric"
        case manualHppPooled     = "manual_hpp_pooled"
        case manualHppHardware   = "manual_hpp_hardware"
        case manualHppLabor      = "manual_hpp_labor"
        case manualHppOverhead   = "manual_hpp_overhead"
        case images
        case isBundle            = "is_bundle"
        case packagingCost       = "packaging_cost"
    }
}

struct HPPLineItem: Codable {
    let name: String
    let cost: Double
}

struct HPPBreakdown: Codable {
    let fabric: Double
    let fabricItems: [HPPLineItem]
    let pooledMaterial: Double
    let hardware: Double
    let hardwareItems: [HPPLineItem]
    let labor: Double
    let overhead: Double
    let total: Double

    enum CodingKeys: String, CodingKey {
        case fabric
        case fabricItems    = "fabric_items"
        case pooledMaterial = "pooled_material"
        case hardware
        case hardwareItems  = "hardware_items"
        case labor, overhead, total
    }

    init(fabric: Double, fabricItems: [HPPLineItem] = [], pooledMaterial: Double,
         hardware: Double, hardwareItems: [HPPLineItem] = [],
         labor: Double, overhead: Double, total: Double) {
        self.fabric = fabric; self.fabricItems = fabricItems
        self.pooledMaterial = pooledMaterial
        self.hardware = hardware; self.hardwareItems = hardwareItems
        self.labor = labor; self.overhead = overhead; self.total = total
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        fabric         = try c.decode(Double.self, forKey: .fabric)
        fabricItems    = (try? c.decodeIfPresent([HPPLineItem].self, forKey: .fabricItems)) ?? []
        pooledMaterial = try c.decode(Double.self, forKey: .pooledMaterial)
        hardware       = try c.decode(Double.self, forKey: .hardware)
        hardwareItems  = (try? c.decodeIfPresent([HPPLineItem].self, forKey: .hardwareItems)) ?? []
        labor          = try c.decode(Double.self, forKey: .labor)
        overhead       = try c.decode(Double.self, forKey: .overhead)
        total          = try c.decode(Double.self, forKey: .total)
    }
}

struct ProductSizeDetail: Codable, Identifiable {
    let id: UUID
    let productId: UUID
    let productSku: String
    let productName: String
    var productCategory: String? = nil
    let sizeLabel: String
    let fabricVariantName: String?
    let reorderMinQty: Double?
    let isArchived: Bool
    let currentStockQty: Int
    // Stock breakdown by source — production = from confirmBatch; manual = from adjustStock
    let productionStockQty: Int
    let manualStockQty: Int
    let latestHppBreakdown: HPPBreakdown?
    let sellingPrice: Double?
    let marginPct: Double?
    // Manual HPP fields — filled when product bypasses batch production flow
    var manualHppFabric: Double? = nil
    var manualHppPooled: Double? = nil
    var manualHppHardware: Double? = nil
    var manualHppLabor: Double? = nil
    var manualHppOverhead: Double? = nil
    var images: [ProductSizeImage]? = nil
    // v3.96: dari produk induk — identifikasi bundling + biaya pengemasan.
    var isBundle: Bool = false
    var packagingCost: Double = 0

    enum CodingKeys: String, CodingKey {
        case id
        case productId = "product_id"
        case productSku = "product_sku"
        case productName = "product_name"
        case productCategory = "product_category"
        case sizeLabel = "size_label"
        case fabricVariantName = "fabric_variant_name"
        case reorderMinQty = "reorder_min_qty"
        case isArchived = "is_archived"
        case currentStockQty = "current_stock_qty"
        case productionStockQty = "production_stock_qty"
        case manualStockQty = "manual_stock_qty"
        case latestHppBreakdown = "latest_hpp_breakdown"
        case sellingPrice = "selling_price"
        case marginPct = "margin_pct"
        case manualHppFabric   = "manual_hpp_fabric"
        case manualHppPooled   = "manual_hpp_pooled"
        case manualHppHardware = "manual_hpp_hardware"
        case manualHppLabor    = "manual_hpp_labor"
        case manualHppOverhead = "manual_hpp_overhead"
        case images
        case isBundle            = "is_bundle"
        case packagingCost       = "packaging_cost"
    }

    var displayLabel: String {
        guard let fabric = fabricVariantName else { return sizeLabel }
        return "\(sizeLabel) · \(fabric)"
    }

    var isLowStock: Bool {
        guard let min = reorderMinQty else { return false }
        return Double(currentStockQty) < min
    }

    var markupPct: Double? {
        guard let margin = marginPct else { return nil }
        guard margin < 1.0 else { return nil }
        return margin / (1 - margin)
    }

    var manualHppBreakdown: HPPBreakdown? {
        let total = (manualHppFabric ?? 0) + (manualHppPooled ?? 0)
                  + (manualHppHardware ?? 0) + (manualHppLabor ?? 0) + (manualHppOverhead ?? 0)
        guard total > 0 else { return nil }
        return HPPBreakdown(fabric: manualHppFabric ?? 0,
                            pooledMaterial: manualHppPooled ?? 0,
                            hardware: manualHppHardware ?? 0,
                            labor: manualHppLabor ?? 0,
                            overhead: manualHppOverhead ?? 0,
                            total: total)
    }

    // Batch HPP first, manual HPP as fallback
    var effectiveHppBreakdown: HPPBreakdown? {
        latestHppBreakdown ?? manualHppBreakdown
    }
}

// MARK: - v3.73 Scrunchie default selling price

/// Hardcoded default selling price per size label for newly created scrunchie variants.
/// Used to pre-fill the "Harga Jual" field on edit when the variant has no price yet,
/// so the owner does not retype the same nominal for every scrunchie size.
enum ScrunchieDefaultPrice {
    static let bySize: [String: Double] = [
        "XS": 10000,
        "S": 12000,
        "M": 15000,
        "L": 18000,
        "XL": 23000,
        "XXL": 30000
    ]

    /// Case-insensitive, whitespace-trimmed lookup. Returns nil for unknown/custom sizes.
    static func defaultPrice(forSizeLabel label: String) -> Double? {
        bySize[label.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()]
    }
}

// MARK: - v3.69 Slim scan DTOs

/// Ringan untuk preload katalog + batch revalidation: tanpa HPP breakdown,
/// margin, manual-HPP, dan images. Breakdown stok (produksi/manual) tetap
/// dibawa agar total yang di-patch tidak bertentangan dengan rinciannya.
struct ProductSizeSlim: Codable, Identifiable {
    let id: UUID
    let productId: UUID?  // v3.75
    let productSku: String
    let productName: String
    let sizeLabel: String
    let fabricVariantName: String?
    let currentStockQty: Int
    let productionStockQty: Int
    let manualStockQty: Int
    let sellingPrice: Double?
    let isArchived: Bool

    enum CodingKeys: String, CodingKey {
        case id
        case productId = "product_id"
        case productSku = "product_sku"
        case productName = "product_name"
        case sizeLabel = "size_label"
        case fabricVariantName = "fabric_variant_name"
        case currentStockQty = "current_stock_qty"
        case productionStockQty = "production_stock_qty"
        case manualStockQty = "manual_stock_qty"
        case sellingPrice = "selling_price"
        case isArchived = "is_archived"
    }

    init(detail d: ProductSizeDetail) {
        id = d.id
        productId = d.productId
        productSku = d.productSku
        productName = d.productName
        sizeLabel = d.sizeLabel
        fabricVariantName = d.fabricVariantName
        currentStockQty = d.currentStockQty
        productionStockQty = d.productionStockQty
        manualStockQty = d.manualStockQty
        sellingPrice = d.sellingPrice
        isArchived = d.isArchived
    }

    var displayLabel: String {
        guard let fabric = fabricVariantName else { return sizeLabel }
        return "\(sizeLabel) · \(fabric)"
    }
}

struct ScanResolveResponse: Codable {
    let items: [ProductSizeSlim]
    let missingIds: [UUID]

    enum CodingKeys: String, CodingKey {
        case items
        case missingIds = "missing_ids"
    }
}

extension ProductSizeDetail {
    // v3.75: init dari slim + productId
    init(slim: ProductSizeSlim, productId: UUID) {
        self.id = slim.id
        self.productId = productId
        self.productSku = slim.productSku
        self.productName = slim.productName
        self.productCategory = nil
        self.sizeLabel = slim.sizeLabel
        self.fabricVariantName = slim.fabricVariantName
        self.reorderMinQty = nil
        self.isArchived = slim.isArchived
        self.currentStockQty = slim.currentStockQty
        self.productionStockQty = slim.productionStockQty
        self.manualStockQty = slim.manualStockQty
        self.latestHppBreakdown = nil
        self.sellingPrice = slim.sellingPrice
        self.marginPct = nil
        self.manualHppFabric = nil
        self.manualHppPooled = nil
        self.manualHppHardware = nil
        self.manualHppLabor = nil
        self.manualHppOverhead = nil
        self.images = nil
        self.isBundle = false
        self.packagingCost = 0
    }

    /// Terapkan field slim ke entri full cache. HPP/images/manual dipertahankan.
    /// Margin dihitung ulang hanya bila harga berubah dan HPP efektif diketahui.
    func patched(with s: ProductSizeSlim) -> ProductSizeDetail {
        let priceChanged = (sellingPrice ?? -1) != (s.sellingPrice ?? -1)
        var margin = marginPct
        if priceChanged {
            if let p = s.sellingPrice, p > 0,
               let h = (latestHppBreakdown ?? manualHppBreakdown)?.total {
                margin = (p - h) / p
            } else {
                margin = nil
            }
        }
        return ProductSizeDetail(
            id: s.id, productId: s.productId ?? productId,
            productSku: s.productSku, productName: s.productName,
            productCategory: productCategory,
            sizeLabel: s.sizeLabel, fabricVariantName: s.fabricVariantName,
            reorderMinQty: reorderMinQty, isArchived: s.isArchived,
            currentStockQty: s.currentStockQty,
            productionStockQty: s.productionStockQty,
            manualStockQty: s.manualStockQty,
            latestHppBreakdown: latestHppBreakdown,
            sellingPrice: s.sellingPrice, marginPct: margin,
            manualHppFabric: manualHppFabric, manualHppPooled: manualHppPooled,
            manualHppHardware: manualHppHardware, manualHppLabor: manualHppLabor,
            manualHppOverhead: manualHppOverhead, images: images,
            isBundle: isBundle, packagingCost: packagingCost
        )
    }

    /// Salinan dengan harga jual lain (prefill harga embedded label `oura2:`).
    func withSellingPrice(_ price: Double?) -> ProductSizeDetail {
        var margin = marginPct
        if (sellingPrice ?? -1) != (price ?? -1) {
            if let p = price, p > 0,
               let h = (latestHppBreakdown ?? manualHppBreakdown)?.total {
                margin = (p - h) / p
            } else {
                margin = nil
            }
        }
        return ProductSizeDetail(
            id: id, productId: productId,
            productSku: productSku, productName: productName,
            productCategory: productCategory,
            sizeLabel: sizeLabel, fabricVariantName: fabricVariantName,
            reorderMinQty: reorderMinQty, isArchived: isArchived,
            currentStockQty: currentStockQty,
            productionStockQty: productionStockQty,
            manualStockQty: manualStockQty,
            latestHppBreakdown: latestHppBreakdown,
            sellingPrice: price, marginPct: margin,
            manualHppFabric: manualHppFabric, manualHppPooled: manualHppPooled,
            manualHppHardware: manualHppHardware, manualHppLabor: manualHppLabor,
            manualHppOverhead: manualHppOverhead, images: images,
            isBundle: isBundle, packagingCost: packagingCost
        )
    }
}

struct PriceAdvisorRequest: Codable {
    let targetMarginPct: Double
    let marketplaceFeePct: Double?
    let promoAllocationPct: Double?

    enum CodingKeys: String, CodingKey {
        case targetMarginPct = "target_margin_pct"
        case marketplaceFeePct = "marketplace_fee_pct"
        case promoAllocationPct = "promo_allocation_pct"
    }
}

struct PriceAdvisorResponse: Codable {
    let suggestedPrice: Double
    let resultingMarginPct: Double
    let resultingMarkupPct: Double

    enum CodingKeys: String, CodingKey {
        case suggestedPrice = "suggested_price"
        case resultingMarginPct = "resulting_margin_pct"
        case resultingMarkupPct = "resulting_markup_pct"
    }
}

struct PatchProductSizeRequest: Codable {
    let sellingPrice: Double?
    let reorderMinQty: Double?
    let isArchived: Bool?
    let manualHppFabric: Double?
    let manualHppPooled: Double?
    let manualHppHardware: Double?
    let manualHppLabor: Double?
    let manualHppOverhead: Double?
    let adjustStockBy: Int?
    let adjustStockReason: String?
    let adjustStockNote: String?

    init(sellingPrice: Double? = nil, reorderMinQty: Double? = nil, isArchived: Bool? = nil,
         manualHppFabric: Double? = nil, manualHppPooled: Double? = nil,
         manualHppHardware: Double? = nil, manualHppLabor: Double? = nil,
         manualHppOverhead: Double? = nil,
         adjustStockBy: Int? = nil, adjustStockReason: String? = nil, adjustStockNote: String? = nil) {
        self.sellingPrice = sellingPrice
        self.reorderMinQty = reorderMinQty
        self.isArchived = isArchived
        self.manualHppFabric   = manualHppFabric
        self.manualHppPooled   = manualHppPooled
        self.manualHppHardware = manualHppHardware
        self.manualHppLabor    = manualHppLabor
        self.manualHppOverhead = manualHppOverhead
        self.adjustStockBy     = adjustStockBy
        self.adjustStockReason = adjustStockReason
        self.adjustStockNote   = adjustStockNote
    }

    enum CodingKeys: String, CodingKey {
        case sellingPrice      = "selling_price"
        case reorderMinQty     = "reorder_min_qty"
        case isArchived        = "is_archived"
        case manualHppFabric   = "manual_hpp_fabric"
        case manualHppPooled   = "manual_hpp_pooled"
        case manualHppHardware = "manual_hpp_hardware"
        case manualHppLabor    = "manual_hpp_labor"
        case manualHppOverhead = "manual_hpp_overhead"
        case adjustStockBy     = "adjust_stock_by"
        case adjustStockReason = "adjust_stock_reason"
        case adjustStockNote   = "adjust_stock_note"
    }
}

struct CreateProductRequest: Codable {
    let name: String
    let sku: String?
    let category: String?
}

struct PatchProductRequest: Codable {
    let name: String
    let category: String?
}

// Used for soft-archiving a product — backend requires name alongside is_archived
struct ArchiveProductRequest: Encodable {
    let name: String
    let isArchived: Bool

    enum CodingKeys: String, CodingKey {
        case name
        case isArchived = "is_archived"
    }
}

struct CreateProductSizeRequest: Codable {
    let sizeLabel: String
    let fabricVariantName: String?
    let reorderMinQty: Double?

    enum CodingKeys: String, CodingKey {
        case sizeLabel = "size_label"
        case fabricVariantName = "fabric_variant_name"
        case reorderMinQty = "reorder_min_qty"
    }
}

struct StockAdjustmentRequest: Codable {
    let productSizeId: UUID
    let changeQty: Int
    let reason: String
    let note: String?

    enum CodingKeys: String, CodingKey {
        case productSizeId = "product_size_id"
        case changeQty = "change_qty"
        case reason
        case note
    }
}

struct StockAdjustmentLedgerEntry: Codable {
    let id: UUID
    let productSizeId: UUID
    let changeQty: Int
    let reason: String
    let createdAt: Date

    enum CodingKeys: String, CodingKey {
        case id
        case productSizeId = "product_size_id"
        case changeQty = "change_qty"
        case reason
        case createdAt = "created_at"
    }
}

// v3.96: anggota paket bundling (dari GET /products/{sku}/bundle).
struct ProductBundleItem: Codable, Identifiable, Hashable {
    let bundleItemId: UUID
    var id: UUID { bundleItemId }
    let productSizeId: UUID
    var productName: String = ""
    var productCategory: String? = nil
    var sellingPrice: Double? = nil
    let sizeLabel: String
    let fabricVariantName: String?
    var qtyPerPack: Int
    let currentStockQty: Int

    enum CodingKeys: String, CodingKey {
        case bundleItemId = "bundle_item_id"
        case productSizeId = "product_size_id"
        case productName = "product_name"
        case productCategory = "product_category"
        case sellingPrice = "selling_price"
        case sizeLabel = "size_label"
        case fabricVariantName = "fabric_variant_name"
        case qtyPerPack = "qty_per_pack"
        case currentStockQty = "current_stock_qty"
    }
}

// v3.96: body request tambah anggota bundling.
struct BundleItemCreateRequest: Codable {
    let productSizeId: UUID
    let qtyPerPack: Int?

    enum CodingKeys: String, CodingKey {
        case productSizeId = "product_size_id"
        case qtyPerPack = "qty_per_pack"
    }
}

// v3.96: body request PATCH produk -> bundling flag + biaya pengemasan.
struct PatchProductBundleRequest: Codable {
    let name: String
    let category: String?
    let isBundle: Bool?
    let packagingCost: Double?

    enum CodingKeys: String, CodingKey {
        case name
        case category
        case isBundle = "is_bundle"
        case packagingCost = "packaging_cost"
    }
}

// v3.96: response GET /products/{sku}/bundle.
struct BundleOut: Codable {
    let productId: UUID
    let sku: String
    let name: String
    let packagingCost: Double
    let isBundle: Bool
    let items: [ProductBundleItem]

    enum CodingKeys: String, CodingKey {
        case productId = "product_id"
        case sku
        case name
        case packagingCost = "packaging_cost"
        case isBundle = "is_bundle"
        case items
    }
}
