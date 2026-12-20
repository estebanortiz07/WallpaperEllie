import SwiftUI

/// Imagen lista para recortar. Se puede abrir primero con una vista previa pequeña
/// y cargar la imagen completa mientras tanto.
struct EditableImage: Identifiable {
    typealias FullLoader = @Sendable (_ progress: @escaping @Sendable (Double) -> Void) async throws -> CGImage

    let id = UUID()
    let preview: CGImage
    let title: String
    var sourceURL: String?
    /// `nil` si `preview` ya es la imagen completa (por ejemplo, una foto importada).
    var loadFull: FullLoader?
}

struct CropEditorView: View {
    enum Guides: String, CaseIterable, Identifiable {
        case lock, home, none
        var id: String { rawValue }
        var title: String {
            switch self {
            case .lock: return "Bloqueo"
            case .home: return "Inicio"
            case .none: return "Limpio"
            }
        }
    }

    @Environment(PhoneState.self) private var state
    @Environment(\.dismiss) private var dismiss
    let editable: EditableImage

    /// Imagen completa: es la que se recorta al guardar.
    @State private var image: CGImage
    /// Copia más ligera para pintar la vista previa mientras arrastras: mover una textura
    /// de 6000 px en cada fotograma no aporta nada en una pantalla de este tamaño.
    @State private var displayImage: CGImage
    @State private var isFullQuality: Bool
    @State private var progress: Double = 0
    @State private var loadFailed = false
    @State private var screen = ScreenSpec(pixelSize: CGSize(width: 1179, height: 2556))
    @State private var crop: CGRect = .zero
    @State private var guides: Guides = .lock
    @State private var lastTranslation: CGSize = .zero
    @State private var lastMagnification: CGFloat = 1
    @State private var isSaving = false

    init(editable: EditableImage) {
        self.editable = editable
        _image = State(initialValue: editable.preview)
        _displayImage = State(initialValue: editable.preview)
        _isFullQuality = State(initialValue: editable.loadFull == nil)
    }

    private var imageSize: CGSize { CGSize(width: image.width, height: image.height) }

    /// Cuántos píxeles de la imagen hay por cada píxel de la pantalla (menos de 1 = se amplía).
    private var detail: CGFloat { crop.width > 0 ? crop.width / screen.pixelSize.width : 1 }

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                GeometryReader { geo in
                    let frame = fit(aspect: screen.aspect, in: geo.size)
                    phone(size: frame)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                Picker("Guías", selection: $guides) {
                    ForEach(Guides.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)

                qualityLabel

                HStack(spacing: 10) {
                    Button { autoCrop() } label: {
                        Label("Auto", systemImage: "wand.and.stars")
                    }
                    .buttonStyle(.bordered)

                    Button { save(toPhotos: false) } label: {
                        Label("A Lienzo", systemImage: "square.and.arrow.down")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)

                    Button { save(toPhotos: true) } label: {
                        Label("A Fotos", systemImage: "photo.badge.plus")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }
                .disabled(isSaving || crop == .zero || !isFullQuality)
                .padding(.horizontal)
                .padding(.bottom, 8)
            }
            .navigationTitle("Ajustar fondo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { dismiss() }
                }
            }
            .overlay {
                if isSaving { ProgressView().controlSize(.large) }
            }
        }
        .task {
            screen = ScreenSpec.current
            // El encuadre se calcula sobre la vista previa, así aparece enseguida.
            crop = await SmartCrop.suggest(for: image, aspect: screen.aspect)
            await loadFullQuality()
        }
    }

    // MARK: - Vista previa

    private func phone(size: CGSize) -> some View {
        let scale = crop.width > 0 ? size.width / crop.width : 0
        let corner = size.width * 0.13
        return Color.black
            .frame(width: size.width, height: size.height)
            .overlay(alignment: .topLeading) {
                Image(decorative: displayImage, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: imageSize.width * scale, height: imageSize.height * scale)
                    .offset(x: -crop.minX * scale, y: -crop.minY * scale)
            }
            .overlay { PhoneGuides(kind: guides, size: size) }
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .strokeBorder(.secondary.opacity(0.6), lineWidth: 1)
            }
            .contentShape(Rectangle())
            .gesture(dragGesture(scale: scale).simultaneously(with: zoomGesture))
            .onTapGesture(count: 2) { autoCrop() }
    }

    private var qualityLabel: some View {
        Group {
            if loadFailed {
                Label("No se pudo descargar en alta calidad", systemImage: "wifi.exclamationmark")
                    .foregroundStyle(.orange)
            } else if !isFullQuality {
                HStack(spacing: 8) {
                    if progress > 0 {
                        ProgressView(value: progress).frame(width: 80)
                        Text("Alta calidad… \(Int(progress * 100)) %")
                    } else {
                        ProgressView().controlSize(.small)
                        Text("Descargando en alta calidad…")
                    }
                }
                .foregroundStyle(.secondary)
            } else if crop == .zero {
                Label("Buscando el mejor encuadre…", systemImage: "sparkle.magnifyingglass")
                    .foregroundStyle(.secondary)
            } else if detail < 0.7 {
                Label("Resolución baja: se verá borroso", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            } else if detail < 1 {
                Label("Se amplía un poco", systemImage: "info.circle")
                    .foregroundStyle(.secondary)
            } else {
                Label("Nitidez perfecta para tu pantalla", systemImage: "checkmark.seal.fill")
                    .foregroundStyle(.green)
            }
        }
        .font(.footnote)
    }

    // MARK: - Gestos

    private func dragGesture(scale: CGFloat) -> some Gesture {
        DragGesture()
            .onChanged { value in
                guard scale > 0 else { return }
                let dx = value.translation.width - lastTranslation.width
                let dy = value.translation.height - lastTranslation.height
                lastTranslation = value.translation
                var r = crop
                r.origin.x -= dx / scale
                r.origin.y -= dy / scale
                crop = SmartCrop.clamp(r, to: imageSize)
            }
            .onEnded { _ in lastTranslation = .zero }
    }

    private var zoomGesture: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                let factor = value.magnification / lastMagnification
                lastMagnification = value.magnification
                zoom(by: factor)
            }
            .onEnded { _ in lastMagnification = 1 }
    }

    /// Acerca (factor > 1) o aleja manteniendo el centro del encuadre.
    private func zoom(by factor: CGFloat) {
        guard factor > 0, crop.width > 0 else { return }
        let maxSize = SmartCrop.largestRect(aspect: screen.aspect, in: imageSize)
        let minWidth = max(maxSize.width * 0.15, 64)
        let width = min(max(crop.width / factor, minWidth), maxSize.width)
        let height = width / screen.aspect
        let rect = CGRect(x: crop.midX - width / 2, y: crop.midY - height / 2, width: width, height: height)
        crop = SmartCrop.clamp(rect, to: imageSize)
    }

    // MARK: - Carga

    /// Cambia la vista previa por la imagen completa sin mover el encuadre.
    private func loadFullQuality() async {
        guard let loadFull = editable.loadFull else { return }
        do {
            let full = try await loadFull { value in
                Task { @MainActor in progress = value }
            }
            let display = await Task.detached(priority: .userInitiated) {
                SmartCrop.downscaled(full, maxPixel: 3072) ?? full
            }.value
            let preview = image
            let sx = CGFloat(full.width) / CGFloat(preview.width)
            let sy = CGFloat(full.height) / CGFloat(preview.height)
            let fullSize = CGSize(width: full.width, height: full.height)
            let maxSize = SmartCrop.largestRect(aspect: screen.aspect, in: fullSize)
            let width = min(crop.width * sx, maxSize.width)
            let height = width / screen.aspect
            let rect = CGRect(x: crop.midX * sx - width / 2, y: crop.midY * sy - height / 2,
                              width: width, height: height)
            image = full
            displayImage = display
            crop = SmartCrop.clamp(rect, to: fullSize)
            isFullQuality = true
        } catch {
            if !Task.isCancelled { loadFailed = true }
        }
    }

    // MARK: - Acciones

    private func autoCrop() {
        Task {
            let suggestion = await SmartCrop.suggest(for: image, aspect: screen.aspect)
            withAnimation(.spring(duration: 0.35)) { crop = suggestion }
        }
    }

    private func save(toPhotos: Bool) {
        isSaving = true
        let crop = crop, image = image, pixelSize = screen.pixelSize
        Task {
            defer { isSaving = false }
            let rendered = await Task.detached(priority: .userInitiated) {
                SmartCrop.render(image, crop: crop, to: pixelSize)
            }.value
            guard let rendered, let data = rendered.jpegData(compressionQuality: 0.92) else {
                state.errorMessage = PhoneError.badImage.localizedDescription
                return
            }
            do {
                if toPhotos {
                    try await state.saveToPhotos(data)
                    state.showToast("Guardado en Fotos. Ve a Ajustes → Fondo de pantalla.")
                } else {
                    try state.add(rendered, title: editable.title, sourceURL: editable.sourceURL)
                    state.showToast("Guardado en tu biblioteca de Lienzo")
                }
                dismiss()
            } catch {
                state.errorMessage = error.localizedDescription
            }
        }
    }

    private func fit(aspect: CGFloat, in size: CGSize) -> CGSize {
        let available = CGSize(width: max(size.width - 32, 1), height: max(size.height - 8, 1))
        if available.width / available.height > aspect {
            return CGSize(width: available.height * aspect, height: available.height)
        }
        return CGSize(width: available.width, height: available.width / aspect)
    }
}

/// Dibuja encima de la vista previa lo que tapa el fondo en el iPhone real:
/// la Isla Dinámica, el reloj de la pantalla de bloqueo o los íconos de inicio.
struct PhoneGuides: View {
    let kind: CropEditorView.Guides
    let size: CGSize

    private var w: CGFloat { size.width }

    var body: some View {
        ZStack(alignment: .top) {
            if kind != .none {
                Capsule()
                    .fill(.black)
                    .frame(width: w * 0.32, height: w * 0.095)
                    .padding(.top, w * 0.03)
            }
            switch kind {
            case .lock: lock
            case .home: home
            case .none: EmptyView()
            }
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .allowsHitTesting(false)
    }

    private var lock: some View {
        VStack(spacing: 0) {
            Text(Date.now, format: .dateTime.weekday(.wide).day().month(.wide))
                .font(.system(size: w * 0.05, weight: .semibold))
                .padding(.top, w * 0.2)
            Text("9:41")
                .font(.system(size: w * 0.26, weight: .bold, design: .rounded))
                .monospacedDigit()
            Spacer()
            HStack {
                circle("flashlight.off.fill")
                Spacer()
                circle("camera.fill")
            }
            .padding(.horizontal, w * 0.11)
            .padding(.bottom, w * 0.12)
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.35), radius: 6)
    }

    private func circle(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: w * 0.05))
            .frame(width: w * 0.14, height: w * 0.14)
            .background(.ultraThinMaterial, in: Circle())
    }

    private var home: some View {
        let icon = w * 0.15
        let columns = Array(repeating: GridItem(.fixed(icon), spacing: w * 0.07), count: 4)
        return VStack {
            LazyVGrid(columns: columns, spacing: w * 0.09) {
                ForEach(0..<20, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: icon * 0.24, style: .continuous)
                        .fill(.white.opacity(0.3))
                        .frame(width: icon, height: icon)
                }
            }
            .padding(.top, w * 0.2)
            Spacer()
            HStack(spacing: w * 0.07) {
                ForEach(0..<4, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: icon * 0.24, style: .continuous)
                        .fill(.white.opacity(0.35))
                        .frame(width: icon, height: icon)
                }
            }
            .padding(w * 0.04)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: w * 0.09, style: .continuous))
            .padding(.bottom, w * 0.04)
        }
    }
}
