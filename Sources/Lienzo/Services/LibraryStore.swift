import AppKit
import Observation

/// Biblioteca local: guarda los archivos en ~/Library/Application Support/Lienzo
/// y el índice en library.json.
@MainActor
@Observable
final class LibraryStore {
    struct ImportSummary {
        var added = 0
        var duplicates = 0
        var skipped: [String] = []
    }

    private(set) var items: [Wallpaper] = []

    let root: URL
    private let filesDir: URL
    private let thumbsDir: URL
    private let postersDir: URL
    private let indexURL: URL
    private let fm = FileManager.default

    init() {
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        root = support.appendingPathComponent("Lienzo", isDirectory: true)
        filesDir = root.appendingPathComponent("Wallpapers", isDirectory: true)
        thumbsDir = root.appendingPathComponent("Thumbnails", isDirectory: true)
        postersDir = root.appendingPathComponent("Posters", isDirectory: true)
        indexURL = root.appendingPathComponent("library.json")
        for dir in [filesDir, thumbsDir, postersDir] {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        load()
    }

    // MARK: - Rutas

    func fileURL(for w: Wallpaper) -> URL { filesDir.appendingPathComponent(w.fileName) }
    func thumbnailURL(for w: Wallpaper) -> URL { thumbsDir.appendingPathComponent("\(w.id.uuidString).jpg") }
    func posterURL(for w: Wallpaper) -> URL { postersDir.appendingPathComponent("\(w.id.uuidString).jpg") }

    func item(id: UUID?) -> Wallpaper? {
        guard let id else { return nil }
        return items.first { $0.id == id }
    }

    func item(sourceID: String) -> Wallpaper? { items.first { $0.sourceID == sourceID } }

    // MARK: - Altas y bajas

    @discardableResult
    func addFile(at src: URL, move: Bool, title: String, kind: WallpaperKind, source: WallpaperSource,
                 sourceID: String? = nil, sourceURL: URL? = nil, fileExtension: String? = nil,
                 tags: [String] = []) async throws -> Wallpaper {
        var w = Wallpaper(title: title, kind: kind, source: source, sourceID: sourceID, sourceURL: sourceURL, tags: tags)
        var ext = (fileExtension ?? src.pathExtension).lowercased()
        if ext.isEmpty { ext = kind == .image ? "jpg" : "mp4" }
        w.fileName = "\(w.id.uuidString).\(ext)"

        let dst = fileURL(for: w)
        if move { try fm.moveItem(at: src, to: dst) } else { try fm.copyItem(at: src, to: dst) }

        switch kind {
        case .image:
            if let size = Thumbnailer.imageThumbnail(src: dst, dst: thumbnailURL(for: w)) {
                w.width = size.width
                w.height = size.height
            }
        case .video:
            let info = await Thumbnailer.videoThumbnail(src: dst, thumb: thumbnailURL(for: w), poster: posterURL(for: w))
            w.width = info.width
            w.height = info.height
            w.duration = info.duration
        }

        items.insert(w, at: 0)
        save()
        return w
    }

    func remove(_ w: Wallpaper) {
        for url in [fileURL(for: w), thumbnailURL(for: w), posterURL(for: w)] {
            try? fm.removeItem(at: url)
            ImageCache.shared.remove(url)
        }
        items.removeAll { $0.id == w.id }
        save()
    }

    func toggleFavorite(_ w: Wallpaper) {
        guard let i = items.firstIndex(where: { $0.id == w.id }) else { return }
        items[i].isFavorite.toggle()
        save()
    }

    func rename(_ w: Wallpaper, to title: String) {
        guard let i = items.firstIndex(where: { $0.id == w.id }) else { return }
        items[i].title = title
        save()
    }

    func revealInFinder(_ w: Wallpaper) {
        NSWorkspace.shared.activateFileViewerSelecting([fileURL(for: w)])
    }

    // MARK: - Importar

    /// Importa archivos sueltos, carpetas y proyectos de video de Wallpaper Engine.
    func importURLs(_ urls: [URL]) async -> ImportSummary {
        var summary = ImportSummary()
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }

            for candidate in collectCandidates(in: url) {
                switch candidate {
                case .file(let file):
                    await importFile(file, title: nil, source: .local, tags: [], summary: &summary)
                case .wallpaperEngine(let folder):
                    await importWallpaperEngineProject(folder, summary: &summary)
                }
            }
        }
        return summary
    }

    private enum Candidate {
        case file(URL)
        case wallpaperEngine(URL)
    }

    private func collectCandidates(in url: URL) -> [Candidate] {
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return [] }
        guard isDir.boolValue else { return [.file(url)] }
        if fm.fileExists(atPath: url.appendingPathComponent("project.json").path) { return [.wallpaperEngine(url)] }

        var result: [Candidate] = []
        guard let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: [.isDirectoryKey],
                                             options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        for case let child as URL in enumerator {
            let childIsDir = (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if childIsDir {
                if fm.fileExists(atPath: child.appendingPathComponent("project.json").path) {
                    result.append(.wallpaperEngine(child))
                    enumerator.skipDescendants()
                }
            } else if MediaType.kind(for: child) != nil {
                result.append(.file(child))
            }
        }
        return result
    }

    private func importFile(_ url: URL, title: String?, source: WallpaperSource, tags: [String],
                            summary: inout ImportSummary) async {
        guard let kind = MediaType.kind(for: url) else {
            summary.skipped.append("\(url.lastPathComponent) (formato no compatible)")
            return
        }
        let sourceID = "file:\(url.standardizedFileURL.path)"
        if item(sourceID: sourceID) != nil {
            summary.duplicates += 1
            return
        }
        let name = title ?? url.deletingPathExtension().lastPathComponent
        do {
            try await addFile(at: url, move: false, title: name, kind: kind, source: source,
                              sourceID: sourceID, sourceURL: url, tags: tags)
            summary.added += 1
        } catch {
            summary.skipped.append("\(url.lastPathComponent) (\(error.localizedDescription))")
        }
    }

    /// Wallpaper Engine guarda cada fondo en una carpeta con un project.json.
    /// Los de tipo "video" son un MP4 normal y se pueden reproducir de forma nativa.
    private func importWallpaperEngineProject(_ folder: URL, summary: inout ImportSummary) async {
        struct Project: Decodable {
            let title: String?
            let type: String?
            let file: String?
            let tags: [String]?
        }
        let name = folder.lastPathComponent
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("project.json")),
              let project = try? JSONDecoder().decode(Project.self, from: data) else {
            summary.skipped.append("\(name) (project.json ilegible)")
            return
        }
        let title = project.title ?? name
        let type = project.type?.lowercased() ?? ""
        guard type == "video", let file = project.file else {
            summary.skipped.append("\(title) (tipo «\(type.isEmpty ? "desconocido" : type)» aún no compatible, solo video)")
            return
        }
        await importFile(folder.appendingPathComponent(file), title: title, source: .wallpaperEngine,
                         tags: project.tags ?? [], summary: &summary)
    }

    // MARK: - Persistencia

    private func load() {
        guard let data = try? Data(contentsOf: indexURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        items = (try? decoder.decode([Wallpaper].self, from: data)) ?? []
        // Limpia entradas cuyo archivo ya no existe.
        items.removeAll { !fm.fileExists(atPath: fileURL(for: $0).path) }
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted]
        guard let data = try? encoder.encode(items) else { return }
        try? data.write(to: indexURL, options: .atomic)
    }
}
