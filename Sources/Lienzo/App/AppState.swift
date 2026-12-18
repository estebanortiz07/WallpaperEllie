import AppKit
import Observation
import ServiceManagement

/// Estado global de la app: biblioteca, escritorio, rotación y preferencias.
@MainActor
@Observable
final class AppState {
    static let shared = AppState()

    let library = LibraryStore()
    let desktop = DesktopController()
    let explore = ExploreModel()

    var showImporter = false
    var isImporting = false
    var errorMessage: String?
    var toast: String?
    /// IDs de Wallhaven que se están descargando.
    var downloading: Set<String> = []

    var currentID: UUID? {
        didSet { defaults.set(currentID?.uuidString, forKey: Keys.current) }
    }

    /// Minutos entre cambios automáticos; 0 = desactivado.
    var rotationMinutes: Int {
        didSet { defaults.set(rotationMinutes, forKey: Keys.rotation); scheduleRotation() }
    }

    var rotationSource: RotationSource {
        didSet { defaults.set(rotationSource.rawValue, forKey: Keys.rotationSource) }
    }

    var shuffle: Bool {
        didSet { defaults.set(shuffle, forKey: Keys.shuffle) }
    }

    var muteVideos: Bool {
        didSet { defaults.set(muteVideos, forKey: Keys.mute); desktop.isMuted = muteVideos }
    }

    var pauseOnBattery: Bool {
        didSet { defaults.set(pauseOnBattery, forKey: Keys.battery); desktop.pauseOnBattery = pauseOnBattery }
    }

    private(set) var wallhavenAPIKey: String

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                errorMessage = "No se pudo cambiar el inicio automático: \(error.localizedDescription)"
            }
        }
    }

    var current: Wallpaper? { library.item(id: currentID) }

    private let defaults = UserDefaults.standard
    @ObservationIgnored private var rotationTimer: Timer?
    @ObservationIgnored private var toastTask: Task<Void, Never>?

    private enum Keys {
        static let current = "currentWallpaperID"
        static let rotation = "rotationMinutes"
        static let rotationSource = "rotationSource"
        static let shuffle = "shuffle"
        static let mute = "muteVideos"
        static let battery = "pauseOnBattery"
        static let apiKey = "wallhavenAPIKey"
    }

    private init() {
        let d = UserDefaults.standard
        d.register(defaults: [Keys.mute: true, Keys.battery: true, Keys.shuffle: true])
        currentID = d.string(forKey: Keys.current).flatMap(UUID.init(uuidString:))
        rotationMinutes = d.integer(forKey: Keys.rotation)
        rotationSource = RotationSource(rawValue: d.string(forKey: Keys.rotationSource) ?? "") ?? .favorites
        shuffle = d.bool(forKey: Keys.shuffle)
        muteVideos = d.bool(forKey: Keys.mute)
        pauseOnBattery = d.bool(forKey: Keys.battery)
        wallhavenAPIKey = Keychain.read(Keys.apiKey) ?? ""
        desktop.isMuted = muteVideos
        desktop.pauseOnBattery = pauseOnBattery
    }

    func restoreOnLaunch() {
        // Las imágenes las recuerda macOS; los videos hay que volver a montarlos.
        if let current, current.kind == .video { apply(current) }
        scheduleRotation()
    }

    // MARK: - Aplicar fondos

    func apply(_ w: Wallpaper) {
        let url = library.fileURL(for: w)
        do {
            switch w.kind {
            case .image: try desktop.setStatic(url)
            case .video: try desktop.setLive(url, poster: library.posterURL(for: w))
            }
            currentID = w.id
        } catch {
            errorMessage = "No se pudo aplicar el fondo: \(error.localizedDescription)"
        }
    }

    func next() {
        let pool = rotationPool()
        guard !pool.isEmpty else {
            showToast(rotationSource == .favorites ? "Marca algunos favoritos para rotar" : "Tu biblioteca está vacía")
            return
        }
        let candidate: Wallpaper?
        if shuffle {
            candidate = pool.filter { $0.id != currentID }.randomElement() ?? pool.first
        } else {
            let index = pool.firstIndex { $0.id == currentID }.map { ($0 + 1) % pool.count } ?? 0
            candidate = pool[index]
        }
        if let candidate { apply(candidate) }
    }

    func togglePause() { desktop.setUserPaused(!desktop.userPaused) }

    func remove(_ w: Wallpaper) {
        if w.id == currentID {
            if w.kind == .video { desktop.stopLive() }
            currentID = nil
        }
        library.remove(w)
    }

    private func rotationPool() -> [Wallpaper] {
        let items = library.items
        switch rotationSource {
        case .favorites: return items.filter(\.isFavorite)
        case .library: return items
        case .images: return items.filter { $0.kind == .image }
        case .videos: return items.filter { $0.kind == .video }
        }
    }

    private func scheduleRotation() {
        rotationTimer?.invalidate()
        rotationTimer = nil
        guard rotationMinutes > 0 else { return }
        rotationTimer = Timer.scheduledTimer(withTimeInterval: TimeInterval(rotationMinutes * 60), repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.next() }
        }
    }

    // MARK: - Wallhaven

    func saveAPIKey(_ key: String) {
        wallhavenAPIKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        Keychain.write(wallhavenAPIKey, for: Keys.apiKey)
        showToast(wallhavenAPIKey.isEmpty ? "API key eliminada" : "API key guardada en el Llavero")
    }

    func download(_ item: WallhavenItem, apply shouldApply: Bool) async {
        let sourceID = "wallhaven:\(item.id)"
        if let existing = library.item(sourceID: sourceID) {
            if shouldApply { apply(existing) } else { showToast("Ya está en tu biblioteca") }
            return
        }
        guard !downloading.contains(item.id) else { return }
        downloading.insert(item.id)
        defer { downloading.remove(item.id) }

        do {
            let tmp = try await WallhavenClient.download(item)
            let w = try await library.addFile(
                at: tmp, move: true, title: "Wallhaven \(item.id)", kind: .image, source: .wallhaven,
                sourceID: sourceID, sourceURL: URL(string: item.url), fileExtension: item.fileExtension,
                tags: [item.category].compactMap { $0 }
            )
            if shouldApply { apply(w) } else { showToast("Guardado en tu biblioteca") }
        } catch {
            errorMessage = "No se pudo descargar: \(error.localizedDescription)"
        }
    }

    // MARK: - Importar

    func importFiles(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        isImporting = true
        Task {
            let summary = await library.importURLs(urls)
            isImporting = false
            var parts: [String] = []
            parts.append(summary.added == 1 ? "1 fondo importado" : "\(summary.added) fondos importados")
            if summary.duplicates > 0 { parts.append("\(summary.duplicates) ya existían") }
            showToast(parts.joined(separator: " · "))
            if !summary.skipped.isEmpty {
                let list = summary.skipped.prefix(8).joined(separator: "\n• ")
                let more = summary.skipped.count > 8 ? "\n…y \(summary.skipped.count - 8) más" : ""
                errorMessage = "Se omitieron algunos elementos:\n• \(list)\(more)"
            }
        }
    }

    func showLibraryFolder() {
        NSWorkspace.shared.open(library.root)
    }

    // MARK: - Avisos

    func showToast(_ message: String) {
        toast = message
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled else { return }
            self?.toast = nil
        }
    }
}

/// Resultados del explorador de Wallhaven (se conservan al cambiar de sección).
@MainActor
@Observable
final class ExploreModel {
    var query = WallhavenQuery()
    private(set) var items: [WallhavenItem] = []
    private(set) var isLoading = false
    private(set) var total = 0
    var error: String?

    @ObservationIgnored private var page = 0
    @ObservationIgnored private var lastPage = 1
    @ObservationIgnored private var seed: String?
    @ObservationIgnored private var generation = 0

    var canLoadMore: Bool { page < lastPage }

    func search(apiKey: String) async {
        generation += 1
        page = 0
        lastPage = 1
        seed = nil
        items = []
        await load(page: 1, generation: generation, apiKey: apiKey)
    }

    func loadMore(apiKey: String) async {
        guard canLoadMore, !isLoading else { return }
        await load(page: page + 1, generation: generation, apiKey: apiKey)
    }

    private func load(page requested: Int, generation gen: Int, apiKey: String) async {
        isLoading = true
        error = nil
        defer { if gen == generation { isLoading = false } }
        do {
            let response = try await WallhavenClient.search(query, page: requested, seed: seed, apiKey: apiKey)
            guard gen == generation else { return } // llegó una búsqueda más nueva
            let known = Set(items.map(\.id))
            items.append(contentsOf: response.data.filter { !known.contains($0.id) })
            page = response.meta.currentPage
            lastPage = response.meta.lastPage
            total = response.meta.total
            seed = response.meta.seed ?? seed
        } catch is CancellationError {
            return
        } catch {
            if gen == generation { self.error = error.localizedDescription }
        }
    }
}
