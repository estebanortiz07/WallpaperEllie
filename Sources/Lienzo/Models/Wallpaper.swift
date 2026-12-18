import Foundation
import UniformTypeIdentifiers

enum WallpaperKind: String, Codable {
    case image
    case video
}

enum WallpaperSource: String, Codable {
    case local
    case wallhaven
    case wallpaperEngine

    var title: String {
        switch self {
        case .local: return "Local"
        case .wallhaven: return "Wallhaven"
        case .wallpaperEngine: return "Wallpaper Engine"
        }
    }
}

/// Un fondo guardado en la biblioteca local de Lienzo.
struct Wallpaper: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var title: String
    /// Nombre del archivo dentro de la carpeta de la biblioteca.
    var fileName: String = ""
    var kind: WallpaperKind
    var source: WallpaperSource
    /// Identificador estable del origen para evitar duplicados (p. ej. "wallhaven:abc123").
    var sourceID: String?
    var sourceURL: URL?
    var width: Int?
    var height: Int?
    var duration: Double?
    var tags: [String] = []
    var isFavorite: Bool = false
    var addedAt: Date = Date()

    var resolutionText: String? {
        guard let width, let height else { return nil }
        return "\(width)×\(height)"
    }

    var durationText: String? {
        guard let duration, duration > 0 else { return nil }
        let s = Int(duration.rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

enum MediaType {
    static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "webp", "tif", "tiff", "bmp", "gif"]
    static let videoExtensions: Set<String> = ["mp4", "mov", "m4v"]

    static func kind(for url: URL) -> WallpaperKind? {
        let ext = url.pathExtension.lowercased()
        if imageExtensions.contains(ext) { return .image }
        if videoExtensions.contains(ext) { return .video }
        if let type = UTType(filenameExtension: ext) {
            if type.conforms(to: .image) { return .image }
            if type.conforms(to: .movie) { return .video }
        }
        return nil
    }
}

enum RotationSource: String, CaseIterable, Identifiable {
    case favorites
    case library
    case images
    case videos

    var id: String { rawValue }
    var title: String {
        switch self {
        case .favorites: return "Favoritos"
        case .library: return "Toda la biblioteca"
        case .images: return "Solo imágenes"
        case .videos: return "Solo videos"
        }
    }
}
