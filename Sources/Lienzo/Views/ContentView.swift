import SwiftUI

enum SidebarItem: String, CaseIterable, Identifiable, Hashable {
    case explore, library, favorites, videos

    var id: String { rawValue }
    var title: String {
        switch self {
        case .explore: return "Explorar Wallhaven"
        case .library: return "Biblioteca"
        case .favorites: return "Favoritos"
        case .videos: return "En vivo"
        }
    }
    var icon: String {
        switch self {
        case .explore: return "sparkle.magnifyingglass"
        case .library: return "photo.stack"
        case .favorites: return "heart"
        case .videos: return "play.rectangle.on.rectangle"
        }
    }
}

struct ContentView: View {
    @Environment(AppState.self) private var state
    @State private var selection: SidebarItem? = .explore

    var body: some View {
        @Bindable var state = state
        NavigationSplitView {
            List(selection: $selection) {
                Section("Descubrir") {
                    row(.explore)
                }
                Section("Mi colección") {
                    row(.library)
                    row(.favorites)
                    row(.videos)
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 220)
            .safeAreaInset(edge: .bottom) { CurrentWallpaperFooter() }
        } detail: {
            switch selection ?? .explore {
            case .explore: ExploreView()
            case .library: LibraryView(filter: .all)
            case .favorites: LibraryView(filter: .favorites)
            case .videos: LibraryView(filter: .videos)
            }
        }
        .fileImporter(isPresented: $state.showImporter,
                      allowedContentTypes: [.image, .movie, .folder],
                      allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { state.importFiles(urls) }
        }
        .alert("Aviso", isPresented: Binding(
            get: { state.errorMessage != nil },
            set: { if !$0 { state.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(state.errorMessage ?? "")
        }
        .overlay(alignment: .bottom) { ToastView() }
    }

    private func row(_ item: SidebarItem) -> some View {
        NavigationLink(value: item) {
            Label(item.title, systemImage: item.icon)
                .badge(badge(for: item))
        }
    }

    private func badge(for item: SidebarItem) -> Int {
        let items = state.library.items
        switch item {
        case .explore: return 0
        case .library: return items.count
        case .favorites: return items.filter(\.isFavorite).count
        case .videos: return items.filter { $0.kind == .video }.count
        }
    }
}

/// El fondo actual y los controles rápidos, en una tarjeta de cristal al pie del sidebar.
struct CurrentWallpaperFooter: View {
    @Environment(AppState.self) private var state

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if state.hasSeparateLockScreen {
                HStack(spacing: 8) {
                    preview(state.current, label: "Escritorio", icon: "menubar.dock.rectangle")
                    preview(state.lockScreenWallpaper, label: "Bloqueo", icon: "lock.fill")
                }
                Button("Usar el mismo en ambos") { state.unifyLockScreen() }
                    .buttonStyle(.link)
                    .font(.caption)
            } else if let current = state.current {
                LocalImage(url: state.library.thumbnailURL(for: current))
                    .aspectRatio(16 / 10, contentMode: .fit)
                    .overlay(alignment: .bottomLeading) {
                        Text(current.title)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.5), radius: 4)
                            .padding(8)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .id(current.id)
                    .transition(.opacity)
            } else {
                Label("Sin fondo de Lienzo activo", systemImage: "photo")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 60)
            }
            GlassGroup(spacing: 6) {
                HStack(spacing: 6) {
                    Button { state.next() } label: {
                        Label("Siguiente", systemImage: "forward.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .glassButton(prominent: true)
                    .help("Siguiente fondo (⇧⌘N)")
                    if state.desktop.isLive {
                        Button { state.togglePause() } label: {
                            Image(systemName: state.desktop.userPaused ? "play.fill" : "pause.fill")
                                .contentTransition(.symbolEffect(.replace))
                        }
                        .glassButton()
                        .help(state.desktop.userPaused ? "Reanudar video" : "Pausar video")
                    }
                    SettingsLink { Image(systemName: "gearshape") }
                        .glassButton()
                        .help("Ajustes")
                }
            }
            .controlSize(.regular)
        }
        .padding(10)
        .glassSurface(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
        .animation(.smooth(duration: 0.35), value: state.currentID)
    }

    private func preview(_ w: Wallpaper?, label: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Group {
                if let w {
                    LocalImage(url: state.library.thumbnailURL(for: w))
                } else {
                    // Fondo de macOS anterior a Lienzo.
                    Rectangle().fill(.quaternary)
                        .overlay { Image(systemName: "photo").foregroundStyle(.secondary) }
                }
            }
            .frame(height: 56)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            Label(label, systemImage: icon)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .help(w?.title ?? "Fondo anterior de macOS")
    }
}

struct ToastView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        Group {
            if state.isImporting {
                label { ProgressView().controlSize(.small); Text("Importando…") }
            } else if let toast = state.toast {
                label { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green); Text(toast) }
            }
        }
        .animation(.spring(duration: 0.4, bounce: 0.3), value: state.toast)
        .animation(.spring(duration: 0.4, bounce: 0.3), value: state.isImporting)
        .padding(.bottom, 22)
    }

    private func label<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        HStack(spacing: 8, content: content)
            .font(.callout.weight(.medium))
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .glassSurface(Capsule())
            .shadow(color: .black.opacity(0.15), radius: 12, y: 4)
            .transition(.move(edge: .bottom).combined(with: .opacity).combined(with: .scale(scale: 0.9)))
    }
}

/// Imagen local cargada fuera del hilo principal y cacheada.
struct LocalImage: View {
    let url: URL
    @State private var image: NSImage?

    var body: some View {
        Color.clear
            .overlay {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .transition(.opacity)
                } else {
                    Rectangle().fill(.quaternary)
                }
            }
            .clipped()
            .task(id: url) {
                if let hit = ImageCache.shared.cached(url) {
                    image = hit
                    return
                }
                let loaded = await ImageCache.shared.image(for: url)
                withAnimation(.easeOut(duration: 0.2)) { image = loaded }
            }
    }
}

/// Panel de la barra de menús: el fondo actual y los controles, en cristal.
struct MenuBarView: View {
    @Environment(AppState.self) private var state
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        @Bindable var state = state
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Lienzo").font(.headline)
                Spacer()
                SettingsLink { Image(systemName: "gearshape") }
                    .buttonStyle(.borderless)
                    .help("Ajustes")
            }

            if state.hasSeparateLockScreen {
                HStack(spacing: 8) {
                    thumb(state.current, label: "Escritorio", icon: "menubar.dock.rectangle")
                    thumb(state.lockScreenWallpaper, label: "Bloqueo", icon: "lock.fill")
                }
                Button("Usar el mismo en escritorio y bloqueo") { state.unifyLockScreen() }
                    .buttonStyle(.link)
                    .font(.caption)
            } else {
                thumb(state.current, label: state.current?.title ?? "Sin fondo de Lienzo", icon: "photo")
            }

            GlassGroup(spacing: 6) {
                HStack(spacing: 6) {
                    Button { state.next() } label: {
                        Label("Siguiente fondo", systemImage: "forward.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .glassButton(prominent: true)
                    if state.desktop.isLive {
                        Button { state.togglePause() } label: {
                            Image(systemName: state.desktop.userPaused ? "play.fill" : "pause.fill")
                                .contentTransition(.symbolEffect(.replace))
                        }
                        .glassButton()
                        .help(state.desktop.userPaused ? "Reanudar video" : "Pausar video")
                        Button { state.muteVideos.toggle() } label: {
                            Image(systemName: state.muteVideos ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                .contentTransition(.symbolEffect(.replace))
                        }
                        .glassButton()
                        .help(state.muteVideos ? "Activar sonido" : "Silenciar")
                    }
                }
            }
            .controlSize(.large)

            Picker(selection: $state.rotationMinutes) {
                ForEach(RotationOption.all, id: \.minutes) { Text($0.title).tag($0.minutes) }
            } label: {
                Label("Rotación", systemImage: "arrow.triangle.2.circlepath")
            }
            .pickerStyle(.menu)

            Divider()

            HStack {
                Button("Abrir Lienzo") {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                Spacer()
                Button("Salir") { NSApp.terminate(nil) }
                    .keyboardShortcut("q")
            }
            .buttonStyle(.borderless)
        }
        .padding(14)
        .frame(width: 300)
    }

    private func thumb(_ w: Wallpaper?, label: String, icon: String) -> some View {
        Group {
            if let w {
                LocalImage(url: state.library.thumbnailURL(for: w))
            } else {
                Rectangle().fill(.quaternary)
                    .overlay { Image(systemName: "photo").font(.title2).foregroundStyle(.secondary) }
            }
        }
        .aspectRatio(16 / 10, contentMode: .fit)
        .overlay(alignment: .bottomLeading) {
            Label(label, systemImage: icon)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .glassSurface(Capsule())
                .padding(6)
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .help(w?.title ?? "Fondo anterior de macOS")
    }
}

struct RotationOption {
    let minutes: Int
    let title: String

    static let all: [RotationOption] = [
        .init(minutes: 0, title: "Desactivada"),
        .init(minutes: 5, title: "Cada 5 minutos"),
        .init(minutes: 15, title: "Cada 15 minutos"),
        .init(minutes: 30, title: "Cada 30 minutos"),
        .init(minutes: 60, title: "Cada hora"),
        .init(minutes: 180, title: "Cada 3 horas"),
        .init(minutes: 1440, title: "Cada día"),
    ]
}
