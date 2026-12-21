import AppKit
import Observation
import ServiceManagement

/// Dónde se aplica un fondo.
enum ApplyTarget {
    /// Escritorio y pantalla de bloqueo.
    case both
    /// Solo el escritorio; la pantalla de bloqueo conserva su fondo.
    case desktop
    /// Solo la pantalla de bloqueo; el escritorio conserva su fondo.
    case lockScreen
}

/// Referencia a un fondo: uno de la biblioteca o un archivo externo
/// (por ejemplo, el fondo que tenía macOS antes de usar Lienzo).
enum WallpaperRef: Equatable {
    case library(UUID)
    case file(URL)

    init?(storage: String?) {
        guard let storage else { return nil }
        if storage.hasPrefix("id:"), let id = UUID(uuidString: String(storage.dropFirst(3))) {
            self = .library(id)
        } else if storage.hasPrefix("file:") {
            self = .file(URL(fileURLWithPath: String(storage.dropFirst(5))))
        } else {
            return nil
        }
    }

    var storage: String {
        switch self {
        case .library(let id): return "id:\(id.uuidString)"
        case .file(let url): return "file:\(url.path)"
        }
    }
}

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

    /// Fondo del escritorio.
    private(set) var desktopRef: WallpaperRef? {
        didSet { defaults.set(desktopRef?.storage, forKey: Keys.desktop) }
    }

    /// Fondo de la pantalla de bloqueo; `nil` = el mismo que el escritorio.
    private(set) var lockRef: WallpaperRef? {
        didSet { defaults.set(lockRef?.storage, forKey: Keys.lock) }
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

    var currentID: UUID? {
        if case .library(let id) = desktopRef { return id }
        return nil
    }

    var lockScreenID: UUID? {
        if case .library(let id) = lockRef { return id }
        return nil
    }

    var current: Wallpaper? { library.item(id: currentID) }
    var lockScreenWallpaper: Wallpaper? { library.item(id: lockScreenID) }
    var hasSeparateLockScreen: Bool { lockRef != nil }

    private let defaults = UserDefaults.standard
    @ObservationIgnored private var rotationTimer: Timer?
    @ObservationIgnored private var toastTask: Task<Void, Never>?

    private enum Keys {
        static let legacyCurrent = "currentWallpaperID"
        static let desktop = "desktopWallpaper"
        static let lock = "lockScreenWallpaper"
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
        if let legacy = d.string(forKey: Keys.legacyCurrent).flatMap(UUID.init(uuidString:)) {
            desktopRef = .library(legacy)
            d.removeObject(forKey: Keys.legacyCurrent)
            d.set(WallpaperRef.library(legacy).storage, forKey: Keys.desktop)
        } else {
            desktopRef = WallpaperRef(storage: d.string(forKey: Keys.desktop))
        }
        lockRef = WallpaperRef(storage: d.string(forKey: Keys.lock))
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
        // Las imágenes las recuerda macOS; la capa de Lienzo (videos o un escritorio
        // distinto de la pantalla de bloqueo) hay que volver a montarla.
        if desktopRef != nil || lockRef != nil { refreshDesktop(touchSystem: false) }
        scheduleRotation()
    }

    // MARK: - Aplicar fondos

    func apply(_ w: Wallpaper, to target: ApplyTarget = .both) {
        let ref = WallpaperRef.library(w.id)
        switch target {
        case .both:
            desktopRef = ref
            lockRef = nil
        case .desktop:
            // La pantalla de bloqueo se queda con lo que mostraba hasta ahora.
            if lockRef == nil { lockRef = desktopRef ?? DesktopController.systemDesktopURL().map(WallpaperRef.file) }
            desktopRef = ref
        case .lockScreen:
            // El escritorio se queda con lo que mostraba hasta ahora.
            if desktopRef == nil { desktopRef = DesktopController.systemDesktopURL().map(WallpaperRef.file) }
            lockRef = ref
        }
        if lockRef == desktopRef { lockRef = nil }
        refreshDesktop()
    }

    /// Vuelve a usar el mismo fondo en la pantalla de bloqueo que en el escritorio.
    func unifyLockScreen() {
        lockRef = nil
        refreshDesktop()
    }

    private struct Resolved {
        let url: URL
        let kind: WallpaperKind
        /// Imagen fija: el propio archivo, o el póster si es un video.
        let still: URL
    }

    private func resolve(_ ref: WallpaperRef?) -> Resolved? {
        switch ref {
        case .library(let id):
            guard let w = library.item(id: id) else { return nil }
            let url = library.fileURL(for: w)
            return Resolved(url: url, kind: w.kind, still: w.kind == .video ? library.posterURL(for: w) : url)
        case .file(let url):
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            return Resolved(url: url, kind: .image, still: url)
        case nil:
            return nil
        }
    }

    /// Lleva el escritorio al estado de `desktopRef` y `lockRef`.
    private func refreshDesktop(touchSystem: Bool = true) {
        let desk = resolve(desktopRef)
        let lock = resolve(lockRef)
        let system: URL?
        let overlay: DesktopController.Overlay?

        switch (desk, lock) {
        case let (d?, l?):
            // Pantalla de bloqueo = fondo del sistema; escritorio = capa de Lienzo.
            system = l.still
            overlay = d.kind == .video ? .video(d.url) : .image(d.url)
        case let (d?, nil):
            system = d.still
            overlay = d.kind == .video ? .video(d.url) : nil
        case let (nil, l?):
            system = l.still
            overlay = nil
        case (nil, nil):
            system = nil
            overlay = nil
        }

        do {
            try desktop.show(system: touchSystem ? system : nil, overlay: overlay)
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
        // La rotación cambia el escritorio. Si la pantalla de bloqueo tiene un fondo
        // propio, lo respeta; si no, ambas siguen cambiando juntas.
        if let candidate { apply(candidate, to: hasSeparateLockScreen ? .desktop : .both) }
    }

    func togglePause() { desktop.setUserPaused(!desktop.userPaused) }

    func remove(_ w: Wallpaper) {
        let ref = WallpaperRef.library(w.id)
        let affected = desktopRef == ref || lockRef == ref
        if desktopRef == ref { desktopRef = lockRef; lockRef = nil }
        if lockRef == ref { lockRef = nil }
        library.remove(w)
        if affected { refreshDesktop() }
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

    /// - Parameter target: dónde aplicarlo al terminar; `nil` = solo guardar.
    func download(_ item: WallhavenItem, applyTo target: ApplyTarget?) async {
        let sourceID = "wallhaven:\(item.id)"
        if let existing = library.item(sourceID: sourceID) {
            if let target { apply(existing, to: target) } else { showToast("Ya está en tu biblioteca") }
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
            if let target { apply(w, to: target) } else { showToast("Guardado en tu biblioteca") }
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
    /// Una búsqueda de texto no dio nada con los filtros elegidos y se repitió sin ellos.
    private(set) var broadened = false

    @ObservationIgnored private var page = 0
    @ObservationIgnored private var lastPage = 1
    @ObservationIgnored private var seed: String?
    @ObservationIgnored private var generation = 0

    var canLoadMore: Bool { page < lastPage }

    var hasText: Bool { !query.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Los filtros son los de siempre (sin contar el texto buscado).
    var filtersAreDefault: Bool {
        var q = query
        q.text = ""
        return q == WallhavenQuery()
    }

    func resetFilters() {
        let text = query.text
        query = WallhavenQuery()
        query.text = text
    }

    /// La misma búsqueda con todo abierto: cualquier resolución, proporción y categoría, por relevancia.
    private var broadQuery: WallhavenQuery {
        var q = query
        q.sorting = .relevance
        q.minResolution = .any
        q.minResolutionOverride = nil
        q.ratio = .any
        q.general = true
        q.anime = true
        q.people = true
        return q
    }

    private var activeQuery: WallhavenQuery { broadened ? broadQuery : query }

    func search(apiKey: String) async {
        generation += 1
        let gen = generation
        page = 0
        lastPage = 1
        seed = nil
        total = 0
        broadened = false
        items = []
        await load(page: 1, generation: gen, apiKey: apiKey)
        // Tema poco común: antes de enseñar «sin resultados», se busca en todo Wallhaven.
        if gen == generation, !Task.isCancelled, items.isEmpty, error == nil, hasText, broadQuery != query {
            broadened = true
            await load(page: 1, generation: gen, apiKey: apiKey)
            if gen == generation, items.isEmpty { broadened = false }
        }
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
            let response = try await WallhavenClient.search(activeQuery, page: requested, seed: seed, apiKey: apiKey)
            guard gen == generation else { return } // llegó una búsqueda más nueva
            let known = Set(items.map(\.id))
            items.append(contentsOf: response.data.filter { !known.contains($0.id) })
            page = response.meta.currentPage
            lastPage = response.meta.lastPage
            total = response.meta.total
            seed = response.meta.seed ?? seed
        } catch is CancellationError {
            return
        } catch let e as URLError where e.code == .cancelled {
            return
        } catch {
            if gen == generation { self.error = error.localizedDescription }
        }
    }
}
