import Foundation
import ImageIO

/// Tableros públicos de Pinterest, leídos por su feed RSS (sin API key).
///
/// Cada tablero público tiene un feed en `pinterest.com/usuario/tablero.rss` con sus
/// últimos pins (unos 25). El feed solo trae una miniatura; de ella se deduce la
/// imagen original y se leen sus medidas descargando solo la cabecera del archivo.
enum Pinterest {
    /// Un tablero (`usuario/tablero`) o todos los pins de un perfil (`usuario`).
    struct Board: Codable, Hashable, Identifiable {
        var user: String
        var board: String?

        var id: String { path }
        var path: String { board.map { user + "/" + $0 } ?? user }
        var title: String {
            guard let board else { return "Perfil de " + user }
            return board.replacingOccurrences(of: "-", with: " ") + " · " + user
        }
        /// Un tablero tiene `usuario/tablero.rss`; un perfil, `usuario/feed.rss`.
        var feedURL: URL {
            let feedPath = board.map { user + "/" + $0 } ?? user + "/feed"
            return Self.url(feedPath + ".rss")
        }
        var pageURL: URL { Self.url(path + "/") }

        /// Los nombres pueden llevar acentos u otros caracteres: se codifican antes de armar la URL.
        private static func url(_ path: String) -> URL {
            let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
            return URL(string: "https://www.pinterest.com/" + encoded) ?? URL(string: "https://www.pinterest.com/")!
        }
    }

    enum LinkError: LocalizedError {
        case notPinterest, isPin, unreadable

        var errorDescription: String? {
            switch self {
            case .notPinterest: return "Ese enlace no es de Pinterest."
            case .isPin: return "Ese enlace es de un pin. Copia el enlace del tablero completo."
            case .unreadable: return "No se pudo abrir ese enlace. Comprueba que el tablero sea público."
            }
        }
    }

    // MARK: - Tableros guardados

    private static let defaultsKey = "pinterestBoards"

    static var savedBoards: [Board] {
        get {
            guard let data = UserDefaults.standard.data(forKey: defaultsKey) else { return [] }
            return (try? JSONDecoder().decode([Board].self, from: data)) ?? []
        }
        set {
            UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: defaultsKey)
        }
    }

    /// Acepta `https://www.pinterest.com/usuario/tablero/`, cualquier dominio de país
    /// (`mx.pinterest.com`…), `usuario/tablero` y los enlaces cortos `pin.it/…`
    /// que da el botón Compartir de la app.
    static func board(from text: String) async throws -> Board {
        var raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Al compartir desde la app a veces se copia texto delante del enlace.
        if let range = raw.range(of: #"https?://\S+"#, options: .regularExpression) {
            raw = String(raw[range])
        }
        guard !raw.isEmpty else { throw LinkError.unreadable }

        var url: URL
        if raw.contains("://") {
            guard let u = URL(string: raw) else { throw LinkError.unreadable }
            url = u
        } else if raw.lowercased().hasPrefix("pin.it/") || raw.lowercased().contains("pinterest.") {
            guard let u = URL(string: "https://\(raw)") else { throw LinkError.unreadable }
            url = u
        } else {
            guard let u = URL(string: "https://www.pinterest.com/\(raw)") else { throw LinkError.unreadable }
            url = u
        }

        let host = url.host?.lowercased() ?? ""
        if host == "pin.it" {
            // El enlace corto redirige al tablero: lo seguimos y nos quedamos con la URL final.
            var request = URLRequest(url: url)
            request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            guard let result = try? await URLSession.shared.data(for: request),
                  let final = result.1.url else { throw LinkError.unreadable }
            url = final
        }
        guard let finalHost = url.host?.lowercased(),
              finalHost == "pinterest.com" || finalHost.hasSuffix(".pinterest.com")
                || finalHost.contains(".pinterest.") || finalHost.hasPrefix("pinterest.") else {
            throw LinkError.notPinterest
        }

        let parts = url.pathComponents.filter { $0 != "/" && !$0.isEmpty }
        guard let user = parts.first?.removingPercentEncoding, !user.isEmpty else { throw LinkError.unreadable }
        let reserved: Set<String> = ["pin", "search", "ideas", "today", "categories", "settings", "_", "business"]
        if user.lowercased() == "pin" { throw LinkError.isPin }
        guard !reserved.contains(user.lowercased()) else { throw LinkError.unreadable }

        var board: String?
        if parts.count > 1 {
            let second = parts[1].removingPercentEncoding ?? parts[1]
            // `usuario/_saved`, `usuario/_created`… son pestañas del perfil, no tableros.
            board = second.hasPrefix("_") ? nil : second
        }
        return Board(user: user, board: board)
    }

    // MARK: - Pins

    static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

    struct Pin {
        var id: String
        var title: String
        var link: URL?
        /// Miniatura que trae el feed (p. ej. `i.pinimg.com/236x/…/abc.jpg`).
        var image: URL
        var board: Board
    }

    enum FeedError: Error { case blocked(Int), notFound }

    /// Pins de varios tableros a la vez, mezclados y sin repetir.
    static func pins(of boards: [Board]) async throws -> [Pin] {
        let (results, lastError) = await withTaskGroup(of: Result<[Pin], Error>.self) { group -> ([[Pin]], Error?) in
            for board in boards {
                group.addTask {
                    do { return .success(try await boardPins(board)) } catch { return .failure(error) }
                }
            }
            var lists: [[Pin]] = []
            var failure: Error?
            for await result in group {
                switch result {
                case .success(let list): lists.append(list)
                case .failure(let error): failure = error
                }
            }
            return (lists, failure)
        }
        if results.isEmpty, let lastError { throw lastError }

        // Intercala los tableros para que no salgan todos los de uno seguidos.
        var mixed: [Pin] = []
        var seen = Set<String>()
        let longest = results.map(\.count).max() ?? 0
        for i in 0..<longest {
            for list in results where i < list.count {
                if seen.insert(list[i].id).inserted { mixed.append(list[i]) }
            }
        }
        return mixed
    }

    private static func boardPins(_ board: Board) async throws -> [Pin] {
        var request = URLRequest(url: board.feedURL)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/rss+xml, application/xml;q=0.9, */*;q=0.8", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw http.statusCode == 404 ? FeedError.notFound : FeedError.blocked(http.statusCode)
        }
        let parser = FeedParser()
        return parser.parse(data).compactMap { item -> Pin? in
            guard let image = firstImage(in: item.description) else { return nil }
            let link = URL(string: item.link) ?? URL(string: item.guid)
            let id = pinID(from: link) ?? image.lastPathComponent
            return Pin(id: id, title: item.title, link: link, image: image, board: board)
        }
    }

    private static func firstImage(in html: String) -> URL? {
        guard let range = html.range(of: #"https://i\.pinimg\.com/[^"' <>]+"#, options: .regularExpression) else {
            return nil
        }
        return URL(string: String(html[range]).replacingOccurrences(of: "&amp;", with: "&"))
    }

    private static func pinID(from link: URL?) -> String? {
        guard let parts = link?.pathComponents, let i = parts.firstIndex(of: "pin"), i + 1 < parts.count else {
            return nil
        }
        return parts[i + 1]
    }

    /// La misma imagen en otro tamaño: Pinterest usa rutas como `/236x/`, `/736x/` u `/originals/`.
    static func resized(_ url: URL, to size: String, ext: String? = nil) -> URL? {
        var parts = url.pathComponents.filter { $0 != "/" }
        guard !parts.isEmpty else { return nil }
        parts[0] = size
        var path = "/" + parts.joined(separator: "/")
        if let ext {
            path = (path as NSString).deletingPathExtension + "." + ext
        }
        var c = URLComponents(url: url, resolvingAgainstBaseURL: false)
        c?.path = path
        return c?.url
    }

    /// Mejor versión disponible de la imagen y sus medidas reales.
    /// Pide solo los primeros KB del archivo: en JPEG y PNG las medidas van al principio.
    static func bestImage(for thumb: URL) async -> (url: URL, width: Int, height: Int)? {
        let ext = thumb.pathExtension.lowercased()
        var candidates: [URL] = []
        for e in [ext, "jpg", "png", "webp"] where !e.isEmpty {
            if let u = resized(thumb, to: "originals", ext: e), !candidates.contains(u) { candidates.append(u) }
        }
        if let u = resized(thumb, to: "736x") { candidates.append(u) }

        for url in candidates {
            if let size = await pixelSize(url) { return (url, size.0, size.1) }
        }
        return nil
    }

    private static func pixelSize(_ url: URL) async -> (Int, Int)? {
        var request = URLRequest(url: url)
        request.setValue("bytes=0-131071", forHTTPHeaderField: "Range")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        guard let result = try? await URLSession.shared.data(for: request),
              let http = result.1 as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
        guard let source = CGImageSourceCreateWithData(result.0 as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int, w > 0, h > 0 else { return nil }
        // Si la foto lleva rotación EXIF, el ancho y el alto se intercambian.
        if let o = props[kCGImagePropertyOrientation] as? Int, (5...8).contains(o) { return (h, w) }
        return (w, h)
    }
}

/// Lector mínimo de RSS: título, enlace, guid y descripción de cada `<item>`.
private final class FeedParser: NSObject, XMLParserDelegate {
    struct Item { var title = "", link = "", guid = "", description = "" }

    private var items: [Item] = []
    private var current: Item?
    private var text = ""

    func parse(_ data: Data) -> [Item] {
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.parse()
        return items
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        if name == "item" { current = Item() }
        text = ""
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, foundCDATA block: Data) {
        text += String(decoding: block, as: UTF8.self)
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch name {
        case "item":
            if let current { items.append(current) }
            current = nil
        case "title": current?.title = value
        case "link": current?.link = value
        case "guid": current?.guid = value
        case "description": current?.description = value
        default: break
        }
        text = ""
    }
}
