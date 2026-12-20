import SwiftUI

struct ExploreTab: View {
    @Environment(PhoneState.self) private var state
    @State private var editing: EditableImage?
    @State private var loadingID: String?
    @State private var loadTask: Task<Void, Never>?
    @State private var showSettings = false

    private let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

    var body: some View {
        @Bindable var model = state.explore
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 12, pinnedViews: []) {
                    Picker("Tipo", selection: $model.mode) {
                        ForEach(PhoneExploreModel.Mode.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)

                    chips(PhoneExploreModel.Topic.allCases.filter { _ in model.source.supportsSearch },
                          selected: model.topic, title: \.title, icon: \.icon) { model.topic = $0 }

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
            .navigationTitle(model.source.title)
            .searchable(text: $model.text, prompt: model.source.supportsSearch
                        ? "Buscar en \(model.source.title)…" : "\(model.source.title) no admite búsqueda")
            .onSubmit(of: .search) { reload() }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { sourceMenu(model: model) }
                if model.source.supportsAnimeFilter {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            if model.source.supportsSorting {
                                Picker("Orden", selection: $model.sorting) {
                                    ForEach(WallhavenQuery.Sorting.allCases) { Text($0.title).tag($0) }
                                }
                            }
                            Toggle("Incluir anime", isOn: $model.includeAnime)
                        } label: {
                            Image(systemName: "line.3.horizontal.decrease.circle")
                        }
                    }
                }
            }
            .onChange(of: model.source) { reload() }
            .onChange(of: model.mode) { reload() }
            .onChange(of: model.topic) { reload() }
            .onChange(of: model.sorting) { reload() }
            .onChange(of: model.animePortrait) { reload() }
            .onChange(of: model.animeLandscape) { reload() }
            .refreshable { await model.search() }
            .task {
                let pixels = ScreenSpec.current.pixelSize
                if model.screenPixels != pixels { model.screenPixels = pixels }
                if model.items.isEmpty && !model.isLoading { await model.search() }
            }
            .fullScreenCover(item: $editing) { editable in
                CropEditorView(editable: editable)
                    .environment(state)
            }
            .sheet(isPresented: $showSettings, onDismiss: reload) {
                PhoneSettingsView()
            }
        }
    }

    // MARK: - Partes

    private func sourceMenu(model: PhoneExploreModel) -> some View {
        Menu {
            Picker("Fuente", selection: Binding(get: { model.source }, set: { model.source = $0 })) {
                ForEach(WallpaperSourceKind.allCases) { source in
                    Label(menuTitle(source), systemImage: source.icon)
                        .tag(source)
                }
            }
            Divider()
            Button("Claves y tableros…", systemImage: "key") { showSettings = true }
        } label: {
            Label("Fuente", systemImage: model.source.icon)
        }
    }

    private func menuTitle(_ source: WallpaperSourceKind) -> String {
        if source == .pinterest { return "Pinterest (tus tableros)" }
        if source == .mix { return "Todas las fuentes" }
        return source.keyAccount == nil ? source.title : "\(source.title) (con clave)"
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
            ContentUnavailableView {
                Label(model.source.title, systemImage: model.source.icon)
            } description: {
                Text(error.errorDescription ?? "")
            } actions: {
                if case .missingKey = error {
                    Button("Añadir API key") { showSettings = true }.buttonStyle(.borderedProminent)
                } else if case .unauthorized = error {
                    Button("Revisar API key") { showSettings = true }.buttonStyle(.borderedProminent)
                } else if case .needsBoards = error {
                    Button("Añadir tableros") { showSettings = true }.buttonStyle(.borderedProminent)
                } else if case .boardsUnavailable = error {
                    Button("Revisar tableros") { showSettings = true }.buttonStyle(.borderedProminent)
                    Button("Reintentar") { reload() }
                } else {
                    Button("Reintentar") { reload() }
                }
            }
        } else if let error = model.otherError {
            VStack(spacing: 8) {
                Text(error).font(.footnote).foregroundStyle(.secondary)
                Button("Reintentar") { reload() }
            }
            .padding()
        } else if model.items.isEmpty {
            ContentUnavailableView("Sin resultados", systemImage: "magnifyingglass",
                                   description: Text("Prueba otro tema u otra fuente."))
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

/// Claves de las fuentes que las necesitan. Se guardan en el Llavero del iPhone.
struct PhoneSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var keys: [WallpaperSourceKind: String] = [:]
    @State private var boards: [Pinterest.Board] = []
    @State private var boardLink = ""
    @State private var addingBoard = false
    @State private var boardError: String?

    private var keyed: [WallpaperSourceKind] { WallpaperSourceKind.allCases.filter { $0.keyAccount != nil } }

    var body: some View {
        NavigationStack {
            Form {
                ForEach(keyed) { source in
                    Section {
                        SecureField("API key de \(source.title)", text: Binding(
                            get: { keys[source] ?? "" },
                            set: { keys[source] = $0 }
                        ))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        if let url = source.signupURL {
                            Link("Conseguir una clave gratuita", destination: url)
                        }
                    } header: {
                        Label(source.title, systemImage: source.icon)
                    } footer: {
                        Text(footer(for: source))
                    }
                }
                pinterestSection
                Section {
                    Text("Wallhaven, Wikimedia, Reddit, Pinterest y Picsum funcionan sin clave. Unsplash y Pexels piden una clave gratuita, sin tarjeta ni mensualidad; cuando las guardes, también entran en «Todas las fuentes».")
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Fuentes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Guardar") {
                        Pinterest.savedBoards = boards
                        for source in keyed {
                            if let account = source.keyAccount {
                                Keychain.write((keys[source] ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                                               for: account)
                            }
                        }
                        dismiss()
                    }
                }
            }
            .onAppear {
                boards = Pinterest.savedBoards
                for source in keyed {
                    if let account = source.keyAccount { keys[source] = Keychain.read(account) ?? "" }
                }
            }
        }
    }

    private var pinterestSection: some View {
        Section {
            ForEach(boards) { board in
                Link(destination: board.pageURL) {
                    Label(board.title, systemImage: board.board == nil ? "person.crop.circle" : "square.grid.2x2")
                        .foregroundStyle(.primary)
                }
            }
            .onDelete {
                boards.remove(atOffsets: $0)
                Pinterest.savedBoards = boards
            }

            HStack {
                TextField("Enlace de un tablero", text: $boardLink)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .submitLabel(.done)
                    .onSubmit(addBoard)
                if addingBoard {
                    ProgressView()
                } else {
                    Button("Añadir", action: addBoard)
                        .disabled(boardLink.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            if let boardError {
                Text(boardError).font(.footnote).foregroundStyle(.red)
            }
        } header: {
            Label("Tableros de Pinterest", systemImage: WallpaperSourceKind.pinterest.icon)
        } footer: {
            Text("En la app de Pinterest abre un tablero público de fondos, toca Compartir → Copiar enlace y pégalo aquí. También sirve el enlace de un perfil. Lienzo muestra los últimos pins de cada tablero, y solo los que tienen buena calidad.")
        }
    }

    private func addBoard() {
        let text = boardLink
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty, !addingBoard else { return }
        addingBoard = true
        boardError = nil
        Task {
            do {
                let board = try await Pinterest.board(from: text)
                if !boards.contains(board) { boards.append(board) }
                Pinterest.savedBoards = boards
                boardLink = ""
            } catch {
                boardError = error.localizedDescription
            }
            addingBoard = false
        }
    }

    private func footer(for source: WallpaperSourceKind) -> String {
        switch source {
        case .unsplash:
            return "Crea una app en Unsplash Developers y copia su «Access Key». La clave de prueba permite 50 búsquedas por hora."
        case .pexels:
            return "Regístrate en Pexels API y copia tu clave. Permite 200 búsquedas por hora."
        default:
            return ""
        }
    }
}
