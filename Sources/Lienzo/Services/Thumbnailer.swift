import AppKit
import AVFoundation
import ImageIO
import UniformTypeIdentifiers

/// Genera miniaturas (para la cuadrícula) y pósters (fotograma a resolución completa de los videos).
enum Thumbnailer {
    struct VideoInfo {
        var width: Int?
        var height: Int?
        var duration: Double?
    }

    /// Crea una miniatura JPEG y devuelve las dimensiones originales de la imagen.
    @discardableResult
    static func imageThumbnail(src: URL, dst: URL, maxPixel: Int = 720) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithURL(src as CFURL, nil) else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        if let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
            writeJPEG(thumb, to: dst)
        }
        guard let w = props?[kCGImagePropertyPixelWidth] as? Int,
              let h = props?[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return (w, h)
    }

    /// Crea miniatura y póster de un video, y devuelve su tamaño y duración.
    static func videoThumbnail(src: URL, thumb: URL, poster: URL) async -> VideoInfo {
        let asset = AVURLAsset(url: src)
        var info = VideoInfo()
        if let track = try? await asset.loadTracks(withMediaType: .video).first,
           let size = try? await track.load(.naturalSize),
           let transform = try? await track.load(.preferredTransform) {
            let r = CGRect(origin: .zero, size: size).applying(transform)
            info.width = Int(abs(r.width))
            info.height = Int(abs(r.height))
        }
        if let duration = try? await asset.load(.duration) {
            info.duration = duration.seconds.isFinite ? duration.seconds : nil
        }

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        let time = CMTime(seconds: min(1, (info.duration ?? 2) / 2), preferredTimescale: 600)
        if let frame = try? await generator.image(at: time).image {
            writeJPEG(frame, to: poster, quality: 0.92)
            if let thumbImage = downscale(frame, maxPixel: 720) { writeJPEG(thumbImage, to: thumb) }
        }
        return info
    }

    private static func downscale(_ image: CGImage, maxPixel: Int) -> CGImage? {
        let scale = min(1, CGFloat(maxPixel) / CGFloat(max(image.width, image.height)))
        let w = Int(CGFloat(image.width) * scale), h = Int(CGFloat(image.height) * scale)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    static func writeJPEG(_ image: CGImage, to url: URL, quality: Double = 0.82) {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        CGImageDestinationFinalize(dest)
    }
}

/// Caché en memoria de miniaturas locales, ya decodificadas (no al dibujarlas en el hilo principal).
@MainActor
final class ImageCache {
    static let shared = ImageCache()
    private let cache: NSCache<NSURL, NSImage> = {
        let c = NSCache<NSURL, NSImage>()
        c.countLimit = 600
        return c
    }()

    func cached(_ url: URL) -> NSImage? { cache.object(forKey: url as NSURL) }

    func image(for url: URL) async -> NSImage? {
        if let cached = cached(url) { return cached }
        let image = await Task.detached(priority: .utility) { () -> NSImage? in
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: 900,
            ]
            guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
            return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        }.value
        guard let image else { return nil }
        cache.setObject(image, forKey: url as NSURL)
        return image
    }

    func remove(_ url: URL) { cache.removeObject(forKey: url as NSURL) }
}
