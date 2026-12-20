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
            ScrollView {
                VStack(spacing: 12) {
                    Picker("Tipo", selection: $model.mode) {
                        ForEach(PhoneExploreModel.Mode.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)

                    if model.mode == .landscape {
                        Label("Solo en 4K o más: al recortar en vertical se usa una parte de la imagen.",
                              systemImage: "crop")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    LazyVGrid(columns: columns, spacing: 10) {
                        ForEach(model.items) { item in
                            card(item, landscape: model.mode == .landscape)
                                .onAppear {
                                    if item.id == model.items.last?.id {
                                        Task { await model.loadMore() }
                                    }
                                }
                        }
                    }

                    if model.isLoading {
                        ProgressView().padding()
                    } else if let error = model.error {
                        VStack(spacing: 8) {
                            Text(error).font(.footnote).foregroundStyle(.secondary)
                            Button("Reintentar") { reload() }
                        }
                        .padding()
                    }
                }
                .padding(.horizontal)
            }
            .navigationTitle("Explorar")
            .searchable(text: $model.text, prompt: "Paisaje, minimal, anime…")
            .onSubmit(of: .search) { reload() }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker("Orden", selection: $model.sorting) {
                            ForEach(WallhavenQuery.Sorting.allCases) { Text($0.title).tag($0) }
                        }
                        Toggle("Incluir anime", isOn: $model.anime)
                    } label: {
                        Image(systemName: "line.3.horizontal.decrease.circle")
                    }
                }
            }
            .onChange(of: model.mode) { reload() }
            .onChange(of: model.sorting) { reload() }
            .onChange(of: model.anime) { reload() }
            .refreshable { await model.search() }
            .task {
                let pixels = ScreenSpec.current.pixelSize
                if model.screenPixels != pixels { model.screenPixels = pixels }
                if model.items.isEmpty { await model.search() }
            }
            .fullScreenCover(item: $editing) { editable in
                CropEditorView(editable: editable)
                    .environment(state)
            }
        }
    }

    private func card(_ item: WallhavenItem, landscape: Bool) -> some View {
        Button { open(item) } label: {
            Color.clear
                .aspectRatio(landscape ? 16 / 10 : 9 / 16, contentMode: .fit)
                .overlay {
                    // `original` conserva la proporción de la imagen; `large` es un recorte
                    // horizontal del centro y deforma los fondos verticales.
                    AsyncImage(url: URL(string: item.thumbs.original)) { phase in
                        if let image = phase.image {
                            image.resizable().aspectRatio(contentMode: .fill)
                        } else {
                            Rectangle().fill(.quaternary)
                        }
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    Text(item.resolution)
                        .font(.caption2.monospacedDigit().weight(.medium))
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

    /// Descarga la imagen completa y abre el editor. Si tocas otra mientras tanto,
    /// se cancela la anterior y se abre la nueva.
    private func open(_ item: WallhavenItem) {
        loadTask?.cancel()
        loadingID = item.id
        loadTask = Task {
            do {
                let image = try await state.explore.loadFullImage(item)
                guard !Task.isCancelled else { return }
                loadingID = nil
                editing = EditableImage(image: image, title: "Wallhaven \(item.id)", sourceURL: item.url)
            } catch {
                guard !Task.isCancelled, !(error is CancellationError),
                      (error as? URLError)?.code != .cancelled else { return }
                loadingID = nil
                state.errorMessage = "No se pudo descargar: \(error.localizedDescription)"
            }
        }
    }

    private func reload() {
        Task { await state.explore.search() }
    }
}
