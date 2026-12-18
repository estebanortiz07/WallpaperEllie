import SwiftUI

enum LibraryFilter: Hashable {
    case all, favorites, videos

    var title: String {
        switch self {
        case .all: return "Biblioteca"
        case .favorites: return "Favoritos"
        case .videos: return "En vivo"
        }
    }
}

struct LibraryView: View {
    @Environment(AppState.self) private var state
    let filter: LibraryFilter

    @State private var search = ""
    @State private var dropTargeted = false
    @State private var sort: Sort = .newest

    enum Sort: String, CaseIterable, Identifiable {
        case newest, oldest, title, resolution
        var id: String { rawValue }
        var title: String {
            switch self {
            case .newest: return "Más recientes"
            case .oldest: return "Más antiguos"
            case .title: return "Nombre"
            case .resolution: return "Resolución"
            }
        }
    }

    private let columns = [GridItem(.adaptive(minimum: 220), spacing: 14)]

    private var items: [Wallpaper] {
        var result = state.library.items
        switch filter {
        case .all: break
        case .favorites: result = result.filter(\.isFavorite)
        case .videos: result = result.filter { $0.kind == .video }
        }
        if !search.isEmpty {
            result = result.filter {
                $0.title.localizedCaseInsensitiveContains(search)
                    || $0.tags.contains { $0.localizedCaseInsensitiveContains(search) }
            }
        }
        switch sort {
        case .newest: result.sort { $0.addedAt > $1.addedAt }
        case .oldest: result.sort { $0.addedAt < $1.addedAt }
        case .title: result.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .resolution: result.sort { ($0.width ?? 0) * ($0.height ?? 0) > ($1.width ?? 0) * ($1.height ?? 0) }
        }
        return result
    }

    var body: some View {
        Group {
            if items.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 14) {
                        ForEach(items) { LocalCard(wallpaper: $0) }
                    }
                    .padding(16)
                }
            }
        }
        .navigationTitle(filter.title)
        .navigationSubtitle(items.isEmpty ? "" : "\(items.count) fondos")
        .searchable(text: $search, prompt: "Buscar en tu colección")
        .toolbar {
            ToolbarItem {
                Picker("Ordenar", selection: $sort) {
                    ForEach(Sort.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.menu)
            }
            ToolbarItem {
                Button { state.showImporter = true } label: { Label("Importar", systemImage: "plus") }
                    .help("Importar imágenes, videos, carpetas o proyectos de Wallpaper Engine")
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            state.importFiles(urls)
            return true
        } isTargeted: { dropTargeted = $0 }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [10, 6]))
                    .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
                    .overlay { Label("Suelta para importar", systemImage: "square.and.arrow.down").font(.title2) }
                    .padding(10)
                    .allowsHitTesting(false)
            }
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if !search.isEmpty {
            ContentUnavailableView.search(text: search)
        } else {
            switch filter {
            case .favorites:
                ContentUnavailableView("Aún no tienes favoritos",
                                       systemImage: "heart",
                                       description: Text("Toca el corazón de cualquier fondo de tu biblioteca."))
            case .videos:
                ContentUnavailableView {
                    Label("Sin fondos en vivo", systemImage: "play.rectangle.on.rectangle")
                } description: {
                    Text("Arrastra aquí videos MP4/MOV o carpetas de proyectos de video de Wallpaper Engine.")
                } actions: {
                    Button("Importar…") { state.showImporter = true }
                }
            case .all:
                ContentUnavailableView {
                    Label("Tu biblioteca está vacía", systemImage: "photo.stack")
                } description: {
                    Text("Descarga fondos desde Explorar o arrastra aquí imágenes, videos y carpetas.")
                } actions: {
                    Button("Importar…") { state.showImporter = true }
                }
            }
        }
    }
}

struct LocalCard: View {
    @Environment(AppState.self) private var state
    let wallpaper: Wallpaper

    @State private var hovering = false
    @State private var renaming = false
    @State private var newTitle = ""

    private var isDesktop: Bool { state.currentID == wallpaper.id }
    private var isLockScreen: Bool { state.lockScreenID == wallpaper.id }
    private var isCurrent: Bool { isDesktop || isLockScreen }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Color.clear
                .aspectRatio(16 / 10, contentMode: .fit)
                .overlay {
                    LocalImage(url: state.library.thumbnailURL(for: wallpaper))
                }
                .overlay(alignment: .topLeading) { badges }
                .overlay(alignment: .topTrailing) {
                    Button { state.library.toggleFavorite(wallpaper) } label: {
                        Image(systemName: wallpaper.isFavorite ? "heart.fill" : "heart")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(wallpaper.isFavorite ? .pink : .white)
                            .frame(width: 28, height: 28)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .padding(6)
                    .opacity(hovering || wallpaper.isFavorite ? 1 : 0)
                }
                .overlay {
                    if hovering {
                        HStack(spacing: 6) {
                            Button { state.apply(wallpaper, to: .both) } label: {
                                Label("Usar como fondo", systemImage: "desktopcomputer")
                                    .font(.callout.weight(.medium))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(.regularMaterial, in: Capsule())
                            }
                            .help("Escritorio y pantalla de bloqueo")
                            Button { state.apply(wallpaper, to: .lockScreen) } label: {
                                Image(systemName: "lock.fill")
                                    .font(.callout.weight(.medium))
                                    .frame(width: 32, height: 32)
                                    .background(.regularMaterial, in: Circle())
                            }
                            .help("Solo en la pantalla de bloqueo")
                        }
                        .buttonStyle(.plain)
                        .transition(.opacity)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay {
                    if isCurrent {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.accentColor, lineWidth: 3)
                    }
                }
                .shadow(color: .black.opacity(hovering ? 0.25 : 0.08), radius: hovering ? 10 : 3, y: 2)

            HStack(spacing: 6) {
                Text(wallpaper.title)
                    .font(.callout)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let res = wallpaper.resolutionText {
                    Text(res)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .contentShape(Rectangle())
        .animation(.easeOut(duration: 0.15), value: hovering)
        .onHover { hovering = $0 }
        .onTapGesture(count: 2) { state.apply(wallpaper) }
        .contextMenu {
            ApplyMenuItems { state.apply(wallpaper, to: $0) }
            Divider()
            Button(wallpaper.isFavorite ? "Quitar de favoritos" : "Añadir a favoritos") {
                state.library.toggleFavorite(wallpaper)
            }
            Button("Renombrar…") {
                newTitle = wallpaper.title
                renaming = true
            }
            Button("Mostrar en Finder") { state.library.revealInFinder(wallpaper) }
            if let url = wallpaper.sourceURL, wallpaper.source == .wallhaven {
                Link("Abrir en wallhaven.cc", destination: url)
            }
            Divider()
            Button("Eliminar de la biblioteca", role: .destructive) { state.remove(wallpaper) }
        }
        .alert("Renombrar fondo", isPresented: $renaming) {
            TextField("Nombre", text: $newTitle)
            Button("Guardar") { state.library.rename(wallpaper, to: newTitle) }
            Button("Cancelar", role: .cancel) {}
        }
    }

    private var badges: some View {
        HStack(spacing: 4) {
            if isDesktop && isLockScreen == false && state.hasSeparateLockScreen {
                badge("Escritorio", systemImage: "menubar.dock.rectangle")
            } else if isDesktop {
                badge("En uso", systemImage: "checkmark")
            }
            if isLockScreen { badge("Bloqueo", systemImage: "lock.fill") }
            if wallpaper.kind == .video {
                badge(wallpaper.durationText ?? "Video", systemImage: "play.fill")
            }
            if wallpaper.source == .wallpaperEngine { badge("WE", systemImage: nil) }
        }
        .padding(6)
    }

    private func badge(_ text: String, systemImage: String?) -> some View {
        HStack(spacing: 3) {
            if let systemImage { Image(systemName: systemImage) }
            Text(text)
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(.black.opacity(0.55), in: Capsule())
    }
}
