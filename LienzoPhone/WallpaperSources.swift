import Foundation

/// Un fondo de Wallhaven, ya normalizado para la cuadrícula y el editor.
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

    var aspect: CGFloat { CGFloat(width) / CGFloat(max(height, 1)) }
    var resolutionText: String { "\(width)×\(height)" }
}

/// Las dos fuentes de la app.
/// - Wallhaven tiene API pública: la app muestra su cuadrícula propia.
/// - Xtrafondos protege su web contra programas automáticos (verificación de Cloudflare),
///   así que se navega con un navegador dentro de la app y desde él se elige el fondo.
enum WallpaperSourceKind: String, CaseIterable, Identifiable {
    case wallhaven, xtrafondos

    var id: String { rawValue }

    var title: String {
        switch self {
        case .wallhaven: return "Wallhaven"
        case .xtrafondos: return "Xtrafondos"
        }
    }

    var icon: String {
        switch self {
        case .wallhaven: return "paintpalette"
        case .xtrafondos: return "safari"
        }
    }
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
}

struct SourcePage {
    var items: [RemoteWallpaper]
    /// `nil` = no hay más páginas.
    var next: String?
}

enum WallpaperSources {
    static func fetch(_ req: SourceRequest, cursor: String?) async throws -> SourcePage {
        let page = try await wallhaven(req, cursor: cursor)
        // Quita lo que no encaja con la orientación pedida o es demasiado pequeño.
        return SourcePage(items: page.items.filter { fits($0, req) }, next: page.next)
    }

    private static func fits(_ w: RemoteWallpaper, _ req: SourceRequest) -> Bool {
        switch req.orientation {
        case .portrait:
            // Vertical y con al menos ~90 % de la resolución de la pantalla.
            return w.height > w.width
                && CGFloat(w.width) >= req.screenPixels.width * 0.9
                && CGFloat(w.height) >= req.screenPixels.height * 0.9
        case .landscape:
            // Al recortar en vertical se usa toda la altura: que llegue casi a la de la pantalla.
            return w.width >= w.height && CGFloat(w.height) >= req.screenPixels.height * 0.8
        }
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
        // En vertical sin anime, el top del mes tiene ~12 fondos y el del año ~240.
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
}
