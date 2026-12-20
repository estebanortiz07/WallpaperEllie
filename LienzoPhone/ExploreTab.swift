import SwiftUI

struct ExploreTab: View {
    @Environment(PhoneState.self) private var state
    @State private var editing: EditableImage?
    @State private var loadingID: String?
    @State private var loadTask: Task<Void, Never>?

    private let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

    var body: some View {
        @Bindable var model = state.explore
        NavigationStack {
            Group {
                if model.source == .xtrafondos {
                    XtrafondosBrowserView(browser: state.xtrafondos)
                        .navigationBarTitleDisplayMode(.inline)
                } else {
                    wallhaven(model: model)
                }
            }
            .navigationTitle(model.source.title)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { sourceMenu(model: model) }
                if model.source == .wallhaven {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Picker("Orden", selection: $model.sorting) {
                                ForEach(WallhavenQuery.Sorting.allCases) { Text($0.title).tag($0) }
                            }
                            Toggle("Incluir anime", isOn: $model.includeAnime)
                        } label: {
                            Image(systemName: "line.3.horizontal.decrease.circle")
                        }
                    }
                }
            }
            .onAppear {
                // El navegador de Xtrafondos manda aquí el fondo elegido.
                state.xtrafondos.onPicked = { editable in editing = editable }
                state.xtrafondos.onError = { message in state.errorMessage = message }
            }
            .fullScreenCover(item: $editing) { editable in
                CropEditorView(editable: editable)
                    .environment(state)
            }
        }
    }

    // MARK: - Partes

    private func wallhaven(model: PhoneExploreModel) -> some View {
        @Bindable var bindable = model
        return ScrollView {
            LazyVStack(spacing: 12, pinnedViews: []) {
                Picker("Tipo", selection: $bindable.mode) {
                    ForEach(PhoneExploreModel.Mode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)

                chips(PhoneExploreModel.Topic.allCases, selected: model.topic,
                      title: \.title, icon: \.icon) { model.topic = $0 }

                if model.mode == .landscape {
                    Label("Solo imágenes grandes: al recortar en vertical se usa una parte.",
                          systemImage: "crop")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                grid(model: model)
                footer(model: model)
            }
            .padding(.horizontal)
        }
        .scrollDismissesKeyboard(.immediately)
        .searchable(text: $bindable.text, prompt: "Buscar en Wallhaven…")
        .onSubmit(of: .search) { reload() }
        .onChange(of: model.mode) { reload() }
        .onChange(of: model.topic) { reload() }
        .onChange(of: model.portraitSorting) { reload() }
        .onChange(of: model.landscapeSorting) { reload() }
        .onChange(of: model.animePortrait) { reload() }
        .onChange(of: model.animeLandscape) { reload() }
        .refreshable { await model.search() }
        .task {
            let pixels = ScreenSpec.current.pixelSize
            if model.screenPixels != pixels { model.screenPixels = pixels }
            if model.items.isEmpty && !model.isLoading { await model.search() }
        }
    }

    private func sourceMenu(model: PhoneExploreModel) -> some View {
        Menu {
            Picker("Fuente", selection: Binding(get: { model.source }, set: { model.source = $0 })) {
                ForEach(WallpaperSourceKind.allCases) { source in
                    Label(source.title, systemImage: source.icon).tag(source)
                }
            }
        } label: {
            Label("Fuente", systemImage: model.source.icon)
        }
    }

    private func grid(model: PhoneExploreModel) -> some View {
        LazyVGrid(columns: columns, spacing: 10) {
            ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                card(item, landscape: model.mode == .landscape)
                    .onAppear { itemAppeared(index, model: model) }
            }
        }
    }

    @ViewBuilder
    private func footer(model: PhoneExploreModel) -> some View {
        if model.isLoading {
            ProgressView().padding()
        } else if let error = model.error {
            VStack(spacing: 8) {
                Text(error).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button("Reintentar") { reload() }
            }
            .padding()
        } else if model.items.isEmpty {
            ContentUnavailableView("Sin resultados", systemImage: "magnifyingglass",
                                   description: Text("Prueba otro tema u otro orden."))
        }
    }

    private func chips<T: Identifiable & Equatable>(_ values: [T], selected: T, title: KeyPath<T, String>,
                                                     icon: KeyPath<T, String>, select: @escaping (T) -> Void) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(values) { value in
                    let isSelected = value == selected
                    Button { select(value) } label: {
                        Label(value[keyPath: title], systemImage: value[keyPath: icon])
                            .font(.subheadline.weight(.medium))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .foregroundStyle(isSelected ? Color.white : Color.primary)
                            .background(isSelected ? Color.accentColor : Color.secondary.opacity(0.15), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .scrollClipDisabled()
    }

    private func card(_ item: RemoteWallpaper, landscape: Bool) -> some View {
        Button { open(item) } label: {
            Color.clear
                .aspectRatio(landscape ? 16 / 10 : 9 / 16, contentMode: .fit)
                .overlay { CachedImage(url: item.thumbURL) }
                .overlay(alignment: .bottomLeading) {
                    HStack(spacing: 4) {
                        Text(item.resolutionText).monospacedDigit()
                        if let author = item.author {
                            Text("· \(author)").lineLimit(1)
                        }
                    }
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(.black.opacity(0.5), in: Capsule())
                    .padding(6)
                }
                .overlay {
                    if loadingID == item.id {
                        ZStack {
                            Color.black.opacity(0.35)
                            ProgressView().tint(.white)
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                // La imagen se desborda de la tarjeta aunque se vea recortada: limitamos también
                // la zona tocable para que el toque no caiga en la tarjeta vecina.
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Acciones

    /// Precarga miniaturas por delante del scroll y pide la siguiente página con antelación.
    private func itemAppeared(_ index: Int, model: PhoneExploreModel) {
        let ahead = model.items.dropFirst(index + 1).prefix(10).map(\.thumbURL)
        ThumbnailCache.shared.prefetch(Array(ahead))
        if index >= model.items.count - 8 {
            Task { await model.loadMore() }
        }
    }

    /// Abre el editor al instante con la miniatura (ya en memoria) y descarga la imagen
    /// completa mientras tanto. Si tocas otra, se cancela la anterior.
    private func open(_ item: RemoteWallpaper) {
        loadTask?.cancel()
        loadingID = item.id
        let model = state.explore
        loadTask = Task {
            guard let preview = await ThumbnailCache.shared.image(for: item.thumbURL)?.cgImage else {
                if !Task.isCancelled {
                    loadingID = nil
                    state.errorMessage = "No se pudo cargar la vista previa."
                }
                return
            }
            guard !Task.isCancelled else { return }
            loadingID = nil
            let title = item.author.map { "\(item.source.title) · \($0)" } ?? item.source.title
            editing = EditableImage(preview: preview, title: title, sourceURL: item.pageURL?.absoluteString) { progress in
                try await model.loadFullImage(item, progress: progress)
            }
        }
    }

    private func reload() {
        Task { await state.explore.search() }
    }
}
