import SwiftUI

struct ExploreTab: View {
    @Environment(PhoneState.self) private var state
    @State private var editing: EditableImage?
    @State private var loadingID: String?
    @State private var loadTask: Task<Void, Never>?
    @State private var screenAspect: CGFloat = 1179.0 / 2556.0
    @State private var openedCount = 0

    private static let topID = "top"

    var body: some View {
        @Bindable var model = state.explore
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 12) {
                        Color.clear.frame(height: 0).id(Self.topID)
                        if model.items.isEmpty && model.isLoading {
                            placeholderGrid(phone: model.style == .phone)
                        } else {
                            grid(model: model)
                        }
                        footer(model: model)
                    }
                    .padding(.horizontal)
                    .padding(.bottom, 24)
                }
                .scrollDismissesKeyboard(.immediately)
                // Los filtros flotan en cristal sobre la cuadrícula: siempre a mano.
                .safeAreaInset(edge: .top, spacing: 0) { header(model: model) }
                .onChange(of: model.topic) { reload(scrollingTo: proxy) }
                .onChange(of: model.sorting) { reload(scrollingTo: proxy) }
                .onChange(of: model.includeAnime) { reload(scrollingTo: proxy) }
                .onChange(of: model.style) {
                    withAnimation(.smooth(duration: 0.3)) { proxy.scrollTo(Self.topID, anchor: .top) }
                }
            }
            .navigationTitle("Explorar")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $model.text, placement: .navigationBarDrawer(displayMode: .automatic),
                        prompt: "Buscar en Wallhaven…")
            .onSubmit(of: .search) { reload() }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { optionsMenu(model: model) }
            }
            .refreshable { await model.search() }
            .sensoryFeedback(.selection, trigger: model.topic)
            .sensoryFeedback(.impact(weight: .light), trigger: openedCount)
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

    // MARK: - Cabecera

    private func header(model: PhoneExploreModel) -> some View {
        VStack(spacing: 10) {
            GlassSegmented(selection: Binding(get: { model.style }, set: { model.style = $0 }),
                           options: PhoneExploreModel.Style.allCases,
                           title: { $0.title }, icon: { $0.icon })
                .padding(.horizontal)

            ScrollView(.horizontal, showsIndicators: false) {
                GlassGroup(spacing: 6) {
                    HStack(spacing: 6) {
                        ForEach(PhoneExploreModel.Topic.allCases) { topic in
                            chip(topic, selected: topic == model.topic) {
                                withAnimation(.snappy(duration: 0.25)) { model.topic = topic }
                            }
                        }
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 2)
                }
            }
            .scrollClipDisabled()
        }
        .padding(.top, 6)
        .padding(.bottom, 8)
    }

    private func chip(_ topic: PhoneExploreModel.Topic, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(topic.title, systemImage: topic.icon)
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 13)
                .padding(.vertical, 8)
                .foregroundStyle(selected ? Color.white : Color.primary)
                .glassSurface(Capsule(), tint: selected ? Color.accentColor : nil, interactive: true)
                .contentShape(Capsule())
        }
        .buttonStyle(PressableStyle(scale: 0.94))
    }

    private func optionsMenu(model: PhoneExploreModel) -> some View {
        Menu {
            Picker("Orden", selection: Binding(get: { model.sorting }, set: { model.sorting = $0 })) {
                ForEach(WallhavenQuery.Sorting.allCases) { Text($0.title).tag($0) }
            }
            Toggle("Incluir anime", isOn: Binding(get: { model.includeAnime }, set: { model.includeAnime = $0 }))
        } label: {
            Image(systemName: "line.3.horizontal.decrease")
        }
    }

    // MARK: - Cuadrícula

    /// En vista celular, tres columnas de tarjetas con forma de pantalla; en original, dos de fotos.
    private func columns(phone: Bool) -> [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: phone ? 8 : 10), count: phone ? 3 : 2)
    }

    private func grid(model: PhoneExploreModel) -> some View {
        let phone = model.style == .phone
        return LazyVGrid(columns: columns(phone: phone), spacing: phone ? 8 : 10) {
            ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                card(item, phone: phone)
                    .onAppear { itemAppeared(index, phone: phone, model: model) }
            }
        }
    }

    /// Tarjetas vacías que «respiran» mientras llega la primera página.
    private func placeholderGrid(phone: Bool) -> some View {
        LazyVGrid(columns: columns(phone: phone), spacing: phone ? 8 : 10) {
            ForEach(0..<(phone ? 12 : 8), id: \.self) { _ in
                RoundedRectangle(cornerRadius: phone ? 16 : 12, style: .continuous)
                    .fill(.quaternary)
                    .aspectRatio(phone ? screenAspect : 16 / 10, contentMode: .fit)
            }
        }
        .phaseAnimator([false, true]) { content, dim in
            content.opacity(dim ? 0.45 : 1)
        } animation: { _ in
            .easeInOut(duration: 0.9)
        }
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func footer(model: PhoneExploreModel) -> some View {
        if model.isLoading && !model.items.isEmpty {
            ProgressView().padding()
        } else if let error = model.error {
            VStack(spacing: 12) {
                Image(systemName: "wifi.exclamationmark")
                    .font(.title2)
                    .foregroundStyle(.secondary)
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Reintentar", systemImage: "arrow.clockwise") { reload() }
                    .glassButton(prominent: true)
            }
            .padding(.vertical, 24)
        } else if model.items.isEmpty && !model.isLoading {
            ContentUnavailableView("Sin resultados", systemImage: "magnifyingglass",
                                   description: Text("Prueba otro tema u otro orden."))
        }
    }

    private func card(_ item: RemoteWallpaper, phone: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: phone ? 16 : 12, style: .continuous)
        return Button { open(item) } label: {
            // El color dominante del fondo ocupa la tarjeta desde el primer momento.
            item.placeholder
                .aspectRatio(phone ? screenAspect : 16 / 10, contentMode: .fit)
                .overlay {
                    if phone {
                        PhonePreviewImage(item: item)
                    } else {
                        CachedImage(url: item.gridThumbURL)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    if !phone {
                        Text(item.resolutionText)
                            .monospacedDigit()
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(.black.opacity(0.45), in: Capsule())
                            .padding(7)
                    }
                }
                .overlay {
                    if loadingID == item.id {
                        ZStack {
                            Color.black.opacity(0.3)
                            ProgressView().tint(.white)
                        }
                        .transition(.opacity)
                    }
                }
                .clipShape(shape)
                // La imagen se desborda de la tarjeta aunque se vea recortada: limitamos también
                // la zona tocable para que el toque no caiga en la tarjeta vecina.
                .contentShape(shape)
        }
        .buttonStyle(PressableStyle())
    }

    // MARK: - Acciones

    /// Precarga miniaturas por delante del scroll y pide la siguiente página con antelación.
    private func itemAppeared(_ index: Int, phone: Bool, model: PhoneExploreModel) {
        let ahead = model.items.dropFirst(index + 1).prefix(phone ? 12 : 8)
        ThumbnailCache.shared.prefetch(ahead.map { phone ? $0.thumbURL : $0.gridThumbURL })
        if index >= model.items.count - 9 {
            Task { await model.loadMore() }
        }
    }

    /// Abre el editor al instante con la miniatura y descarga la imagen completa mientras tanto.
    /// Si tocas otra, se cancela la anterior.
    private func open(_ item: RemoteWallpaper) {
        openedCount += 1
        loadTask?.cancel()
        withAnimation(.easeOut(duration: 0.15)) { loadingID = item.id }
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
            editing = EditableImage(preview: preview, title: "Wallhaven", sourceURL: item.pageURL?.absoluteString) { progress in
                try await model.loadFullImage(item, progress: progress)
            }
        }
    }

    private func reload(scrollingTo proxy: ScrollViewProxy? = nil) {
        if let proxy {
            withAnimation(.smooth(duration: 0.3)) { proxy.scrollTo(Self.topID, anchor: .top) }
        }
        Task { await state.explore.search() }
    }
}
