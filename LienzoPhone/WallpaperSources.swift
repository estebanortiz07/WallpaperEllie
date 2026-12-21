import SwiftUI

/// Un fondo de Wallhaven, ya normalizado para la cuadrícula y el editor.
struct RemoteWallpaper: Identifiable, Hashable {
    let id: String
    /// Miniatura con la misma proporción que la imagen completa (el recorte depende de ello).
    let thumbURL: URL
    /// Miniatura más grande (432 px, recortada a 16:9) para la vista «Original»: se ve más nítida.
    let gridThumbURL: URL
    let fullURL: URL
    let width: Int
    let height: Int
    var pageURL: URL?
    /// Color dominante: se pinta en la tarjeta mientras llega la imagen.
    var colorHex: String?

    var aspect: CGFloat { CGFloat(width) / CGFloat(max(height, 1)) }
    var resolutionText: String { "\(width)×\(height)" }
    var placeholder: Color { colorHex.flatMap(Color.init(hex:))?.opacity(0.55) ?? Color.secondary.opacity(0.15) }
}

/// Lo que pide la pantalla de Explorar.
struct SourceRequest {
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

/// Fondos horizontales de Wallhaven en 4K o más. En la app se ven ya recortados como
/// pantalla de iPhone: la altura de un 4K (2160 px) es casi la de la pantalla.
enum WallpaperSources {
    static func fetch(_ req: SourceRequest, cursor: String?) async throws -> SourcePage {
        // cursor = "página|semilla" (la semilla mantiene el orden aleatorio entre páginas).
        let parts = cursor?.split(separator: "|", omittingEmptySubsequences: false).map(String.init) ?? []
        let page = parts.first.flatMap(Int.init) ?? 1
        let seed = parts.count > 1 && !parts[1].isEmpty ? parts[1] : nil

        var q = WallhavenQuery()
        // La categoría «general» también tiene mucho dibujo anime: si está desactivado,
        // además de quitar la categoría excluimos las etiquetas que lo delatan.
        q.text = req.includeAnime ? req.query : ([req.query] + animeExclusions).filter { !$0.isEmpty }.joined(separator: " ")
        q.sorting = req.sorting
        q.topRange = .month
        q.general = true
        q.anime = req.includeAnime
        q.people = false
        q.ratio = .landscape
        q.minResolutionOverride = "3840x2160"

        var response = try await WallhavenClient.search(q, page: page, seed: seed, apiKey: nil)
        if response.data.isEmpty, page == 1, !req.includeAnime, q.text != req.query {
            // Por si alguna búsqueda no admite las exclusiones: mejor algo que nada.
            q.text = req.query
            response = try await WallhavenClient.search(q, page: page, seed: seed, apiKey: nil)
        }
        let items = response.data.compactMap { item -> RemoteWallpaper? in
            guard let thumb = URL(string: item.thumbs.original), let full = URL(string: item.path) else { return nil }
            return RemoteWallpaper(id: "wallhaven:\(item.id)", thumbURL: thumb,
                                   gridThumbURL: URL(string: item.thumbs.large) ?? thumb, fullURL: full,
                                   width: item.dimensionX, height: item.dimensionY, pageURL: URL(string: item.url),
                                   colorHex: item.colors?.first)
        }
        // Al recortar en vertical se usa toda la altura: que llegue casi a la de la pantalla.
        let usable = items.filter { $0.width >= $0.height && CGFloat($0.height) >= req.screenPixels.height * 0.8 }
        let next = response.meta.currentPage < response.meta.lastPage
            ? "\(response.meta.currentPage + 1)|\(response.meta.seed ?? seed ?? "")" : nil
        return SourcePage(items: usable, next: next)
    }

    /// Palabras que Wallhaven excluye con `-palabra` cuando no se quiere anime.
    private static let animeExclusions = ["-anime", "-manga", "-waifu", "-vtuber", "-chibi", "-pixiv",
                                          "-genshin", "-honkai", "-hololive"]
}
