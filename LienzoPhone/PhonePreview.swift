import SwiftUI
import UIKit

/// Vistas previas de los fondos horizontales ya recortados como la pantalla del iPhone.
///
/// Se hacen en dos pasos:
/// 1. Al instante, con la miniatura de Wallhaven (300 px): sirve para decidir el recorte
///    con Vision y para enseñar algo mientras tanto, aunque se ve borroso.
/// 2. Si la tarjeta se queda en pantalla, con la imagen completa: el recorte queda nítido.
///    La imagen completa queda en la caché de URLs, así que el editor la abre al momento.
///
/// Todo el trabajo pesado va en colas limitadas (`ImageWork`) y se cancela cuando la tarjeta
/// sale de la pantalla. Con el Modo de datos reducidos del iPhone activado se queda en el paso 1.
@MainActor
final class PhonePreviews {
    static let shared = PhonePreviews()

    struct Preview {
        let image: UIImage
        let isSharp: Bool
    }

    /// Alto de las vistas previas nítidas, en píxeles: de sobra para una tarjeta de un tercio
    /// del ancho de la pantalla a 3x, y unas 6 veces menos memoria que la imagen completa.
    nonisolated static let sharpHeight = 1000

    private let cache: NSCache<NSString, PreviewBox> = {
        let c = NSCache<NSString, PreviewBox>()
        c.totalCostLimit = 120 * 1024 * 1024
        return c
    }()
    /// Recorte elegido para cada fondo, normalizado (0…1, origen arriba a la izquierda).
    private var crops: [String: CGRect] = [:]
    /// Dos descargas completas a la vez; las tarjetas que llegan las últimas pasan primero.
    private let limiter = AsyncLimiter(2)

    /// Proporción de la pantalla (≈ 0.46).
    var aspect: CGFloat = 1179.0 / 2556.0

    func cached(_ id: String) -> Preview? { cache.object(forKey: id as NSString)?.preview }

    /// Paso 1: recorte desde la miniatura.
    func quick(_ item: RemoteWallpaper) async -> Preview? {
        if let hit = cached(item.id) { return hit }
        guard let thumb = await ThumbnailCache.shared.image(for: item.thumbURL)?.cgImage,
              !Task.isCancelled,
              let rect = await cropRect(for: item, in: thumb),
              let cropped = thumb.cropping(to: rect.integral) else { return nil }
        // Puede que mientras tanto ya haya llegado la nítida: no la tapamos con la borrosa.
        if let hit = cached(item.id) { return hit }
        let preview = Preview(image: UIImage(cgImage: cropped), isSharp: false)
        store(preview, for: item.id)
        return preview
    }

    /// Paso 2: recorte desde la imagen completa. `nil` si se canceló o no hubo red.
    func sharp(_ item: RemoteWallpaper) async -> Preview? {
        if let hit = cached(item.id), hit.isSharp { return hit }
        // Solo para las tarjetas que se quedan a la vista: al hacer scroll rápido no se descarga nada.
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled, await limiter.acquire() else { return nil }
        let preview = await loadSharp(item)
        await limiter.release()
        return preview
    }

    private func loadSharp(_ item: RemoteWallpaper) async -> Preview? {
        if let hit = cached(item.id), hit.isSharp { return hit }
        guard let data = try? await ImageDownloader.data(from: item.fullURL, allowLowDataMode: false),
              !Task.isCancelled else { return nil }

        // Se decodifica ya reducida (JPEG lo hace sin pasar por el tamaño completo), con el alto justo.
        let height = Self.sharpHeight
        let maxPixel = Int((CGFloat(height) * max(item.aspect, 1)).rounded(.up)) + 16
        guard let image = await ImageWork.run(.preview, { SmartCrop.loadImage(data: data, maxPixel: maxPixel) }),
              !Task.isCancelled,
              let rect = await cropRect(for: item, in: image),
              let cropped = await ImageWork.run(.preview, { SmartCrop.crop(image, to: rect, maxHeight: height) })
        else { return nil }

        let preview = Preview(image: UIImage(cgImage: cropped), isSharp: true)
        store(preview, for: item.id)
        return preview
    }

    /// Mismo recorte inteligente que el editor; se calcula una vez y se reutiliza a cualquier tamaño.
    /// `nil` si se canceló antes de saberlo.
    private func cropRect(for item: RemoteWallpaper, in image: CGImage) async -> CGRect? {
        let size = CGSize(width: image.width, height: image.height)
        if let n = crops[item.id] {
            // Se rehace con el tamaño exacto de esta imagen, centrado en el mismo punto.
            let exact = SmartCrop.largestRect(aspect: aspect, in: size)
            let center = CGPoint(x: n.midX * size.width, y: n.midY * size.height)
            return SmartCrop.clamp(CGRect(x: center.x - exact.width / 2, y: center.y - exact.height / 2,
                                          width: exact.width, height: exact.height), to: size)
        }
        // Prioridad baja: si se abre el editor, su recorte pasa delante.
        let rect = await SmartCrop.suggest(for: image, aspect: aspect, priority: .low)
        guard !Task.isCancelled else { return nil }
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
/// Atiende primero a la última que llegó (la tarjeta que acabas de ver) y, si una tarea
/// que espera se cancela, deja la cola sin consumir turno: `acquire()` devuelve `false`.
actor AsyncLimiter {
    private var available: Int
    private var waiting: [(id: UUID, continuation: CheckedContinuation<Bool, Never>)] = []

    init(_ limit: Int) { available = limit }

    /// `true` si consiguió turno; entonces hay que llamar a `release()` al terminar.
    func acquire() async -> Bool {
        if Task.isCancelled { return false }
        if available > 0 {
            available -= 1
            return true
        }
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                waiting.append((id, continuation))
            }
        } onCancel: {
            Task { await self.cancelWaiter(id) }
        }
    }

    func release() {
        if waiting.isEmpty {
            available += 1
        } else {
            waiting.removeLast().continuation.resume(returning: true)
        }
    }

    private func cancelWaiter(_ id: UUID) {
        guard let index = waiting.firstIndex(where: { $0.id == id }) else { return }
        waiting.remove(at: index).continuation.resume(returning: false)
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
                guard !Task.isCancelled, preview?.isSharp != true else { return }
                if let sharp = await PhonePreviews.shared.sharp(item) {
                    withAnimation(.easeOut(duration: 0.25)) { preview = sharp }
                }
            }
    }
}
