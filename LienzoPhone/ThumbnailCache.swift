import ImageIO
import SwiftUI
import UIKit

/// Caché de miniaturas ya decodificadas al tamaño de la tarjeta.
/// Evita volver a descargar y decodificar al hacer scroll de ida y vuelta.
@MainActor
final class ThumbnailCache {
    static let shared = ThumbnailCache()

    private let cache: NSCache<NSURL, UIImage> = {
        let c = NSCache<NSURL, UIImage>()
        c.countLimit = 400
        c.totalCostLimit = 160 * 1024 * 1024
        return c
    }()
    /// Descargas en curso, para no pedir dos veces la misma imagen.
    private var inFlight: [URL: Task<UIImage?, Never>] = [:]

    /// Tamaño de decodificación: de sobra para una tarjeta de media pantalla a 3x.
    nonisolated static let gridPixels = 720

    func cached(_ url: URL) -> UIImage? { cache.object(forKey: url as NSURL) }

    func image(for url: URL, maxPixel: Int = gridPixels) async -> UIImage? {
        if let hit = cache.object(forKey: url as NSURL) { return hit }
        if let running = inFlight[url] { return await running.value }

        let task = Task<UIImage?, Never>(priority: .userInitiated) {
            await Self.load(url, maxPixel: maxPixel)
        }
        inFlight[url] = task
        let image = await task.value
        inFlight[url] = nil
        if let image {
            let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
            cache.setObject(image, forKey: url as NSURL, cost: cost)
        }
        return image
    }

    /// Descarga por adelantado las miniaturas que están a punto de aparecer.
    func prefetch(_ urls: [URL]) {
        for url in urls where cache.object(forKey: url as NSURL) == nil && inFlight[url] == nil {
            Task(priority: .utility) { _ = await image(for: url) }
        }
    }

    /// Red (o disco) y decodificación fuera del hilo principal, en la cola de miniaturas.
    /// Si la red falla, lo intenta dos veces más antes de rendirse.
    private nonisolated static func load(_ url: URL, maxPixel: Int) async -> UIImage? {
        var data: Data?
        if !url.isFileURL {
            for attempt in 0..<3 {
                if attempt > 0 { try? await Task.sleep(for: .milliseconds(800 * attempt)) }
                do {
                    data = try await ImageDownloader.data(from: url)
                    break
                } catch WallhavenError.http(let code) where code == 404 {
                    return nil
                } catch {
                    continue
                }
            }
            guard data != nil else { return nil }
        }
        let downloaded = data
        let cg = await ImageWork.run(.thumbnail) { () -> CGImage? in
            // Los archivos locales se leen directamente desde disco, sin cargarlos enteros en memoria.
            let source: CGImageSource?
            if let downloaded {
                source = CGImageSourceCreateWithData(downloaded as CFData, nil)
            } else {
                source = CGImageSourceCreateWithURL(url as CFURL, nil)
            }
            guard let source else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        }
        return cg.map { UIImage(cgImage: $0) }
    }
}

/// Imagen remota o local que rellena su espacio, con aparición suave.
struct CachedImage: View {
    let url: URL
    var maxPixel: Int = ThumbnailCache.gridPixels

    @State private var image: UIImage?

    init(url: URL, maxPixel: Int = ThumbnailCache.gridPixels) {
        self.url = url
        self.maxPixel = maxPixel
        // Si ya está en memoria, se pinta desde el primer fotograma, sin parpadeo.
        _image = State(initialValue: ThumbnailCache.shared.cached(url))
    }

    var body: some View {
        Color.clear
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .transition(.opacity)
                } else {
                    Rectangle().fill(.quaternary)
                }
            }
            .clipped()
            .task(id: url) {
                if let hit = ThumbnailCache.shared.cached(url) {
                    image = hit
                    return
                }
                let loaded = await ThumbnailCache.shared.image(for: url, maxPixel: maxPixel)
                withAnimation(.easeOut(duration: 0.2)) { image = loaded }
            }
    }
}
