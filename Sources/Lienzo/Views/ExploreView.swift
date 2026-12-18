import SwiftUI

struct ExploreView: View {
    @Environment(AppState.self) private var state
    @State private var selected: WallhavenItem?

    private let columns = [GridItem(.adaptive(minimum: 230), spacing: 14)]

    var body: some View {
        @Bindable var model = state.explore
        VStack(spacing: 0) {
            filterBar(model: model)
            Divider()
            content
        }
        .navigationTitle("Explorar")
        .navigationSubtitle(model.total > 0 ? "\(model.total.formatted()) resultados en Wallhaven" : "")
        .searchable(text: $model.query.text, prompt: "Buscar: paisaje, minimal, cyberpunk…")
        .onSubmit(of: .search) { reload() }
        .onChange(of: model.query) { old, new in
            // Al escribir no buscamos en cada tecla; solo cuando cambian los filtros.
            if old.text == new.text { reload() }
        }
        .toolbar {
            ToolbarItem {
                Button { reload() } label: { Label("Recargar", systemImage: "arrow.clockwise") }
            }
        }
        .task {
            if model.items.isEmpty { await model.search(apiKey: state.wallhavenAPIKey) }
        }
        .sheet(item: $selected) { item in
            RemoteDetailView(item: item)
                .environment(state)
        }
    }

    @ViewBuilder
    private var content: some View {
        let model = state.explore
        if model.items.isEmpty && model.isLoading {
            ProgressView("Buscando fondos…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.items.isEmpty, let error = model.error {
            ContentUnavailableView {
                Label("No se pudo conectar con Wallhaven", systemImage: "wifi.exclamationmark")
            } description: {
                Text(error)
            } actions: {
                Button("Reintentar") { reload() }
            }
        } else if model.items.isEmpty {
            ContentUnavailableView.search(text: model.query.text)
        } else {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 14) {
                    ForEach(model.items) { item in
                        RemoteCard(item: item)
                            .onTapGesture { selected = item }
                            .onAppear {
                                if item.id == model.items.last?.id {
                                    Task { await model.loadMore(apiKey: state.wallhavenAPIKey) }
                                }
                            }
                    }
                }
                .padding(16)
                if model.isLoading {
                    ProgressView().padding(.bottom, 24)
                } else if let error = model.error {
                    Text(error).font(.caption).foregroundStyle(.secondary).padding(.bottom, 24)
                }
            }
        }
    }

    private func filterBar(model: ExploreModel) -> some View {
        @Bindable var model = model
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                Group {
                    Picker("Orden", selection: $model.query.sorting) {
                        ForEach(WallhavenQuery.Sorting.allCases) { Text($0.title).tag($0) }
                    }
                    .fixedSize()

                    if model.query.sorting == .toplist {
                        Picker("Periodo", selection: $model.query.topRange) {
                            ForEach(WallhavenQuery.TopRange.allCases) { Text($0.title).tag($0) }
                        }
                        .fixedSize()
                    }

                    Picker("Resolución", selection: $model.query.minResolution) {
                        ForEach(WallhavenQuery.MinResolution.allCases) { Text($0.title).tag($0) }
                    }
                    .fixedSize()

                    Picker("Proporción", selection: $model.query.ratio) {
                        ForEach(WallhavenQuery.Ratio.allCases) { Text($0.title).tag($0) }
                    }
                    .fixedSize()
                }
                .pickerStyle(.menu)
                .labelsHidden()

                Divider().frame(height: 18)

                Toggle("General", isOn: $model.query.general)
                Toggle("Anime", isOn: $model.query.anime)
                Toggle("Personas", isOn: $model.query.people)
                Toggle("Sugerente", isOn: $model.query.sketchy)
                    .help("Incluye contenido «sketchy» de Wallhaven")
            }
            .toggleStyle(.button)
            .controlSize(.small)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }

    private func reload() {
        Task { await state.explore.search(apiKey: state.wallhavenAPIKey) }
    }
}

struct RemoteCard: View {
    @Environment(AppState.self) private var state
    let item: WallhavenItem
    @State private var hovering = false

    private var isSaved: Bool { state.library.item(sourceID: "wallhaven:\(item.id)") != nil }
    private var isDownloading: Bool { state.downloading.contains(item.id) }

    var body: some View {
        Color.clear
            .aspectRatio(16 / 10, contentMode: .fit)
            .overlay {
                AsyncImage(url: URL(string: item.thumbs.large), transaction: Transaction(animation: .easeOut(duration: 0.2))) { phase in
                    switch phase {
                    case .success(let image): image.resizable().aspectRatio(contentMode: .fill)
                    case .failure: Image(systemName: "photo").font(.title).foregroundStyle(.tertiary)
                    default: Rectangle().fill(.quaternary)
                    }
                }
            }
            .overlay(alignment: .bottom) {
                if hovering || isDownloading {
                    HStack(spacing: 6) {
                        Text(item.resolution)
                            .font(.caption.monospacedDigit().weight(.medium))
                        Spacer()
                        if isDownloading {
                            ProgressView().controlSize(.small)
                        } else {
                            iconButton(isSaved ? "checkmark" : "arrow.down", help: isSaved ? "En tu biblioteca" : "Guardar") {
                                Task { await state.download(item, applyTo: nil) }
                            }
                            iconButton("desktopcomputer", help: "Usar como fondo") {
                                Task { await state.download(item, applyTo: .both) }
                            }
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(8)
                    .background(LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .top, endPoint: .bottom))
                    .transition(.opacity)
                }
            }
            .overlay(alignment: .topTrailing) {
                if isSaved && !hovering {
                    Image(systemName: "checkmark.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .green)
                        .padding(6)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .scaleEffect(hovering ? 1.015 : 1)
            .shadow(color: .black.opacity(hovering ? 0.25 : 0.08), radius: hovering ? 10 : 3, y: 2)
            .animation(.easeOut(duration: 0.15), value: hovering)
            .onHover { hovering = $0 }
            .contextMenu {
                ApplyMenuItems { target in Task { await state.download(item, applyTo: target) } }
                Button("Guardar en biblioteca") { Task { await state.download(item, applyTo: nil) } }
                Divider()
                if let url = URL(string: item.url) { Link("Abrir en wallhaven.cc", destination: url) }
            }
    }

    private func iconButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 26, height: 26)
                .background(.ultraThinMaterial, in: Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

struct RemoteDetailView: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    let item: WallhavenItem

    var body: some View {
        VStack(spacing: 0) {
            AsyncImage(url: URL(string: item.path)) { phase in
                switch phase {
                case .success(let image): image.resizable().aspectRatio(contentMode: .fit)
                case .failure: Image(systemName: "photo").font(.largeTitle).foregroundStyle(.tertiary)
                default:
                    // Muestra la miniatura mientras carga la imagen completa.
                    AsyncImage(url: URL(string: item.thumbs.large)) { image in
                        image.resizable().aspectRatio(contentMode: .fit).blur(radius: 2)
                    } placeholder: { ProgressView() }
                        .overlay { ProgressView() }
                }
            }
            .frame(minWidth: 760, idealWidth: 900, minHeight: 420, idealHeight: 560)
            .background(.black)

            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.resolution).font(.headline.monospacedDigit())
                    HStack(spacing: 10) {
                        if let category = item.category { Text(category.capitalized) }
                        if let views = item.views { Label(views.formatted(), systemImage: "eye") }
                        if let favs = item.favorites { Label(favs.formatted(), systemImage: "heart") }
                        if let size = item.fileSize {
                            Text(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                if let colors = item.colors, !colors.isEmpty {
                    HStack(spacing: 3) {
                        ForEach(colors, id: \.self) { hex in
                            RoundedRectangle(cornerRadius: 3).fill(Color(hex: hex)).frame(width: 16, height: 16)
                        }
                    }
                }
                Spacer()
                if let url = URL(string: item.url) {
                    Link(destination: url) { Image(systemName: "safari") }
                        .help("Abrir en wallhaven.cc")
                }
                if state.downloading.contains(item.id) {
                    ProgressView().controlSize(.small)
                }
                Button("Guardar") { Task { await state.download(item, applyTo: nil) } }
                Menu {
                    ApplyMenuItems { target in
                        Task {
                            await state.download(item, applyTo: target)
                            dismiss()
                        }
                    }
                } label: {
                    Text("Usar como fondo")
                } primaryAction: {
                    Task {
                        await state.download(item, applyTo: .both)
                        dismiss()
                    }
                }
                .fixedSize()
                .help("Clic: escritorio y bloqueo. Flecha: elegir dónde.")
                Button("Cerrar") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(16)
        }
    }
}

extension Color {
    /// Crea un color a partir de un texto tipo "#66cc99".
    init(hex: String) {
        let clean = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        let value = UInt64(clean, radix: 16) ?? 0
        self.init(red: Double((value >> 16) & 0xFF) / 255,
                  green: Double((value >> 8) & 0xFF) / 255,
                  blue: Double(value & 0xFF) / 255)
    }
}

/// Las tres formas de aplicar un fondo, para menús contextuales y desplegables.
struct ApplyMenuItems: View {
    let action: (ApplyTarget) -> Void

    var body: some View {
        Button { action(.both) } label: {
            Label("Escritorio y pantalla de bloqueo", systemImage: "rectangle.on.rectangle")
        }
        Button { action(.desktop) } label: {
            Label("Solo en el escritorio", systemImage: "menubar.dock.rectangle")
        }
        Button { action(.lockScreen) } label: {
            Label("Solo en la pantalla de bloqueo", systemImage: "lock")
        }
    }
}
