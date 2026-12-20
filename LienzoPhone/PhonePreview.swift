import SwiftUI
import UIKit

/// Vistas previas de los fondos horizontales ya recortados como la pantalla del iPhone.
///
/// Se hacen en dos pasos:
/// 1. Al instante, con la miniatura de Wallhaven (300 px): sirve para decidir el recorte
///    con Vision y para enseñar algo mientras tanto, aunque se ve borroso.
/// 2. Con la imagen completa, reducida a 2400 px: el recorte queda nítido en la tarjeta.
///    La imagen completa queda en la caché de URLs, así que el editor la abre al momento.
///
/// Con el Modo de datos reducidos del iPhone activado se queda en el primer paso.
@MainActor
final class PhonePreviews {
    static let shared = PhonePreviews()

    struct Preview {
        let image: UIImage
        let isSharp: Bool
    }

    private let cache: NSCache<NSString, PreviewBox> = {
        let c = NSCache<NSString, PreviewBox>()
        c.totalCostLimit = 180 * 1024 * 1024
        return c
    }()
    /// Recorte elegido para cada fondo, normalizado (0…1, origen arriba a la izquierda).
    private var crops: [String: CGRect] = [:]
    /// Pocas descargas completas a la vez, para que las tarjetas visibles terminen pronto.
    private let limiter = AsyncLimiter(3)

    /// Proporción de la pantalla (≈ 0.46).
    var aspect: CGFloat = 1179.0 / 2556.0

    func cached(_ id: String) -> Preview? { cache.object(forKey: id as NSString)?.preview }

    /// Paso 1: recorte desde la miniatura.
    func quick(_ item: RemoteWallpaper) async -> Preview? {
        if let hit = cached(item.id) { return hit }
        guard let thumb = await ThumbnailCache.shared.image(for: item.thumbURL)?.cgImage else { return nil }
        let rect = await cropRect(for: item, in: thumb)
        guard let cropped = thumb.cropping(to: rect.integral) else { return nil }
        let preview = Preview(image: UIImage(cgImage: cropped), isSharp: false)
        store(preview, for: item.id)
        return preview
    }

    /// Paso 2: recorte desde la imagen completa. `nil` si se canceló o no hubo red.
    func sharp(_ item: RemoteWallpaper) async -> Preview? {
        if let hit = cached(item.id), hit.isSharp { return hit }
        await limiter.acquire()
        defer { Task { await limiter.release() } }
        guard !Task.isCancelled else { return nil }

        guard let data = try? await ImageDownloader.data(from: item.fullURL, allowLowDataMode: false),
              !Task.isCancelled else { return nil }
        let image = await Task.detached(priority: .userInitiated) {
            SmartCrop.loadImage(data: data, maxPixel: 2400)
        }.value
        guard let image, !Task.isCancelled else { return nil }

        let rect = await cropRect(for: item, in: image)
        guard let cropped = image.cropping(to: rect.integral) else { return nil }
        let preview = Preview(image: UIImage(cgImage: cropped), isSharp: true)
        store(preview, for: item.id)
        return preview
    }

    /// Mismo recorte inteligente que el editor; se calcula una vez y se reutiliza a cualquier tamaño.
    private func cropRect(for item: RemoteWallpaper, in image: CGImage) async -> CGRect {
        let size = CGSize(width: image.width, height: image.height)
        if let n = crops[item.id] {
            let rect = CGRect(x: n.minX * size.width, y: n.minY * size.height,
                              width: n.width * size.width, height: n.height * size.height)
            // Por si el redondeo cambia la proporción, se rehace con el tamaño exacto.
            let exact = SmartCrop.largestRect(aspect: aspect, in: size)
            return SmartCrop.clamp(CGRect(x: rect.midX - exact.width / 2, y: rect.midY - exact.height / 2,
                                          width: exact.width, height: exact.height), to: size)
        }
        let rect = await SmartCrop.suggest(for: image, aspect: aspect)
        crops[item.id] = CGRect(x: rect.minX / size.width, y: rect.minY / size.height,
                                width: rect.width / size.width, height: rect.height / size.height)
        return rect
    }

    private func store(_ preview: Preview, for id: String) {
        let size = preview.image.size
        let cost = Int(size.width * size.height * preview.image.scale * preview.image.scale * 4)
        cache.setObject(PreviewBox(preview), forKey: id as NSString, cost: cost)
    }
}

private final class PreviewBox {
    let preview: PhonePreviews.Preview
    init(_ preview: PhonePreviews.Preview) { self.preview = preview }
}

/// Deja pasar como mucho `limit` tareas a la vez; las demás esperan su turno.
actor AsyncLimiter {
    private var available: Int
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(_ limit: Int) { available = limit }

    func acquire() async {
        if available > 0 {
            available -= 1
            return
        }
        await withCheckedContinuation { waiting.append($0) }
    }

    func release() {
        if waiting.isEmpty {
            available += 1
        } else {
            waiting.removeFirst().resume()
        }
    }
}

/// Tarjeta con forma de pantalla de iPhone que muestra el fondo ya recortado.
struct PhonePreviewImage: View {
    let item: RemoteWallpaper

    @State private var preview: PhonePreviews.Preview?

    init(item: RemoteWallpaper) {
        self.item = item
        // Si ya está en memoria, se pinta desde el primer fotograma, sin parpadeo.
        _preview = State(initialValue: PhonePreviews.shared.cached(item.id))
    }

    var body: some View {
        Color.clear
            .overlay {
                if let preview {
                    Image(uiImage: preview.image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .transition(.opacity)
                } else {
                    Rectangle().fill(.quaternary)
                }
            }
            .clipped()
            .task(id: item.id) {
                if preview == nil, let quick = await PhonePreviews.shared.quick(item) {
                    withAnimation(.easeOut(duration: 0.2)) { preview = quick }
                }
                guard preview?.isSharp != true else { return }
                if let sharp = await PhonePreviews.shared.sharp(item) {
                    withAnimation(.easeOut(duration: 0.25)) { preview = sharp }
                }
            }
    }
}
