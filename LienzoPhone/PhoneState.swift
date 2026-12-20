import Observation
import Photos
import SwiftUI

/// Un fondo ya recortado al tamaño del iPhone.
struct SavedWallpaper: Identifiable, Codable, Hashable {
    var id = UUID()
    var title: String
    var fileName: String
    var width: Int
    var height: Int
    var sourceURL: String?
    var addedAt = Date()
}

/// Archivos de la biblioteca. Es estático para que las acciones de Atajos
/// lo puedan leer sin abrir la interfaz.
enum PhoneLibraryStorage {
    static var folder: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("Wallpapers", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static var indexURL: URL { folder.appendingPathComponent("library.json") }

    static func fileURL(for w: SavedWallpaper) -> URL { folder.appendingPathComponent(w.fileName) }

    static func load() -> [SavedWallpaper] {
        guard let data = try? Data(contentsOf: indexURL) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let items = (try? decoder.decode([SavedWallpaper].self, from: data)) ?? []
        return items.filter { FileManager.default.fileExists(atPath: fileURL(for: $0).path) }
    }

    static func save(_ items: [SavedWallpaper]) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(items) else { return }
        try? data.write(to: indexURL, options: .atomic)
    }
}

enum PhoneError: LocalizedError {
    case photosDenied
    case badImage

    var errorDescription: String? {
        switch self {
        case .photosDenied:
            return "Lienzo no tiene permiso para guardar en Fotos. Actívalo en Ajustes → Lienzo → Fotos."
        case .badImage:
            return "No se pudo leer la imagen."
        }
    }
}

@MainActor
@Observable
final class PhoneState {
    let explore = PhoneExploreModel()
    private(set) var items: [SavedWallpaper] = PhoneLibraryStorage.load()
    var toast: String?
    var errorMessage: String?

    @ObservationIgnored private var toastTask: Task<Void, Never>?

    // MARK: - Biblioteca

    @discardableResult
    func add(_ image: UIImage, title: String, sourceURL: String?) throws -> SavedWallpaper {
        guard let data = image.jpegData(compressionQuality: 0.92) else { throw PhoneError.badImage }
        let id = UUID()
        let item = SavedWallpaper(id: id, title: title, fileName: "\(id.uuidString).jpg",
                                  width: Int(image.size.width * image.scale),
                                  height: Int(image.size.height * image.scale),
                                  sourceURL: sourceURL)
        try data.write(to: PhoneLibraryStorage.fileURL(for: item), options: .atomic)
        items.insert(item, at: 0)
        PhoneLibraryStorage.save(items)
        return item
    }

    func delete(_ item: SavedWallpaper) {
        try? FileManager.default.removeItem(at: PhoneLibraryStorage.fileURL(for: item))
        items.removeAll { $0.id == item.id }
        PhoneLibraryStorage.save(items)
    }

    // MARK: - Fotos

    func saveToPhotos(_ data: Data) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw PhoneError.photosDenied }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
        }
    }

    func saveToPhotos(_ item: SavedWallpaper) async {
        do {
            let data = try Data(contentsOf: PhoneLibraryStorage.fileURL(for: item))
            try await saveToPhotos(data)
            showToast("Guardado en Fotos")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Avisos

    func showToast(_ message: String) {
        toast = message
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled else { return }
            self?.toast = nil
        }
    }
}

/// Resultados de Wallhaven pensados para el iPhone.
@MainActor
@Observable
final class PhoneExploreModel {
    enum Mode: String, CaseIterable, Identifiable {
        case portrait, landscape
        var id: String { rawValue }
        var title: String { self == .portrait ? "Verticales" : "Horizontales" }
    }

    /// Temas rápidos: búsquedas en inglés, que es como etiqueta Wallhaven.
    enum Topic: String, CaseIterable, Identifiable {
        case all, nature, landscape, space, city, minimal, abstract, dark, ocean, mountains,
             cars, architecture, animals, games
        var id: String { rawValue }

        var title: String {
            switch self {
            case .all: return "Todo"
            case .nature: return "Naturaleza"
            case .landscape: return "Paisajes"
            case .space: return "Espacio"
            case .city: return "Ciudad"
            case .minimal: return "Minimalista"
            case .abstract: return "Abstracto"
            case .dark: return "Oscuro"
            case .ocean: return "Mar"
            case .mountains: return "Montañas"
            case .cars: return "Autos"
            case .architecture: return "Arquitectura"
            case .animals: return "Animales"
            case .games: return "Videojuegos"
            }
        }

        var icon: String {
            switch self {
            case .all: return "square.grid.2x2"
            case .nature: return "leaf"
            case .landscape: return "photo"
            case .space: return "moon.stars"
            case .city: return "building.2"
            case .minimal: return "circle.lefthalf.filled"
            case .abstract: return "scribble.variable"
            case .dark: return "moon"
            case .ocean: return "water.waves"
            case .mountains: return "mountain.2"
            case .cars: return "car"
            case .architecture: return "building.columns"
            case .animals: return "pawprint"
            case .games: return "gamecontroller"
            }
        }

        var query: String {
            switch self {
            case .all: return ""
            case .nature: return "nature"
            case .landscape: return "landscape"
            case .space: return "space"
            case .city: return "city"
            case .minimal: return "minimalism"
            case .abstract: return "abstract"
            case .dark: return "dark"
            case .ocean: return "sea"
            case .mountains: return "mountains"
            case .cars: return "car"
            case .architecture: return "architecture"
            case .animals: return "animals"
            case .games: return "video games"
            }
        }
    }

    var mode: Mode = .portrait
    var topic: Topic = .all
    var text = ""
    var sorting: WallhavenQuery.Sorting = .toplist
    /// En vertical, el top de Wallhaven es casi todo anime: por defecto lo dejamos fuera.
    var animePortrait = false
    var animeLandscape = true

    /// Si se incluye anime en el modo actual.
    var includeAnime: Bool {
        get { mode == .portrait ? animePortrait : animeLandscape }
        set { if mode == .portrait { animePortrait = newValue } else { animeLandscape = newValue } }
    }
    /// Tamaño de la pantalla en píxeles; los fondos verticales deben llegar al menos a esto
    /// para verse nítidos.
    var screenPixels = CGSize(width: 1179, height: 2556)
    private(set) var items: [WallhavenItem] = []
    private(set) var isLoading = false
    var error: String?

    @ObservationIgnored private var page = 0
    @ObservationIgnored private var lastPage = 1
    @ObservationIgnored private var seed: String?
    @ObservationIgnored private var generation = 0

    private var query: WallhavenQuery {
        var q = WallhavenQuery()
        q.text = [text.trimmingCharacters(in: .whitespaces), topic.query]
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        q.sorting = sorting
        q.general = true
        q.anime = includeAnime
        q.people = false
        switch mode {
        case .portrait:
            // Ya vienen en vertical: casi no hace falta recortar.
            q.ratio = .portrait
            // Al menos la resolución de la pantalla: así no hay que ampliarlos.
            q.minResolutionOverride = "\(Int(screenPixels.width))x\(Int(screenPixels.height))"
        case .landscape:
            // Al recortar en vertical solo queda una parte: hace falta 4K para que no se vea borroso.
            q.ratio = .landscape
            q.minResolutionOverride = "3840x2160"
        }
        return q
    }

    func search() async {
        generation += 1
        page = 0
        lastPage = 1
        seed = nil
        items = []
        await load(page: 1, generation: generation)
    }

    func loadMore() async {
        guard page < lastPage, !isLoading else { return }
        await load(page: page + 1, generation: generation)
    }

    private func load(page requested: Int, generation gen: Int) async {
        isLoading = true
        error = nil
        defer { if gen == generation { isLoading = false } }
        do {
            let response = try await WallhavenClient.search(query, page: requested, seed: seed, apiKey: nil)
            guard gen == generation else { return }
            let known = Set(items.map(\.id))
            items.append(contentsOf: response.data.filter { !known.contains($0.id) })
            page = response.meta.currentPage
            lastPage = response.meta.lastPage
            seed = response.meta.seed ?? seed
        } catch is CancellationError {
            return
        } catch {
            if gen == generation { self.error = error.localizedDescription }
        }
    }

    /// Miniatura con la proporción real. Casi siempre sale de la caché, porque la
    /// cuadrícula ya la mostró, así que el editor se abre al instante con ella.
    func loadPreview(_ item: WallhavenItem) async throws -> CGImage {
        guard let url = URL(string: item.thumbs.original) else { throw PhoneError.badImage }
        let data = try await ImageDownloader.data(from: url)
        return try await ImageDownloader.decode(data)
    }

    /// Imagen completa, con progreso. La decodificación va fuera del hilo principal
    /// para que la interfaz no se congele.
    func loadFullImage(_ item: WallhavenItem, progress: @escaping @Sendable (Double) -> Void) async throws -> CGImage {
        guard let url = URL(string: item.path) else { throw PhoneError.badImage }
        let data = try await ImageDownloader.data(from: url, progress: progress)
        return try await ImageDownloader.decode(data)
    }
}

// MARK: - Descargas

enum ImageDownloader {
    static func data(from url: URL, progress: (@Sendable (Double) -> Void)? = nil) async throws -> Data {
        var request = URLRequest(url: url)
        request.setValue("Lienzo/1.0", forHTTPHeaderField: "User-Agent")
        let delegate = progress.map(ProgressDelegate.init)
        let (data, response) = try await URLSession.shared.data(for: request, delegate: delegate)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw WallhavenError.http(http.statusCode)
        }
        return data
    }

    static func decode(_ data: Data) async throws -> CGImage {
        let image = await Task.detached(priority: .userInitiated) { SmartCrop.loadImage(data: data) }.value
        guard let image else { throw PhoneError.badImage }
        return image
    }
}

/// Informa del avance de una descarga (como mucho cada 2 %).
private final class ProgressDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let onProgress: @Sendable (Double) -> Void
    private var observation: NSKeyValueObservation?
    private var lastReported = 0.0

    init(_ onProgress: @escaping @Sendable (Double) -> Void) {
        self.onProgress = onProgress
    }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        observation = task.progress.observe(\.fractionCompleted) { [weak self] progress, _ in
            guard let self else { return }
            let value = progress.fractionCompleted
            guard value - self.lastReported >= 0.02 || value >= 1 else { return }
            self.lastReported = value
            self.onProgress(value)
        }
    }
}
