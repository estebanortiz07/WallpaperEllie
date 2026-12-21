import SwiftUI

struct ExploreTab: View {
    @Environment(PhoneState.self) private var state
    @State private var editing: EditableImage?
    @State private var loadingID: String?
    @State private var loadTask: Task<Void, Never>?
    @State private var screenAspect: CGFloat = 1179.0 / 2556.0

    var body: some View {
        @Bindable var model = state.explore
        NavigationStack {
            ScrollView {
                // VStack normal: la cuadrícula ya es perezosa, y anidar dos contenedores
                // perezosos hace que SwiftUI cree y destruya tarjetas de más al hacer scroll.
                VStack(spacing: 12) {
                    Picker("Vista", selection: $model.style) {
                        ForEach(PhoneExploreModel.Style.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)

                    chips(PhoneExploreModel.Topic.allCases, selected: model.topic,
                          title: \.title, icon: \.icon) { model.topic = $0 }

                    grid(model: model)
                    footer(model: model)
                }
                .padding(.horizontal)
            }
            .scrollDismissesKeyboard(.immediately)
            .navigationTitle("Wallhaven")
            .searchable(text: $model.text, prompt: "Buscar en Wallhaven…")
            .onSubmit(of: .search) { reload() }
            .toolbar {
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
            .onChange(of: model.topic) { reload() }
            .onChange(of: model.sorting) { reload() }
            .onChange(of: model.includeAnime) { reload() }
            .refreshable { await model.search() }
            .task {
                let screen = ScreenSpec.current
                screenAspect = screen.aspect
                PhonePreviews.shared.aspect = screen.aspect
                if model.screenPixels != screen.pixelSize { model.screenPixels = screen.pixelSize }
                if model.items.isEmpty && !model.isLoading { await model.search() }
            }
            .fullScreenCover(item: $editing) { editable in
                CropEditorView(editable: editable)
                    .environment(state)
            }
        }
    }

    // MARK: - Partes

    /// En vista celular, tres columnas de tarjetas con forma de pantalla; en original, dos de fotos.
    private func grid(model: PhoneExploreModel) -> some View {
        let phone = model.style == .phone
        let columns = Array(repeating: GridItem(.flexible(), spacing: phone ? 8 : 10), count: phone ? 3 : 2)
        return LazyVGrid(columns: columns, spacing: phone ? 8 : 10) {
            ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                card(item, phone: phone)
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

    private func card(_ item: RemoteWallpaper, phone: Bool) -> some View {
        let radius: CGFloat = phone ? 14 : 12
        return Button { open(item) } label: {
            Color.clear
                .aspectRatio(phone ? screenAspect : 16 / 10, contentMode: .fit)
                .overlay {
                    if phone {
                        PhonePreviewImage(item: item)
                    } else {
                        CachedImage(url: item.thumbURL)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    if !phone {
                        Text(item.resolutionText)
                            .monospacedDigit()
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(.black.opacity(0.5), in: Capsule())
                            .padding(6)
                    }
                }
                .overlay {
                    if loadingID == item.id {
                        ZStack {
                            Color.black.opacity(0.35)
                            ProgressView().tint(.white)
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                // La imagen se desborda de la tarjeta aunque se vea recortada: limitamos también
                // la zona tocable para que el toque no caiga en la tarjeta vecina.
                .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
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
            let title = "Wallhaven"
            editing = EditableImage(preview: preview, title: title, sourceURL: item.pageURL?.absoluteString) { progress in
                try await model.loadFullImage(item, progress: progress)
            }
        }
    }

    private func reload() {
        Task { await state.explore.search() }
    }
}
