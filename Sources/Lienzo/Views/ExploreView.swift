import SwiftUI

struct ExploreView: View {
    @Environment(AppState.self) private var state
    @State private var selected: WallhavenItem?
    @State private var searchTask: Task<Void, Never>?

    private let columns = [GridItem(.adaptive(minimum: 250), spacing: 16)]

    var body: some View {
        @Bindable var model = state.explore
        content
            // Ocupa todo el alto: así la barra de filtros se queda arriba aunque no haya resultados.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Los filtros flotan en cristal sobre la cuadrícula: las imágenes pasan por debajo.
            .safeAreaInset(edge: .top, spacing: 0) { filterBar(model: model) }
            .navigationTitle("Explorar")
            .navigationSubtitle(model.total > 0 ? "\(model.total.formatted()) fondos en Wallhaven" : "")
            .searchable(text: $model.query.text, prompt: "Buscar: paisaje, minimal, cyberpunk…")
            .onSubmit(of: .search) { scheduleSearch() }
            .onChange(of: model.query) { old, new in
                if old.text != new.text {
                    // Mientras escribes, busca al hacer una pausa; al borrar (o tocar la ×),
                    // vuelve al instante a los fondos de siempre.
                    let cleared = new.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    scheduleSearch(after: cleared ? .zero : .milliseconds(600))
                } else {
                    scheduleSearch()
                }
            }
            .toolbar {
                ToolbarItem {
                    Button { scheduleSearch() } label: { Label("Recargar", systemImage: "arrow.clockwise") }
                        .help("Recargar")
                }
            }
            .task {
                if model.items.isEmpty && !model.isLoading { await model.search(apiKey: state.wallhavenAPIKey) }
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
            PlaceholderGrid(minimum: 250)
        } else if model.items.isEmpty, let error = model.error {
            ContentUnavailableView {
                Label("No se pudo conectar con Wallhaven", systemImage: "wifi.exclamationmark")
            } description: {
                Text(error)
            } actions: {
                Button("Reintentar") { scheduleSearch() }
                    .glassButton(prominent: true)
            }
        } else if model.items.isEmpty {
            emptyState(model: model)
        } else {
            ScrollView {
                if model.broadened {
                    Label("No había nada con tus filtros: te mostramos todo lo que hay en Wallhaven.",
                          systemImage: "wand.and.stars")
                        .font(.callout)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .glassSurface(Capsule())
                        .padding(.top, 16)
                        .transition(.opacity)
                }
                LazyVGrid(columns: columns, spacing: 16) {
                    ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                        RemoteCard(item: item) { selected = item }
                            .onAppear {
                                if index >= model.items.count - 8 {
                                    Task { await model.loadMore(apiKey: state.wallhavenAPIKey) }
                                }
                            }
                    }
                }
                .padding(20)
                if model.isLoading {
                    ProgressView().padding(.bottom, 24)
                } else if let error = model.error {
                    Text(error).font(.caption).foregroundStyle(.secondary).padding(.bottom, 24)
                }
            }
        }
    }

    @ViewBuilder
    private func emptyState(model: ExploreModel) -> some View {
        if model.hasText {
            ContentUnavailableView {
                Label("Nada sobre «\(model.query.text.trimmingCharacters(in: .whitespaces))»", systemImage: "magnifyingglass")
            } description: {
                Text("Wallhaven no tiene fondos de este tema, ni quitando los filtros. Prueba con otra palabra: en inglés suele haber más.")
            } actions: {
                Button("Borrar búsqueda") { model.query.text = "" }
                    .glassButton(prominent: true)
            }
        } else {
            ContentUnavailableView {
                Label("Sin resultados con estos filtros", systemImage: "line.3.horizontal.decrease.circle")
            } description: {
                Text("Prueba otra combinación de categorías, resolución o proporción.")
            } actions: {
                Button("Restablecer filtros") { model.resetFilters() }
                    .glassButton(prominent: true)
            }
        }
    }

    private func filterBar(model: ExploreModel) -> some View {
        @Bindable var model = model
        // Si la ventana es estrecha, las píldoras pasan a una segunda línea en vez de cortarse.
        return GlassGroup(spacing: 8) {
            FlowLayout(spacing: 8, lineSpacing: 8) {
                filterMenu(model.query.sorting.title, systemImage: "arrow.up.arrow.down") {
                    Picker("Orden", selection: $model.query.sorting) {
                        ForEach(WallhavenQuery.Sorting.allCases) { Text($0.title).tag($0) }
                    }
                }
                if model.query.sorting == .toplist {
                    filterMenu(model.query.topRange.title, systemImage: "calendar") {
                        Picker("Periodo", selection: $model.query.topRange) {
                            ForEach(WallhavenQuery.TopRange.allCases) { Text($0.title).tag($0) }
                        }
                    }
                }
                filterMenu(model.query.minResolution.title, systemImage: "4k.tv") {
                    Picker("Resolución", selection: $model.query.minResolution) {
                        ForEach(WallhavenQuery.MinResolution.allCases) { Text($0.title).tag($0) }
                    }
                }
                filterMenu(model.query.ratio.title, systemImage: "aspectratio") {
                    Picker("Proporción", selection: $model.query.ratio) {
                        ForEach(WallhavenQuery.Ratio.allCases) { Text($0.title).tag($0) }
                    }
                }
                GlassChip(title: "General", systemImage: "mountain.2", isOn: model.query.general) {
                    model.query.general.toggle()
                }
                GlassChip(title: "Anime", systemImage: "sparkles", isOn: model.query.anime) {
                    model.query.anime.toggle()
                }
                GlassChip(title: "Personas", systemImage: "person", isOn: model.query.people) {
                    model.query.people.toggle()
                }
                GlassChip(title: "Sugerente", systemImage: "eye.slash", isOn: model.query.sketchy) {
                    model.query.sketchy.toggle()
                }
                .help("Incluye contenido «sketchy» de Wallhaven")
                if !model.filtersAreDefault {
                    Button { withAnimation(.snappy) { model.resetFilters() } } label: {
                        Label("Restablecer", systemImage: "arrow.uturn.backward")
                            .font(.callout.weight(.medium))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .glassSurface(Capsule(), interactive: true)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Volver a los filtros de siempre")
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
        }
        .animation(.snappy(duration: 0.25), value: model.query.sorting)
        .animation(.snappy(duration: 0.25), value: model.filtersAreDefault)
    }

    /// Desplegable de filtro con forma de píldora de cristal; muestra la opción elegida.
    private func filterMenu<Content: View>(_ title: String, systemImage: String,
                                           @ViewBuilder content: () -> Content) -> some View {
        Menu {
            content().pickerStyle(.inline)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                Text(title)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            .font(.callout.weight(.medium))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .glassSurface(Capsule(), interactive: true)
            .contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    /// Una sola búsqueda a la vez: la nueva cancela la anterior (y la descarga en curso).
    private func scheduleSearch(after delay: Duration = .zero) {
        searchTask?.cancel()
        searchTask = Task {
            if delay > .zero {
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled else { return }
            }
            await state.explore.search(apiKey: state.wallhavenAPIKey)
        }
    }
}

struct RemoteCard: View {
    @Environment(AppState.self) private var state
    let item: WallhavenItem
    let open: () -> Void
    @State private var hovering = false

    private var isSaved: Bool { state.library.item(sourceID: "wallhaven:\(item.id)") != nil }
    private var isDownloading: Bool { state.downloading.contains(item.id) }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 14, style: .continuous) }

    var body: some View {
        Color.clear
            .aspectRatio(16 / 10, contentMode: .fit)
            .overlay {
                // El color dominante ocupa la tarjeta desde el primer momento.
                RemoteImage(url: URL(string: item.thumbs.large),
                            placeholder: (item.colors?.first).map { Color(hex: $0).opacity(0.6) }
                                ?? Color.secondary.opacity(0.15))
            }
            .overlay(alignment: .bottom) {
                if hovering || isDownloading {
                    HStack(spacing: 6) {
                        Text(item.resolution)
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .glassSurface(Capsule())
                        Spacer()
                        if isDownloading {
                            ProgressView()
                                .controlSize(.small)
                                .frame(width: 30, height: 30)
                                .glassSurface(Circle())
                        } else {
                            GlassGroup(spacing: 6) {
                                HStack(spacing: 6) {
                                    GlassIconButton(systemImage: isSaved ? "checkmark" : "arrow.down",
                                                    help: isSaved ? "En tu biblioteca" : "Guardar en la biblioteca") {
                                        Task { await state.download(item, applyTo: nil) }
                                    }
                                    GlassIconButton(systemImage: "desktopcomputer", help: "Usar como fondo") {
                                        Task { await state.download(item, applyTo: .both) }
                                    }
                                }
                            }
                        }
                    }
                    .padding(8)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .overlay(alignment: .topTrailing) {
                if isSaved && !hovering {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .frame(width: 24, height: 24)
                        .glassSurface(Circle(), tint: Color.green)
                        .foregroundStyle(.white)
                        .padding(8)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .clipShape(shape)
            .contentShape(shape)
            .scaleEffect(hovering ? 1.02 : 1)
            // Sin sombra en reposo: con decenas de tarjetas, las sombras encarecen el scroll.
            .shadow(color: hovering ? Color.black.opacity(0.28) : Color.clear, radius: hovering ? 16 : 0, y: hovering ? 8 : 0)
            .animation(.spring(duration: 0.3, bounce: 0.25), value: hovering)
            .animation(.spring(duration: 0.3), value: isSaved)
            .onHover { hovering = $0 }
            .onTapGesture(perform: open)
            .contextMenu {
                ApplyMenuItems { target in Task { await state.download(item, applyTo: target) } }
                Button("Guardar en biblioteca") { Task { await state.download(item, applyTo: nil) } }
                Divider()
                if let url = URL(string: item.url) { Link("Abrir en wallhaven.cc", destination: url) }
            }
    }
}

struct RemoteDetailView: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    let item: WallhavenItem

    var body: some View {
        ZStack(alignment: .bottom) {
            // Mientras llega la imagen completa se ve la miniatura (ya en memoria).
            Color.black
                .overlay {
                    AsyncImage(url: URL(string: item.path), transaction: Transaction(animation: .easeOut(duration: 0.3))) { phase in
                        if let image = phase.image {
                            image.resizable().aspectRatio(contentMode: .fit)
                        } else {
                            ZStack {
                                RemoteImage(url: URL(string: item.thumbs.large), placeholder: .black)
                                    .aspectRatio(16 / 10, contentMode: .fit)
                                    .blur(radius: 6)
                                if phase.error == nil { ProgressView().controlSize(.large) }
                            }
                        }
                    }
                }
                .frame(minWidth: 860, idealWidth: 1000, minHeight: 540, idealHeight: 640)

            infoBar
                .padding(16)
        }
        .overlay(alignment: .topTrailing) {
            GlassIconButton(systemImage: "xmark", help: "Cerrar", size: 34) { dismiss() }
                .keyboardShortcut(.cancelAction)
                .padding(16)
        }
        .environment(\.colorScheme, .dark)
    }

    private var infoBar: some View {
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
                HStack(spacing: 4) {
                    ForEach(colors, id: \.self) { hex in
                        Circle().fill(Color(hex: hex)).frame(width: 16, height: 16)
                            .overlay(Circle().stroke(.white.opacity(0.3), lineWidth: 0.5))
                    }
                }
            }
            Spacer()
            if let url = URL(string: item.url) {
                Link(destination: url) { Image(systemName: "safari").font(.title3) }
                    .help("Abrir en wallhaven.cc")
            }
            if state.downloading.contains(item.id) {
                ProgressView().controlSize(.small)
            }
            GlassGroup(spacing: 8) {
                HStack(spacing: 8) {
                    Button { Task { await state.download(item, applyTo: nil) } } label: {
                        Label("Guardar", systemImage: "arrow.down")
                    }
                    .glassButton()
                    Menu {
                        ApplyMenuItems { target in
                            Task {
                                await state.download(item, applyTo: target)
                                dismiss()
                            }
                        }
                    } label: {
                        Label("Usar como fondo", systemImage: "desktopcomputer")
                    } primaryAction: {
                        Task {
                            await state.download(item, applyTo: .both)
                            dismiss()
                        }
                    }
                    .glassButton(prominent: true)
                    .fixedSize()
                    .help("Clic: escritorio y bloqueo. Flecha: elegir dónde.")
                }
            }
            .controlSize(.large)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .glassSurface(RoundedRectangle(cornerRadius: 24, style: .continuous))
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
