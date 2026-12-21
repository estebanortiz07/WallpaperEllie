import CoreGraphics
import ImageIO
import UIKit
import Vision

/// Tamaño real de la pantalla del iPhone, en píxeles y en vertical.
struct ScreenSpec {
    let pixelSize: CGSize

    /// Proporción ancho / alto (≈ 0.46 en los iPhone actuales).
    var aspect: CGFloat { pixelSize.width / pixelSize.height }

    @MainActor
    static var current: ScreenSpec {
        let n = UIScreen.main.nativeBounds.size
        return ScreenSpec(pixelSize: CGSize(width: min(n.width, n.height), height: max(n.width, n.height)))
    }
}

/// Recorte inteligente: busca caras o la zona más llamativa de la imagen con Vision
/// y propone un recorte vertical con la proporción de la pantalla.
/// Todos los rectángulos están en píxeles de la imagen, con el origen arriba a la izquierda.
enum SmartCrop {
    /// Carga una imagen ya rotada según su orientación EXIF y sin pasar de `maxPixel`.
    static func loadImage(data: Data, maxPixel: Int = 6144) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// `priority`: el editor pasa delante de las tarjetas de la cuadrícula.
    /// Si la tarea se cancela antes de que Vision llegue a mirar la imagen, devuelve el recorte centrado.
    static func suggest(for image: CGImage, aspect: CGFloat,
                        priority: Operation.QueuePriority = .veryHigh) async -> CGRect {
        let size = CGSize(width: image.width, height: image.height)
        let full = largestRect(aspect: aspect, in: size)
        // Vision da el mismo resultado con ~1024 px y tarda mucho menos que con la imagen completa.
        // Va en su propia cola, de una en una: varias a la vez bloqueaban el resto de la app.
        let focus = await ImageWork.run(.vision, priority: priority) {
            focusRegion(in: downscaled(image, maxPixel: 1024) ?? image)
        }

        guard let focus else {
            return CGRect(x: (size.width - full.width) / 2, y: (size.height - full.height) / 2,
                          width: full.width, height: full.height)
        }
        // Vision usa coordenadas normalizadas con el origen abajo a la izquierda.
        let f = CGRect(x: focus.minX * size.width, y: (1 - focus.maxY) * size.height,
                       width: focus.width * size.width, height: focus.height * size.height)
        // El sujeto queda un poco por debajo del centro, para dejar sitio al reloj.
        let rect = CGRect(x: f.midX - full.width / 2, y: f.midY - full.height * 0.55,
                          width: full.width, height: full.height)
        return clamp(rect, to: size)
    }

    /// Caras primero; si no hay, los objetos más llamativos. `nil` si no encuentra nada.
    private static func focusRegion(in image: CGImage) -> CGRect? {
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        let faces = VNDetectFaceRectanglesRequest()
        let saliency = VNGenerateAttentionBasedSaliencyImageRequest()
        try? handler.perform([faces, saliency])

        if let found = faces.results, let first = found.first {
            return found.dropFirst().reduce(first.boundingBox) { $0.union($1.boundingBox) }
        }
        if let objects = saliency.results?.first?.salientObjects, let first = objects.first {
            return objects.dropFirst().reduce(first.boundingBox) { $0.union($1.boundingBox) }
        }
        return nil
    }

    /// Copia reducida de la imagen (o `nil` si ya es pequeña).
    static func downscaled(_ image: CGImage, maxPixel: Int) -> CGImage? {
        let longest = max(image.width, image.height)
        guard longest > maxPixel else { return nil }
        let scale = CGFloat(maxPixel) / CGFloat(longest)
        let w = Int(CGFloat(image.width) * scale), h = Int(CGFloat(image.height) * scale)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    /// El rectángulo más grande con esa proporción que cabe en la imagen.
    static func largestRect(aspect: CGFloat, in size: CGSize) -> CGSize {
        if size.width / size.height > aspect {
            return CGSize(width: size.height * aspect, height: size.height)
        }
        return CGSize(width: size.width, height: size.width / aspect)
    }

    /// Mueve el rectángulo para que no se salga de la imagen.
    static func clamp(_ rect: CGRect, to size: CGSize) -> CGRect {
        var r = rect
        r.size.width = min(r.width, size.width)
        r.size.height = min(r.height, size.height)
        r.origin.x = min(max(0, r.minX), size.width - r.width)
        r.origin.y = min(max(0, r.minY), size.height - r.height)
        return r
    }

    /// Copia recortada, reducida si pasa de `maxHeight`. Es una imagen nueva: no retiene en memoria
    /// la imagen grande de la que sale (`cropping(to:)` sí lo hace).
    static func crop(_ image: CGImage, to rect: CGRect, maxHeight: Int) -> CGImage? {
        guard let cropped = image.cropping(to: rect.integral) else { return nil }
        let scale = min(1, CGFloat(maxHeight) / CGFloat(max(cropped.height, 1)))
        let w = max(1, Int((CGFloat(cropped.width) * scale).rounded()))
        let h = max(1, Int((CGFloat(cropped.height) * scale).rounded()))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    /// Recorta y escala al tamaño exacto de la pantalla.
    static func render(_ image: CGImage, crop: CGRect, to pixelSize: CGSize) -> UIImage? {
        guard let cropped = image.cropping(to: crop.integral) else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: pixelSize, format: format).image { _ in
            UIImage(cgImage: cropped).draw(in: CGRect(origin: .zero, size: pixelSize))
        }
    }
}
