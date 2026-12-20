import Foundation

/// Un fondo de cualquier fuente, ya normalizado para la cuadrícula y el editor.
struct RemoteWallpaper: Identifiable, Hashable {
    let id: String
    let source: WallpaperSourceKind
    /// Miniatura con la misma proporción que la imagen completa (el editor depende de ello).
    let thumbURL: URL
    let fullURL: URL
    let width: Int
    let height: Int
    var pageURL: URL?
    var author: String?
    /// Unsplash pide avisar cuando se descarga una foto.
    var downloadPingURL: URL?

    var aspect: CGFloat { CGFloat(width) / CGFloat(max(height, 1)) }
    var resolutionText: String { "\(width)×\(height)" }
}

enum WallpaperSourceKind: String, CaseIterable, Identifiable {
    case mix, wallhaven, wikimedia, reddit, pinterest, unsplash, pexels, picsum

    var id: String { rawValue }

    var title: String {
        switch self {
        case .mix: return "Todas las fuentes"
        case .wallhaven: return "Wallhaven"
        case .wikimedia: return "Wikimedia"
        case .reddit: return "Reddit"
        case .pinterest: return "Pinterest"
        case .unsplash: return "Unsplash"
        case .pexels: return "Pexels"
        case .picsum: return "Picsum"
        }
    }

    var icon: String {
        switch self {
        case .mix: return "sparkles"
        case .wallhaven: return "paintpalette"
        case .wikimedia: return "globe"
        case .reddit: return "person.3"
        case .pinterest: return "pin"
        case .unsplash: return "camera"
        case .pexels: return "camera.aperture"
        case .picsum: return "photo.on.rectangle"
        }
    }

    /// Cuenta del Llavero donde se guarda su API key, si la necesita.
    var keyAccount: String? {
        switch self {
        case .unsplash: return "unsplashAccessKey"
        case .pexels: return "pexelsAPIKey"
        default: return nil
        }
    }

    var signupURL: URL? {
        switch self {
        case .unsplash: return URL(string: "https://unsplash.com/oauth/applications")
        case .pexels: return URL(string: "https://www.pexels.com/api/new/")
        default: return nil
        }
    }

    /// Pinterest y Picsum no tienen búsqueda: muestran lo que hay (tus tableros, la galería).
    var supportsSearch: Bool { self != .picsum && self != .pinterest }
    var supportsSorting: Bool { self == .wallhaven }
    /// Fuentes donde tiene sentido el interruptor «Incluir anime».
    var supportsAnimeFilter: Bool { self == .wallhaven || self == .mix }
}

/// Lo que pide la pantalla de Explorar.
struct SourceRequest {
    enum Orientation { case portrait, landscape }

    var orientation: Orientation
    /// Texto escrito + tema, ya combinados.
    var query: String
    var sorting: WallhavenQuery.Sorting
    var includeAnime: Bool
    var screenPixels: CGSize
    /// Claves guardadas de las fuentes que las piden (solo las que existen).
    var apiKeys: [WallpaperSourceKind: String] = [:]
    var pinterestBoards: [Pinterest.Board] = []
}

struct SourcePage {
    var items: [RemoteWallpaper]
    /// `nil` = no hay más páginas.
    var next: String?
}

enum SourceError: LocalizedError {
    case missingKey(WallpaperSourceKind)
    case unauthorized(WallpaperSourceKind)
    /// La fuente rechazó la petición sin que haya clave de por medio (p. ej. Reddit sin cuenta).
    case blocked(WallpaperSourceKind)
    case rateLimited(WallpaperSourceKind)
    case http(WallpaperSourceKind, Int)
    case needsBoards
    case boardsUnavailable

    var errorDescription: String? {
        switch self {
        case .missingKey(let s): return "Para usar \(s.title) añade tu API key gratuita en Ajustes."
        case .unauthorized(let s): return "La API key de \(s.title) no es válida. Revísala en Ajustes."
        case .blocked(let s):
            return "\(s.title) rechazó la petición por ahora. A veces lo hace con apps sin cuenta; no necesitas ninguna clave. Espera unos minutos o prueba otra fuente."
        case .rateLimited(let s): return "\(s.title) limita cuántas búsquedas se pueden hacer por hora. Espera un poco o prueba otra fuente."
        case .http(let s, let code): return "\(s.title) respondió con un error (\(code))."
        case .needsBoards:
            return "Añade los tableros de Pinterest que te gusten: en la app de Pinterest abre un tablero, toca Compartir → Copiar enlace y pégalo aquí."
        case .boardsUnavailable:
            return "No se pudieron leer tus tableros de Pinterest. Comprueba que sean públicos o inténtalo en un rato."
        }
    }
}

/// Conectores de cada fuente. Son funciones no aisladas: la red y el JSON se procesan
/// fuera del hilo principal.
enum WallpaperSources {
    static func fetch(_ source: WallpaperSourceKind, _ req: SourceRequest, cursor: String?) async throws -> SourcePage {
        let page: SourcePage
        switch source {
        case .mix: page = try await mix(req, cursor: cursor)
        case .wallhaven: page = try await wallhaven(req, cursor: cursor)
        case .wikimedia: page = try await wikimedia(req, cursor: cursor)
        case .reddit: page = try await reddit(req, cursor: cursor)
        case .pinterest: page = try await pinterest(req, cursor: cursor)
        case .unsplash: page = try await unsplash(req, cursor: cursor)
        case .pexels: page = try await pexels(req, cursor: cursor)
        case .picsum: page = try await picsum(req, cursor: cursor)
        }
        // Quita lo que no encaja con la orientación pedida o es demasiado pequeño.
        return SourcePage(items: page.items.filter { fits($0, req) }, next: page.next)
    }

    private static func fits(_ w: RemoteWallpaper, _ req: SourceRequest) -> Bool {
        switch req.orientation {
        case .portrait:
            // Vertical y con al menos ~90 % de la resolución de la pantalla. En Pinterest
            // casi todo está en 1080×1920: lo aceptamos, pero no las versiones pequeñas.
            let factor: CGFloat = w.source == .pinterest ? 0.72 : 0.9
            return w.height > w.width
                && CGFloat(w.width) >= req.screenPixels.width * min(factor + 0.04, 0.9)
                && CGFloat(w.height) >= req.screenPixels.height * factor
        case .landscape:
            // Al recortar en vertical se usa toda la altura: que llegue casi a la de la pantalla.
            return w.width >= w.height && CGFloat(w.height) >= req.screenPixels.height * 0.8
        }
    }

    // MARK: - Utilidades

    private static func get(_ url: URL, source: WallpaperSourceKind, headers: [String: String] = [:]) async throws -> Data {
        var request = URLRequest(url: url)
        request.setValue("ios:app.lienzo.wallpapers:v1.0 (app personal de fondos)", forHTTPHeaderField: "User-Agent")
        for (k, v) in headers { request.setValue(v, forHTTPHeaderField: k) }
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse {
            switch http.statusCode {
            case 200..<300: break
            case 401, 403:
                // Solo es culpa de la clave si la fuente usa una.
                throw source.keyAccount != nil ? SourceError.unauthorized(source) : SourceError.blocked(source)
            case 429: throw SourceError.rateLimited(source)
            default: throw SourceError.http(source, http.statusCode)
            }
        }
        return data
    }

    private static func url(_ base: String, _ query: [String: String?]) -> URL {
        var c = URLComponents(string: base)!
        c.queryItems = query.compactMap { k, v in v.map { URLQueryItem(name: k, value: $0) } }
            .sorted { $0.name < $1.name }
        return c.url!
    }

    private static func key(_ req: SourceRequest, _ source: WallpaperSourceKind) throws -> String {
        guard let k = req.apiKeys[source]?.trimmingCharacters(in: .whitespacesAndNewlines), !k.isEmpty else {
            throw SourceError.missingKey(source)
        }
        return k
    }

    // MARK: - Wallhaven (sin clave)

    private static func wallhaven(_ req: SourceRequest, cursor: String?) async throws -> SourcePage {
        // cursor = "página|semilla" (la semilla mantiene el orden aleatorio entre páginas).
        let parts = cursor?.split(separator: "|", omittingEmptySubsequences: false).map(String.init) ?? []
        let page = parts.first.flatMap(Int.init) ?? 1
        let seed = parts.count > 1 && !parts[1].isEmpty ? parts[1] : nil

        var q = WallhavenQuery()
        // La categoría «general» también tiene mucho dibujo anime: si está desactivado,
        // además de quitar la categoría excluimos las etiquetas que lo delatan.
        q.text = req.includeAnime ? req.query : ([req.query] + animeExclusions).filter { !$0.isEmpty }.joined(separator: " ")
        q.sorting = req.sorting
        // En vertical hay pocos fondos por mes: el top del año da muchas más opciones.
        q.topRange = req.orientation == .portrait ? .year : .month
        q.general = true
        q.anime = req.includeAnime
        q.people = false
        switch req.orientation {
        case .portrait:
            q.ratio = .portrait
            // El mismo mínimo que el filtro final (90 % de la pantalla): 1080×2340 y similares entran.
            q.minResolutionOverride = "\(Int(req.screenPixels.width * 0.9))x\(Int(req.screenPixels.height * 0.9))"
        case .landscape:
            q.ratio = .landscape
            q.minResolutionOverride = "3840x2160"
        }
        var response = try await WallhavenClient.search(q, page: page, seed: seed, apiKey: nil)
        if response.data.isEmpty, page == 1, !req.includeAnime, q.text != req.query {
            // Por si alguna búsqueda no admite las exclusiones: mejor algo que nada.
            q.text = req.query
            response = try await WallhavenClient.search(q, page: page, seed: seed, apiKey: nil)
        }
        let items = response.data.compactMap { item -> RemoteWallpaper? in
            guard let thumb = URL(string: item.thumbs.original), let full = URL(string: item.path) else { return nil }
            return RemoteWallpaper(id: "wallhaven:\(item.id)", source: .wallhaven, thumbURL: thumb, fullURL: full,
                                   width: item.dimensionX, height: item.dimensionY, pageURL: URL(string: item.url))
        }
        let next = response.meta.currentPage < response.meta.lastPage
            ? "\(response.meta.currentPage + 1)|\(response.meta.seed ?? seed ?? "")" : nil
        return SourcePage(items: items, next: next)
    }

    /// Palabras que Wallhaven excluye con `-palabra` cuando no se quiere anime.
    private static let animeExclusions = ["-anime", "-manga", "-waifu", "-vtuber", "-chibi", "-pixiv",
                                          "-genshin", "-honkai", "-hololive"]

    // MARK: - Todas las fuentes

    private static let doneMark = "#fin"

    /// Fuentes que entran en la mezcla con esta petición: solo las que pueden responder.
    private static func mixSources(_ req: SourceRequest) -> [WallpaperSourceKind] {
        var list: [WallpaperSourceKind] = [.wikimedia]
        if req.apiKeys[.unsplash] != nil { list.append(.unsplash) }
        if req.apiKeys[.pexels] != nil { list.append(.pexels) }
        list.append(.wallhaven)
        // Sin búsqueda: tus tableros y la galería de Picsum solo entran si no se busca nada.
        if req.query.isEmpty, !req.pinterestBoards.isEmpty { list.append(.pinterest) }
        list.append(.reddit)
        if req.query.isEmpty { list.append(.picsum) }
        return list
    }

    /// Pide una página a cada fuente a la vez e intercala los resultados.
    /// El cursor guarda el de cada fuente; si una falla, la mezcla sigue con las demás.
    private static func mix(_ req: SourceRequest, cursor: String?) async throws -> SourcePage {
        var state: [String: String] = cursor
            .flatMap { try? JSONDecoder().decode([String: String].self, from: Data($0.utf8)) } ?? [:]
        let sources = mixSources(req).filter { state[$0.rawValue] != doneMark }
        guard !sources.isEmpty else { return SourcePage(items: [], next: nil) }

        let results = await withTaskGroup(of: (WallpaperSourceKind, Result<SourcePage, Error>).self) { group
            -> [WallpaperSourceKind: Result<SourcePage, Error>] in
            for source in sources {
                let subCursor = state[source.rawValue]
                group.addTask {
                    do { return (source, .success(try await fetch(source, req, cursor: subCursor))) }
                    catch { return (source, .failure(error)) }
                }
            }
            var all: [WallpaperSourceKind: Result<SourcePage, Error>] = [:]
            for await (source, result) in group { all[source] = result }
            return all
        }

        var lists: [[RemoteWallpaper]] = []
        var firstError: Error?
        for source in sources {
            guard let result = results[source] else {
                state[source.rawValue] = doneMark
                continue
            }
            switch result {
            case .success(let page):
                lists.append(page.items)
                state[source.rawValue] = page.next ?? doneMark
            case .failure(let error):
                if error is CancellationError { throw error }
                firstError = firstError ?? error
                state[source.rawValue] = doneMark
            }
        }
        if lists.allSatisfy(\.isEmpty), let firstError, !state.values.contains(where: { $0 != doneMark }) {
            throw firstError
        }

        var mixed: [RemoteWallpaper] = []
        let longest = lists.map(\.count).max() ?? 0
        for i in 0..<longest {
            for list in lists where i < list.count { mixed.append(list[i]) }
        }
        let pending = state.values.contains { $0 != doneMark }
        let next = pending ? (try? JSONEncoder().encode(state)).map { String(decoding: $0, as: UTF8.self) } : nil
        return SourcePage(items: mixed, next: next)
    }

    // MARK: - Wikimedia Commons (sin clave)

    private struct CommonsResponse: Decodable {
        struct Continue: Decodable { let gsroffset: Int? }
        struct Query: Decodable { let pages: [Page]? }
        struct Page: Decodable {
            let pageid: Int
            let index: Int?
            let imageinfo: [Info]?
        }
        struct Info: Decodable {
            let width: Int
            let height: Int
            let url: String
            let descriptionurl: String?
            let thumburl: String?
            let thumbwidth: Int?
            let thumbheight: Int?
            let mime: String?
            let extmetadata: [String: Meta]?
        }
        struct Meta: Decodable {
            let value: String?
            private enum CodingKeys: String, CodingKey { case value }
            // A veces el valor no es texto: se ignora en vez de romper toda la respuesta.
            init(from decoder: Decoder) throws {
                let c = try? decoder.container(keyedBy: CodingKeys.self)
                value = try? c?.decode(String.self, forKey: .value)
            }
        }
        let `continue`: Continue?
        let query: Query?
    }

    /// Fotos elegidas por la comunidad de Wikimedia («Featured pictures» y «Quality images»):
    /// gran resolución, sin clave y con mucha variedad.
    private static func wikimedia(_ req: SourceRequest, cursor: String?) async throws -> SourcePage {
        // Cursor: «120» = desplazamiento; «s120» = lo mismo, sin filtro de tamaño.
        let offset = cursor.map { $0.hasPrefix("s") ? String($0.dropFirst()) : $0 }.flatMap(Int.init) ?? 0
        let minHeight = Int(req.orientation == .portrait ? req.screenPixels.height * 0.9 : req.screenPixels.height * 0.8)
        // Si el filtro de tamaño no diera resultados, se repite sin él (el filtro final ya
        // descarta lo pequeño).
        let useSizeFilter = !(cursor?.hasPrefix("s") ?? false)
        let search = [req.query, "filetype:bitmap", useSizeFilter ? "fileh:>\(minHeight)" : "",
                      "incategory:Featured_pictures_on_Wikimedia_Commons|Quality_images"]
            .filter { !$0.isEmpty }.joined(separator: " ")
        // 1920 px de ancho: más que la pantalla en vertical y sin descargar originales de 50 MB.
        let delivered = req.orientation == .portrait ? 1920 : 3840
        let endpoint = url("https://commons.wikimedia.org/w/api.php", [
            "action": "query", "format": "json", "formatversion": "2",
            "generator": "search", "gsrnamespace": "6", "gsrsearch": search,
            "gsrlimit": "50", "gsroffset": String(offset),
            "prop": "imageinfo", "iiprop": "url|size|mime|extmetadata",
            "iiurlwidth": String(delivered), "iiextmetadatafilter": "Artist",
        ])
        let data = try await get(endpoint, source: .wikimedia,
                                 headers: ["User-Agent": "Lienzo/1.0 (app personal de fondos para iPhone)"])
        let result = try JSONDecoder().decode(CommonsResponse.self, from: data)

        let pages = (result.query?.pages ?? []).sorted { ($0.index ?? 0) < ($1.index ?? 0) }
        let items = pages.compactMap { page -> RemoteWallpaper? in
            guard let info = page.imageinfo?.first,
                  info.mime == "image/jpeg" || info.mime == "image/png" else { return nil }
            // Si el original es más pequeño que lo pedido, Wikimedia devuelve el original.
            let fullString = info.thumburl ?? info.url
            let width = info.thumbwidth ?? info.width
            let height = info.thumbheight ?? info.height
            guard let full = URL(string: fullString) else { return nil }
            let thumbString = fullString.replacingOccurrences(of: "/\(delivered)px-", with: "/500px-")
            let thumb = URL(string: thumbString) ?? full
            let author = info.extmetadata?["Artist"]?.value.map(plainText).flatMap { $0.isEmpty ? nil : $0 }
            return RemoteWallpaper(id: "wikimedia:\(page.pageid)", source: .wikimedia, thumbURL: thumb, fullURL: full,
                                   width: width, height: height,
                                   pageURL: info.descriptionurl.flatMap(URL.init(string:)), author: author)
        }
        if pages.isEmpty, offset == 0, useSizeFilter {
            return try await wikimedia(req, cursor: "s0")
        }
        let prefix = useSizeFilter ? "" : "s"
        let next = result.`continue`?.gsroffset.map { prefix + String($0) }
        return SourcePage(items: items, next: next)
    }

    /// Quita las etiquetas HTML del nombre del autor.
    private static func plainText(_ html: String) -> String {
        html.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&amp;", with: "&")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Pinterest (tus tableros, sin clave)

    private static func pinterest(_ req: SourceRequest, cursor: String?) async throws -> SourcePage {
        // Los feeds solo traen los últimos pins de cada tablero: todo cabe en una página.
        guard cursor == nil else { return SourcePage(items: [], next: nil) }
        guard !req.pinterestBoards.isEmpty else { throw SourceError.needsBoards }

        let pins: [Pinterest.Pin]
        do {
            pins = try await Pinterest.pins(of: req.pinterestBoards)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw SourceError.boardsUnavailable
        }

        // Medidas reales de cada imagen (a la vez, solo la cabecera del archivo).
        let items = await withTaskGroup(of: (Int, RemoteWallpaper?).self) { group -> [RemoteWallpaper] in
            for (index, pin) in pins.enumerated() {
                group.addTask {
                    guard let best = await Pinterest.bestImage(for: pin.image),
                          let thumb = Pinterest.resized(pin.image, to: "474x") else { return (index, nil) }
                    let item = RemoteWallpaper(id: "pinterest:\(pin.id)", source: .pinterest, thumbURL: thumb,
                                               fullURL: best.url, width: best.width, height: best.height,
                                               pageURL: pin.link ?? pin.board.pageURL,
                                               author: pin.board.board ?? pin.board.user)
                    return (index, item)
                }
            }
            var found: [(Int, RemoteWallpaper)] = []
            for await (index, item) in group {
                if let item { found.append((index, item)) }
            }
            return found.sorted { $0.0 < $1.0 }.map(\.1)
        }
        return SourcePage(items: items, next: nil)
    }

    // MARK: - Reddit (sin clave)

    private static let portraitSubreddits = "iphonewallpapers+MobileWallpaper+Amoledbackgrounds+phonewallpapers+VerticalWallpapers"
    private static let landscapeSubreddits = "wallpaper+wallpapers+EarthPorn+SpacePorn+CityPorn+WidescreenWallpaper"

    private struct RedditListing: Decodable {
        struct Listing: Decodable { let after: String?; let children: [Child] }
        struct Child: Decodable { let data: Post }
        struct Post: Decodable {
            let id: String
            let title: String
            let url: String?
            let permalink: String
            let over18: Bool?
            let author: String?
            let preview: Preview?
        }
        struct Preview: Decodable { let images: [Image] }
        struct Image: Decodable { let source: Resolution; let resolutions: [Resolution] }
        struct Resolution: Decodable { let url: String; let width: Int; let height: Int }
        let data: Listing
    }

    private static func reddit(_ req: SourceRequest, cursor: String?) async throws -> SourcePage {
        let subs = req.orientation == .portrait ? portraitSubreddits : landscapeSubreddits
        func endpoint(_ host: String) -> URL {
            let base = "https://\(host)/r/\(subs)"
            if req.query.isEmpty {
                return url("\(base)/top.json", ["t": "year", "limit": "100", "raw_json": "1", "after": cursor])
            }
            return url("\(base)/search.json", ["q": req.query, "restrict_sr": "1", "sort": "top", "t": "all",
                                               "limit": "100", "raw_json": "1", "after": cursor])
        }
        // Reddit rechaza a menudo a las apps sin cuenta; con la identificación de Safari y,
        // si hace falta, por old.reddit.com, suele responder.
        let headers = ["User-Agent": Pinterest.userAgent, "Accept": "application/json"]
        let data: Data
        do {
            data = try await get(endpoint("www.reddit.com"), source: .reddit, headers: headers)
        } catch SourceError.blocked, SourceError.rateLimited {
            data = try await get(endpoint("old.reddit.com"), source: .reddit, headers: headers)
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let listing = try decoder.decode(RedditListing.self, from: data).data

        let items = listing.children.compactMap { child -> RemoteWallpaper? in
            let post = child.data
            guard post.over18 != true, let image = post.preview?.images.first else { return nil }
            // Imagen original si es un enlace directo; si no, la versión de máxima calidad de Reddit.
            let direct = post.url.flatMap(URL.init(string:)).flatMap { u -> URL? in
                ["jpg", "jpeg", "png"].contains(u.pathExtension.lowercased()) ? u : nil
            }
            guard let full = direct ?? URL(string: image.source.url) else { return nil }
            let thumbRes = image.resolutions.first { $0.width >= 480 } ?? image.resolutions.last ?? image.source
            guard let thumb = URL(string: thumbRes.url) else { return nil }
            return RemoteWallpaper(id: "reddit:\(post.id)", source: .reddit, thumbURL: thumb, fullURL: full,
                                   width: image.source.width, height: image.source.height,
                                   pageURL: URL(string: "https://www.reddit.com\(post.permalink)"),
                                   author: post.author.map { "u/\($0)" })
        }
        return SourcePage(items: items, next: listing.after)
    }

    // MARK: - Unsplash (clave gratuita)

    private struct UnsplashSearch: Decodable {
        struct Photo: Decodable {
            struct URLs: Decodable { let raw: String; let small: String }
            struct Links: Decodable { let html: String; let downloadLocation: String }
            struct User: Decodable { let name: String }
            let id: String
            let width: Int
            let height: Int
            let urls: URLs
            let links: Links
            let user: User
        }
        let totalPages: Int
        let results: [Photo]
    }

    private static func unsplash(_ req: SourceRequest, cursor: String?) async throws -> SourcePage {
        let apiKey = try key(req, .unsplash)
        let page = cursor.flatMap(Int.init) ?? 1
        let endpoint = url("https://api.unsplash.com/search/photos", [
            "query": req.query.isEmpty ? "wallpaper" : req.query,
            "orientation": req.orientation == .portrait ? "portrait" : "landscape",
            "per_page": "30",
            "page": String(page),
            "content_filter": "high",
        ])
        let data = try await get(endpoint, source: .unsplash,
                                 headers: ["Authorization": "Client-ID \(apiKey)", "Accept-Version": "v1"])
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let result = try decoder.decode(UnsplashSearch.self, from: data)

        let items = result.results.compactMap { p -> RemoteWallpaper? in
            // Unsplash redimensiona en su servidor: pedimos lo justo para que se vea nítido.
            let sizeParam = req.orientation == .portrait
                ? "w=\(Int(req.screenPixels.width * 2))" : "h=\(Int(req.screenPixels.height * 1.2))"
            guard let full = URL(string: "\(p.urls.raw)&\(sizeParam)&fm=jpg&q=90"),
                  let thumb = URL(string: p.urls.small) else { return nil }
            var w = RemoteWallpaper(id: "unsplash:\(p.id)", source: .unsplash, thumbURL: thumb, fullURL: full,
                                    width: p.width, height: p.height, pageURL: URL(string: p.links.html),
                                    author: p.user.name)
            if var ping = URLComponents(string: p.links.downloadLocation) {
                let existing = ping.queryItems ?? []
                ping.queryItems = existing + [URLQueryItem(name: "client_id", value: apiKey)]
                w.downloadPingURL = ping.url
            }
            return w
        }
        return SourcePage(items: items, next: page < result.totalPages ? String(page + 1) : nil)
    }

    // MARK: - Pexels (clave gratuita)

    private struct PexelsSearch: Decodable {
        struct Photo: Decodable {
            struct Src: Decodable { let original: String; let medium: String }
            let id: Int
            let width: Int
            let height: Int
            let url: String
            let photographer: String
            let src: Src
        }
        let photos: [Photo]
        let nextPage: String?
    }

    private static func pexels(_ req: SourceRequest, cursor: String?) async throws -> SourcePage {
        let apiKey = try key(req, .pexels)
        let page = cursor.flatMap(Int.init) ?? 1
        let endpoint = url("https://api.pexels.com/v1/search", [
            "query": req.query.isEmpty ? "wallpaper" : req.query,
            "orientation": req.orientation == .portrait ? "portrait" : "landscape",
            "size": "large",
            "per_page": "40",
            "page": String(page),
        ])
        let data = try await get(endpoint, source: .pexels, headers: ["Authorization": apiKey])
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let result = try decoder.decode(PexelsSearch.self, from: data)

        let items = result.photos.compactMap { p -> RemoteWallpaper? in
            let sizeParam = req.orientation == .portrait
                ? "w=\(Int(req.screenPixels.width * 2))" : "h=\(Int(req.screenPixels.height * 1.2))"
            guard let full = URL(string: "\(p.src.original)?auto=compress&cs=tinysrgb&\(sizeParam)"),
                  let thumb = URL(string: p.src.medium) else { return nil }
            return RemoteWallpaper(id: "pexels:\(p.id)", source: .pexels, thumbURL: thumb, fullURL: full,
                                   width: p.width, height: p.height, pageURL: URL(string: p.url),
                                   author: p.photographer)
        }
        return SourcePage(items: items, next: result.nextPage != nil ? String(page + 1) : nil)
    }

    // MARK: - Picsum (sin clave)

    private struct PicsumPhoto: Decodable {
        let id: String
        let author: String
        let width: Int
        let height: Int
        let url: String
        let downloadUrl: String
    }

    private static func picsum(_ req: SourceRequest, cursor: String?) async throws -> SourcePage {
        let page = cursor.flatMap(Int.init) ?? 1
        let endpoint = url("https://picsum.photos/v2/list", ["page": String(page), "limit": "100"])
        let data = try await get(endpoint, source: .picsum)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let photos = try decoder.decode([PicsumPhoto].self, from: data)

        let items = photos.compactMap { p -> RemoteWallpaper? in
            // Miniatura de 400 px de ancho con la misma proporción que el original.
            let thumbHeight = max(1, Int((400 * Double(p.height) / Double(max(p.width, 1))).rounded()))
            guard let thumb = URL(string: "https://picsum.photos/id/\(p.id)/400/\(thumbHeight)"),
                  let full = URL(string: p.downloadUrl) else { return nil }
            return RemoteWallpaper(id: "picsum:\(p.id)", source: .picsum, thumbURL: thumb, fullURL: full,
                                   width: p.width, height: p.height, pageURL: URL(string: p.url), author: p.author)
        }
        return SourcePage(items: items, next: photos.count < 100 ? nil : String(page + 1))
    }
}
