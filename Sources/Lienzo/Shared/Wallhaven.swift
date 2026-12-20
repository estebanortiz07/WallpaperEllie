import Foundation

/// Parámetros de búsqueda de la API pública de Wallhaven (https://wallhaven.cc/help/api).
struct WallhavenQuery: Equatable {
    enum Sorting: String, CaseIterable, Identifiable {
        case toplist, favorites, views, dateAdded = "date_added", random, relevance
        var id: String { rawValue }
        var title: String {
            switch self {
            case .toplist: return "Top"
            case .favorites: return "Más favoritos"
            case .views: return "Más vistos"
            case .dateAdded: return "Recientes"
            case .random: return "Aleatorio"
            case .relevance: return "Relevancia"
            }
        }
    }

    enum TopRange: String, CaseIterable, Identifiable {
        case day = "1d", threeDays = "3d", week = "1w", month = "1M", threeMonths = "3M", sixMonths = "6M", year = "1y"
        var id: String { rawValue }
        var title: String {
            switch self {
            case .day: return "Último día"
            case .threeDays: return "Últimos 3 días"
            case .week: return "Última semana"
            case .month: return "Último mes"
            case .threeMonths: return "Últimos 3 meses"
            case .sixMonths: return "Últimos 6 meses"
            case .year: return "Último año"
            }
        }
    }

    enum MinResolution: String, CaseIterable, Identifiable {
        case any = "", fullHD = "1920x1080", qhd = "2560x1440", retina = "2880x1800", uhd = "3840x2160", fiveK = "5120x2880"
        var id: String { rawValue }
        var title: String {
            switch self {
            case .any: return "Cualquiera"
            case .fullHD: return "≥ 1080p"
            case .qhd: return "≥ 1440p"
            case .retina: return "≥ 2880×1800"
            case .uhd: return "≥ 4K"
            case .fiveK: return "≥ 5K"
            }
        }
    }

    enum Ratio: String, CaseIterable, Identifiable {
        case any = "", landscape = "landscape", r16x9 = "16x9", r16x10 = "16x10", r21x9 = "21x9", portrait = "portrait"
        var id: String { rawValue }
        var title: String {
            switch self {
            case .any: return "Cualquier proporción"
            case .landscape: return "Horizontal"
            case .r16x9: return "16:9"
            case .r16x10: return "16:10 (MacBook)"
            case .r21x9: return "21:9 Ultrawide"
            case .portrait: return "Vertical"
            }
        }
    }

    var text = ""
    var general = true
    var anime = true
    var people = false
    var sketchy = false
    var sorting: Sorting = .toplist
    var topRange: TopRange = .month
    var minResolution: MinResolution = .fullHD
    var ratio: Ratio = .landscape
    /// Resolución mínima libre ("1080x1920"); si existe, reemplaza a `minResolution`.
    /// La usa la app del iPhone, donde se buscan fondos verticales.
    var minResolutionOverride: String?

    var categoriesParam: String {
        let bits = [general, anime, people].map { $0 ? "1" : "0" }.joined()
        return bits == "000" ? "111" : bits
    }

    var purityParam: String { sketchy ? "110" : "100" }
}

struct WallhavenItem: Decodable, Identifiable, Hashable {
    struct Thumbs: Decodable, Hashable {
        let large: String
        let original: String
        let small: String
    }

    let id: String
    let url: String
    let path: String
    let resolution: String
    let dimensionX: Int
    let dimensionY: Int
    let fileType: String?
    let fileSize: Int?
    let category: String?
    let purity: String?
    let favorites: Int?
    let views: Int?
    let colors: [String]?
    let thumbs: Thumbs

    var fileExtension: String {
        let ext = (path as NSString).pathExtension
        return ext.isEmpty ? "jpg" : ext
    }
}

struct WallhavenResponse: Decodable {
    struct Meta: Decodable {
        let currentPage: Int
        let lastPage: Int
        let total: Int
        let seed: String?

        private enum CodingKeys: String, CodingKey { case currentPage, lastPage, total, seed }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            currentPage = Meta.lenientInt(c, .currentPage) ?? 1
            lastPage = Meta.lenientInt(c, .lastPage) ?? 1
            total = Meta.lenientInt(c, .total) ?? 0
            seed = try? c.decodeIfPresent(String.self, forKey: .seed)
        }

        /// Wallhaven a veces devuelve números como texto; aceptamos ambos.
        private static func lenientInt(_ c: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) -> Int? {
            if let v = try? c.decode(Int.self, forKey: key) { return v }
            if let s = try? c.decode(String.self, forKey: key) { return Int(s) }
            return nil
        }
    }

    let data: [WallhavenItem]
    let meta: Meta
}
