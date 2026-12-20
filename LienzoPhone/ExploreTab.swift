import SwiftUI

struct ExploreTab: View {
    @Environment(PhoneState.self) private var state
    @State private var editing: EditableImage?
    @State private var loadingID: String?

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
            .task { if model.items.isEmpty { await model.search() } }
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
                    AsyncImage(url: URL(string: item.thumbs.large)) { phase in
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
        }
        .buttonStyle(.plain)
        .disabled(loadingID != nil)
    }

    private func open(_ item: WallhavenItem) {
        loadingID = item.id
        Task {
            defer { loadingID = nil }
            do {
                let image = try await state.explore.loadFullImage(item)
                editing = EditableImage(image: image, title: "Wallhaven \(item.id)", sourceURL: item.url)
            } catch {
                state.errorMessage = "No se pudo descargar: \(error.localizedDescription)"
            }
        }
    }

    private func reload() {
        Task { await state.explore.search() }
    }
}
