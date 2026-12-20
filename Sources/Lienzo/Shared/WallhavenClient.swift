import Foundation

enum WallhavenError: LocalizedError {
    case rateLimited
    case unauthorized
    case http(Int)

    var errorDescription: String? {
        switch self {
        case .rateLimited: return "Wallhaven limita a 45 peticiones por minuto. Espera un momento e inténtalo de nuevo."
        case .unauthorized: return "La API key de Wallhaven no es válida. Revísala en Ajustes."
        case .http(let code): return "Wallhaven respondió con un error (\(code))."
        }
    }
}

enum WallhavenClient {
    private static let base = URL(string: "https://wallhaven.cc/api/v1/")!

    static func search(_ q: WallhavenQuery, page: Int, seed: String?, apiKey: String?) async throws -> WallhavenResponse {
        var components = URLComponents(url: base.appendingPathComponent("search"), resolvingAgainstBaseURL: false)!
        var items: [URLQueryItem] = [
            URLQueryItem(name: "categories", value: q.categoriesParam),
            URLQueryItem(name: "purity", value: q.purityParam),
            URLQueryItem(name: "sorting", value: q.sorting.rawValue),
            URLQueryItem(name: "order", value: "desc"),
            URLQueryItem(name: "page", value: String(page)),
        ]
        let text = q.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { items.append(URLQueryItem(name: "q", value: text)) }
        if q.sorting == .toplist { items.append(URLQueryItem(name: "topRange", value: q.topRange.rawValue)) }
        if let custom = q.minResolutionOverride {
            items.append(URLQueryItem(name: "atleast", value: custom))
        } else if q.minResolution != .any {
            items.append(URLQueryItem(name: "atleast", value: q.minResolution.rawValue))
        }
        if q.ratio != .any { items.append(URLQueryItem(name: "ratios", value: q.ratio.rawValue)) }
        if q.sorting == .random, let seed { items.append(URLQueryItem(name: "seed", value: seed)) }
        components.queryItems = items

        var request = URLRequest(url: components.url!)
        request.setValue("Lienzo/1.0", forHTTPHeaderField: "User-Agent")
        if let apiKey, !apiKey.isEmpty { request.setValue(apiKey, forHTTPHeaderField: "X-API-Key") }

        let (data, response) = try await URLSession.shared.data(for: request)
        try check(response)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(WallhavenResponse.self, from: data)
    }

    /// Descarga la imagen a tamaño completo a un archivo temporal.
    static func download(_ item: WallhavenItem) async throws -> URL {
        guard let url = URL(string: item.path) else { throw WallhavenError.http(0) }
        var request = URLRequest(url: url)
        request.setValue("Lienzo/1.0", forHTTPHeaderField: "User-Agent")
        let (tmp, response) = try await URLSession.shared.download(for: request)
        try check(response)
        return tmp
    }

    private static func check(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { return }
        switch http.statusCode {
        case 200..<300: return
        case 401: throw WallhavenError.unauthorized
        case 429: throw WallhavenError.rateLimited
        default: throw WallhavenError.http(http.statusCode)
        }
    }
}
