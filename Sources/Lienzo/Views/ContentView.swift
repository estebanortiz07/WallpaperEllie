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

/// Muestra el fondo actual y los controles rápidos en la parte baja del sidebar.
struct CurrentWallpaperFooter: View {
    @Environment(AppState.self) private var state

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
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
                    .frame(height: 96)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                Text(current.title)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
            } else {
                Text("Sin fondo de Lienzo activo")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Button { state.next() } label: { Label("Siguiente", systemImage: "forward.fill") }
                if state.desktop.isLive {
                    Button { state.togglePause() } label: {
                        Image(systemName: state.desktop.userPaused ? "play.fill" : "pause.fill")
                    }
                    .help(state.desktop.userPaused ? "Reanudar video" : "Pausar video")
                }
                Spacer()
                SettingsLink { Image(systemName: "gearshape") }
                    .help("Ajustes")
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
    }

    private func preview(_ w: Wallpaper?, label: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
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
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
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
        .animation(.spring(duration: 0.3), value: state.toast)
        .animation(.spring(duration: 0.3), value: state.isImporting)
        .padding(.bottom, 18)
    }

    private func label<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        HStack(spacing: 8, content: content)
            .font(.callout)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.regularMaterial, in: Capsule())
            .shadow(radius: 8, y: 2)
            .transition(.move(edge: .bottom).combined(with: .opacity))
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
                } else {
                    Rectangle().fill(.quaternary)
                }
            }
            .clipped()
            .task(id: url) { image = await ImageCache.shared.image(for: url) }
    }
}

struct MenuBarView: View {
    @Environment(AppState.self) private var state
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if let current = state.current {
            Text(state.hasSeparateLockScreen ? "Escritorio: \(current.title)" : current.title)
        }
        if let lock = state.lockScreenWallpaper {
            Text("Bloqueo: \(lock.title)")
        }
        if state.hasSeparateLockScreen {
            Button("Usar el mismo fondo en escritorio y bloqueo") { state.unifyLockScreen() }
        }
        Button("Siguiente fondo") { state.next() }
        if state.desktop.isLive {
            Button(state.desktop.userPaused ? "Reanudar video" : "Pausar video") { state.togglePause() }
            Button(state.muteVideos ? "Activar sonido" : "Silenciar") { state.muteVideos.toggle() }
        }
        Menu("Rotación automática") {
            ForEach(RotationOption.all, id: \.minutes) { option in
                Button {
                    state.rotationMinutes = option.minutes
                } label: {
                    if state.rotationMinutes == option.minutes {
                        Label(option.title, systemImage: "checkmark")
                    } else {
                        Text(option.title)
                    }
                }
            }
        }
        Divider()
        Button("Abrir Lienzo") {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }
        SettingsLink { Text("Ajustes…") }
        Divider()
        Button("Salir de Lienzo") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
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
