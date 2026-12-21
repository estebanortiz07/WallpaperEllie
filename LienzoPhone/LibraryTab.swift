import PhotosUI
import SwiftUI

struct LibraryTab: View {
    @Environment(PhoneState.self) private var state
    @State private var pickerItem: PhotosPickerItem?
    @State private var editing: EditableImage?
    @State private var selected: SavedWallpaper?
    @State private var showHelp = false

    private let columns = [GridItem(.adaptive(minimum: 100), spacing: 8)]

    var body: some View {
        NavigationStack {
            Group {
                if state.items.isEmpty {
                    ContentUnavailableView {
                        Label("Aún no tienes fondos", systemImage: "iphone")
                    } description: {
                        Text("Elige uno en Explorar o importa una foto, ajusta el recorte y guárdalo aquí.")
                    } actions: {
                        PhotosPicker(selection: $pickerItem, matching: .images) {
                            Label("Importar de Fotos", systemImage: "photo.on.rectangle")
                                .padding(.horizontal, 6)
                                .padding(.vertical, 4)
                        }
                        .glassButton(prominent: true)
                    }
                } else {
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 8) {
                            ForEach(state.items) { item in
                                Button { selected = item } label: { thumbnail(item) }
                                    .buttonStyle(PressableStyle())
                                    .contextMenu {
                                        Button("Guardar en Fotos", systemImage: "photo.badge.plus") {
                                            Task { await state.saveToPhotos(item) }
                                        }
                                        Button("Eliminar", systemImage: "trash", role: .destructive) {
                                            state.delete(item)
                                        }
                                    }
                            }
                        }
                        .padding(.horizontal)
                        .padding(.bottom, 24)
                        .animation(.spring(duration: 0.35), value: state.items)
                    }
                }
            }
            .navigationTitle("Mis fondos")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showHelp = true } label: { Image(systemName: "questionmark.circle") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    PhotosPicker(selection: $pickerItem, matching: .images) {
                        Image(systemName: "plus")
                    }
                }
            }
            .onChange(of: pickerItem) { importPicked() }
            .fullScreenCover(item: $editing) { editable in
                CropEditorView(editable: editable)
                    .environment(state)
            }
            .sheet(item: $selected) { item in
                SavedDetailView(item: item)
                    .environment(state)
            }
            .sheet(isPresented: $showHelp) { HelpView() }
        }
    }

    private func thumbnail(_ item: SavedWallpaper) -> some View {
        Rectangle()
            .fill(.quaternary)
            .aspectRatio(CGFloat(item.width) / CGFloat(max(item.height, 1)), contentMode: .fit)
            .overlay {
                // Decodificada a tamaño de tarjeta (no los 1179×2556 del fondo) y en caché.
                CachedImage(url: PhoneLibraryStorage.fileURL(for: item), maxPixel: 500)
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func importPicked() {
        guard let pickerItem else { return }
        Task {
            defer { self.pickerItem = nil }
            guard let data = try? await pickerItem.loadTransferable(type: Data.self),
                  let image = try? await ImageDownloader.decode(data) else {
                state.errorMessage = PhoneError.badImage.localizedDescription
                return
            }
            editing = EditableImage(preview: image, title: "Foto importada")
        }
    }
}

struct SavedDetailView: View {
    @Environment(PhoneState.self) private var state
    @Environment(\.dismiss) private var dismiss
    let item: SavedWallpaper

    private var url: URL { PhoneLibraryStorage.fileURL(for: item) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                // Decodificada a la medida de la hoja y en su cola, no a tamaño completo.
                Rectangle()
                    .fill(.quaternary)
                    .aspectRatio(CGFloat(item.width) / CGFloat(max(item.height, 1)), contentMode: .fit)
                    .overlay { CachedImage(url: url, maxPixel: 1600) }
                    .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                    .shadow(color: .black.opacity(0.2), radius: 16, y: 6)
                    .frame(maxHeight: .infinity)

                Text("\(item.width)×\(item.height)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)

                GlassGroup(spacing: 10) {
                    HStack(spacing: 10) {
                        ShareLink(item: url) {
                            Label("Compartir", systemImage: "square.and.arrow.up")
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                        }
                        .glassButton()
                        Button {
                            Task { await state.saveToPhotos(item) }
                        } label: {
                            Label("A Fotos", systemImage: "photo.badge.plus")
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                        }
                        .glassButton(prominent: true)
                    }
                    .font(.body.weight(.semibold))
                }
            }
            .padding()
            .navigationTitle(item.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cerrar") { dismiss() } }
                ToolbarItem(placement: .destructiveAction) {
                    Button(role: .destructive) {
                        state.delete(item)
                        dismiss()
                    } label: {
                        Image(systemName: "trash")
                    }
                }
            }
        }
    }
}

struct HelpView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Poner un fondo a mano") {
                    Text("1. Ajusta el recorte y toca **A Fotos**.")
                    Text("2. Ve a **Ajustes → Fondo de pantalla → Añadir nuevo fondo → Fotos** y elígelo.")
                }
                Section("Cambiarlo solo, con Atajos") {
                    Text("1. Guarda varios fondos con **A Lienzo**.")
                    Text("2. Abre **Atajos → Automatización → Nueva automatización** y elige cuándo: cada día a una hora, al conectar el cargador…")
                    Text("3. Añade la acción **Siguiente fondo de Lienzo**.")
                    Text("4. Debajo, añade **Establecer fondo de pantalla**, elige pantalla de bloqueo, de inicio o ambas, y desactiva «Mostrar vista previa».")
                    Text("5. Activa **Ejecutar inmediatamente** para que no te pregunte cada vez.")
                }
                Section {
                    Text("iOS no deja que las apps cambien el fondo por sí solas: por eso se hace con Atajos o desde Ajustes.")
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Cómo usar los fondos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Listo") { dismiss() } }
            }
        }
    }
}
