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

    private let columns = [GridItem(.adaptive(minimum: 240), spacing: 16)]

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
                    LazyVGrid(columns: columns, spacing: 18) {
                        ForEach(items) { LocalCard(wallpaper: $0) }
                    }
                    .padding(20)
                    .animation(.spring(duration: 0.35), value: items)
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
                ZStack {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, dash: [10, 7]))
                        .background(Color.accentColor.opacity(0.06), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    VStack(spacing: 10) {
                        Image(systemName: "square.and.arrow.down.on.square")
                            .font(.system(size: 40, weight: .medium))
                            .symbolEffect(.bounce, value: dropTargeted)
                        Text("Suelta para importar").font(.title3.weight(.semibold))
                    }
                    .padding(.horizontal, 36)
                    .padding(.vertical, 26)
                    .glassSurface(RoundedRectangle(cornerRadius: 26, style: .continuous))
                }
                .padding(14)
                .allowsHitTesting(false)
                .transition(.opacity.combined(with: .scale(scale: 0.98)))
            }
        }
        .animation(.spring(duration: 0.3), value: dropTargeted)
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
                        .glassButton(prominent: true)
                }
            case .all:
                ContentUnavailableView {
                    Label("Tu biblioteca está vacía", systemImage: "photo.stack")
                } description: {
                    Text("Descarga fondos desde Explorar o arrastra aquí imágenes, videos y carpetas.")
                } actions: {
                    Button("Importar…") { state.showImporter = true }
                        .glassButton(prominent: true)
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

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 14, style: .continuous) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Color.clear
                .aspectRatio(16 / 10, contentMode: .fit)
                .overlay {
                    LocalImage(url: state.library.thumbnailURL(for: wallpaper))
                }
                .overlay(alignment: .topLeading) { badges }
                .overlay(alignment: .topTrailing) {
                    if hovering || wallpaper.isFavorite {
                        GlassIconButton(systemImage: wallpaper.isFavorite ? "heart.fill" : "heart",
                                        help: wallpaper.isFavorite ? "Quitar de favoritos" : "Añadir a favoritos",
                                        tint: wallpaper.isFavorite ? Color.pink : nil) {
                            state.library.toggleFavorite(wallpaper)
                        }
                        .symbolEffect(.bounce, value: wallpaper.isFavorite)
                        .padding(8)
                        .transition(.scale.combined(with: .opacity))
                    }
                }
                .overlay(alignment: .bottom) {
                    if hovering {
                        GlassGroup(spacing: 6) {
                            HStack(spacing: 6) {
                                Button { state.apply(wallpaper, to: .both) } label: {
                                    Label("Usar como fondo", systemImage: "desktopcomputer")
                                        .font(.callout.weight(.semibold))
                                }
                                .glassButton(prominent: true)
                                .help("Escritorio y pantalla de bloqueo")
                                GlassIconButton(systemImage: "lock.fill", help: "Solo en la pantalla de bloqueo") {
                                    state.apply(wallpaper, to: .lockScreen)
                                }
                            }
                        }
                        .padding(10)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .clipShape(shape)
                .overlay {
                    if isCurrent {
                        shape.strokeBorder(Color.accentColor, lineWidth: 3)
                    }
                }
                .scaleEffect(hovering ? 1.02 : 1)
                // Sin sombra en reposo: con decenas de tarjetas, las sombras encarecen el scroll.
                .shadow(color: hovering ? Color.black.opacity(0.28) : Color.clear, radius: hovering ? 16 : 0, y: hovering ? 8 : 0)

            HStack(spacing: 6) {
                Text(wallpaper.title)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let res = wallpaper.resolutionText {
                    Text(res)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 4)
        }
        .contentShape(Rectangle())
        .animation(.spring(duration: 0.3, bounce: 0.25), value: hovering)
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
        .padding(8)
    }

    private func badge(_ text: String, systemImage: String?) -> some View {
        GlassBadge(text: text, systemImage: systemImage)
    }
}
