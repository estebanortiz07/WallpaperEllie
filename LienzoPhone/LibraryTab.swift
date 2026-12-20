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
                        PhotosPicker("Importar de Fotos", selection: $pickerItem, matching: .images)
                            .buttonStyle(.borderedProminent)
                    }
                } else {
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 8) {
                            ForEach(state.items) { item in
                                Button { selected = item } label: { thumbnail(item) }
                                    .buttonStyle(.plain)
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
        Color.clear
            .aspectRatio(CGFloat(item.width) / CGFloat(max(item.height, 1)), contentMode: .fit)
            .overlay {
                AsyncImage(url: PhoneLibraryStorage.fileURL(for: item)) { phase in
                    if let image = phase.image {
                        image.resizable().aspectRatio(contentMode: .fill)
                    } else {
                        Rectangle().fill(.quaternary)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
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
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().aspectRatio(contentMode: .fit)
                    } else {
                        ProgressView()
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .frame(maxHeight: .infinity)

                Text("\(item.width)×\(item.height)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)

                HStack {
                    ShareLink(item: url) { Label("Compartir", systemImage: "square.and.arrow.up") }
                        .buttonStyle(.bordered)
                    Button {
                        Task { await state.saveToPhotos(item) }
                    } label: {
                        Label("Guardar en Fotos", systemImage: "photo.badge.plus")
                    }
                    .buttonStyle(.borderedProminent)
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
