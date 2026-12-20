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

/// Exploración de fondos en varias fuentes, pensada para el iPhone.
@MainActor
@Observable
final class PhoneExploreModel {
    enum Mode: String, CaseIterable, Identifiable {
        case portrait, landscape
        var id: String { rawValue }
        var title: String { self == .portrait ? "Verticales" : "Horizontales" }
    }

    /// Temas rápidos: búsquedas en inglés, que es como etiquetan casi todas las fuentes.
    enum Topic: String, CaseIterable, Identifiable {
        case all, nature, landscape, space, city, minimal, abstract, dark, ocean, mountains,
             forest, sunset, flowers, cars, architecture, animals, games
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
            case .forest: return "Bosque"
            case .sunset: return "Atardecer"
            case .flowers: return "Flores"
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
            case .forest: return "tree"
            case .sunset: return "sun.horizon"
            case .flowers: return "camera.macro"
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
            case .forest: return "forest"
            case .sunset: return "sunset"
            case .flowers: return "flowers"
            case .cars: return "car"
            case .architecture: return "architecture"
            case .animals: return "animals"
            case .games: return "video games"
            }
        }
    }

    /// Por defecto, todas las fuentes mezcladas: es donde más variedad hay en vertical.
    var source: WallpaperSourceKind = .mix
    var mode: Mode = .portrait
    var topic: Topic = .all
    var text = ""
    var sorting: WallhavenQuery.Sorting = .toplist
    /// En vertical, el top de Wallhaven es casi todo anime: por defecto lo dejamos fuera.
    var animePortrait = false
    var animeLandscape = true
    var screenPixels = CGSize(width: 1179, height: 2556)

    /// Si se incluye anime en el modo actual (Wallhaven y la mezcla).
    var includeAnime: Bool {
        get { mode == .portrait ? animePortrait : animeLandscape }
        set { if mode == .portrait { animePortrait = newValue } else { animeLandscape = newValue } }
    }

    private(set) var items: [RemoteWallpaper] = []
    private(set) var isLoading = false
    private(set) var hasMore = true
    var error: SourceError?
    var otherError: String?

    @ObservationIgnored private var cursor: String?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var emptyPagesInARow = 0

    private var request: SourceRequest {
        SourceRequest(
            orientation: mode == .portrait ? .portrait : .landscape,
            query: source.supportsSearch
                ? [text.trimmingCharacters(in: .whitespaces), topic.query].filter { !$0.isEmpty }.joined(separator: " ")
                : "",
            sorting: sorting,
            includeAnime: includeAnime,
            screenPixels: screenPixels,
            apiKeys: Self.savedKeys(),
            pinterestBoards: Pinterest.savedBoards
        )
    }

    private static func savedKeys() -> [WallpaperSourceKind: String] {
        var keys: [WallpaperSourceKind: String] = [:]
        for source in WallpaperSourceKind.allCases {
            guard let account = source.keyAccount,
                  let key = Keychain.read(account)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !key.isEmpty else { continue }
            keys[source] = key
        }
        return keys
    }

    func search() async {
        generation += 1
        cursor = nil
        hasMore = true
        emptyPagesInARow = 0
        items = []
        await load(generation: generation)
    }

    func loadMore() async {
        guard hasMore, !isLoading else { return }
        await load(generation: generation)
    }

    private func load(generation gen: Int) async {
        isLoading = true
        error = nil
        otherError = nil
        defer { if gen == generation { isLoading = false } }
        do {
            let page = try await WallpaperSources.fetch(source, request, cursor: cursor)
            guard gen == generation else { return }
            let known = Set(items.map(\.id))
            let fresh = page.items.filter { !known.contains($0.id) }
            items.append(contentsOf: fresh)
            cursor = page.next
            hasMore = page.next != nil
            // Algunas fuentes devuelven páginas sin nada que encaje (p. ej. todo horizontal):
            // seguimos buscando unas cuantas para no dejar la pantalla vacía.
            emptyPagesInARow = fresh.isEmpty ? emptyPagesInARow + 1 : 0
            if hasMore, items.count < 12, emptyPagesInARow < 4 {
                isLoading = false
                await load(generation: gen)
            }
        } catch is CancellationError {
            return
        } catch let e as SourceError {
            if gen == generation { error = e }
        } catch {
            if gen == generation { otherError = error.localizedDescription }
        }
    }

    /// Imagen completa, con progreso. La decodificación va fuera del hilo principal.
    func loadFullImage(_ item: RemoteWallpaper, progress: @escaping @Sendable (Double) -> Void) async throws -> CGImage {
        if let ping = item.downloadPingURL {
            // Unsplash pide registrar cada descarga; no hace falta esperar la respuesta.
            Task.detached(priority: .background) { _ = try? await URLSession.shared.data(from: ping) }
        }
        let data = try await ImageDownloader.data(from: item.fullURL, progress: progress)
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
