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
        var icon: String {
            switch self {
            case .lock: return "lock.fill"
            case .home: return "square.grid.2x2.fill"
            case .none: return "eye.slash"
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
    @State private var isSaving = false
    @State private var autoCount = 0
    @State private var savedCount = 0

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
            GeometryReader { geo in
                let frame = fit(aspect: screen.aspect, in: geo.size)
                CropCanvas(crop: $crop, image: displayImage, imageSize: imageSize, aspect: screen.aspect,
                           guides: guides, size: frame, onDoubleTap: autoCrop)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.top, 4)
            .safeAreaInset(edge: .bottom, spacing: 12) { controls }
            .background { ambientBackground }
            .navigationTitle("Ajustar fondo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Cancelar")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { autoCrop() } label: { Image(systemName: "wand.and.stars") }
                        .accessibilityLabel("Encuadre automático")
                        .disabled(crop == .zero)
                }
            }
            .overlay {
                if isSaving {
                    ProgressView()
                        .controlSize(.large)
                        .padding(28)
                        .glassSurface(RoundedRectangle(cornerRadius: 24, style: .continuous))
                        .transition(.scale(scale: 0.85).combined(with: .opacity))
                }
            }
            .animation(.spring(duration: 0.3), value: isSaving)
        }
        .preferredColorScheme(.dark)
        .sensoryFeedback(.impact(weight: .medium), trigger: autoCount)
        .sensoryFeedback(.success, trigger: savedCount)
        .task {
            screen = ScreenSpec.current
            // El encuadre se calcula sobre la vista previa, así aparece enseguida.
            let suggestion = await SmartCrop.suggest(for: image, aspect: screen.aspect)
            if crop == .zero { crop = suggestion }
            await loadFullQuality()
        }
    }

    // MARK: - Partes

    /// La propia foto, muy difuminada, de fondo: el editor se siente parte de la imagen.
    /// Se usa la miniatura (unos cientos de píxeles), así el desenfoque no cuesta nada.
    private var ambientBackground: some View {
        Image(decorative: editable.preview, scale: 1)
            .resizable()
            .aspectRatio(contentMode: .fill)
            .blur(radius: 50, opaque: true)
            .overlay(Color.black.opacity(0.45))
            .ignoresSafeArea()
            .allowsHitTesting(false)
    }

    private var controls: some View {
        VStack(spacing: 12) {
            GlassSegmented(selection: $guides, options: Guides.allCases,
                           title: { $0.title }, icon: { $0.icon })

            qualityLabel
                .frame(minHeight: 18)
                .animation(.smooth(duration: 0.25), value: isFullQuality)

            GlassGroup(spacing: 10) {
                HStack(spacing: 10) {
                    Button { save(toPhotos: false) } label: {
                        Label("A Lienzo", systemImage: "square.and.arrow.down")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .glassButton()

                    Button { save(toPhotos: true) } label: {
                        Label("A Fotos", systemImage: "photo.badge.plus")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .glassButton(prominent: true)
                }
                .font(.body.weight(.semibold))
            }
            .disabled(isSaving || crop == .zero || !isFullQuality)
        }
        .padding(.horizontal)
        .padding(.bottom, 6)
    }

    private var qualityLabel: some View {
        Group {
            if loadFailed {
                Label("No se pudo descargar en alta calidad", systemImage: "wifi.exclamationmark")
                    .foregroundStyle(.orange)
            } else if !isFullQuality {
                HStack(spacing: 8) {
                    if progress > 0 {
                        ProgressView(value: progress).frame(width: 80).tint(.white)
                        Text("Alta calidad… \(Int(progress * 100)) %").monospacedDigit()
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
                Label("Nitidez perfecta · arrastra o pellizca para ajustar", systemImage: "checkmark.seal.fill")
                    .foregroundStyle(.green)
            }
        }
        .font(.footnote)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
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
        guard crop != .zero else { return }
        autoCount += 1
        let current = image
        Task {
            let suggestion = await SmartCrop.suggest(for: current, aspect: screen.aspect)
            // Si mientras tanto llegó la imagen completa, este encuadre ya no vale.
            guard current === image else { return }
            withAnimation(.spring(duration: 0.4, bounce: 0.2)) { crop = suggestion }
        }
    }

    private func save(toPhotos: Bool) {
        isSaving = true
        let crop = crop, image = image, pixelSize = screen.pixelSize
        Task {
            defer { isSaving = false }
            // Recorte, escalado y JPEG de una vez, fuera del hilo principal: la animación no se traba.
            let data = await ImageWork.run(.editor, priority: .veryHigh) {
                SmartCrop.render(image, crop: crop, to: pixelSize)?.jpegData(compressionQuality: 0.92)
            }
            guard let data else {
                state.errorMessage = PhoneError.badImage.localizedDescription
                return
            }
            do {
                if toPhotos {
                    try await state.saveToPhotos(data)
                    state.showToast("Guardado en Fotos. Ve a Ajustes → Fondo de pantalla.")
                } else {
                    try await state.add(jpeg: data, pixelSize: pixelSize, title: editable.title,
                                        sourceURL: editable.sourceURL)
                    state.showToast("Guardado en tu biblioteca de Lienzo")
                }
                savedCount += 1
                try? await Task.sleep(for: .milliseconds(150))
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

/// Vista previa con forma de iPhone que se arrastra y se pellizca.
/// Mientras dura el gesto, el encuadre vive aquí dentro: así cada fotograma solo redibuja
/// la imagen y no todo el editor. Al soltar, se pasa al editor.
private struct CropCanvas: View {
    @Binding var crop: CGRect
    let image: CGImage
    /// Tamaño de la imagen en la que están las coordenadas de `crop`.
    let imageSize: CGSize
    let aspect: CGFloat
    let guides: CropEditorView.Guides
    let size: CGSize
    let onDoubleTap: () -> Void

    @State private var live: CGRect?
    @State private var lastTranslation: CGSize = .zero
    @State private var lastMagnification: CGFloat = 1

    var body: some View {
        let rect = live ?? crop
        let scale = rect.width > 0 ? size.width / rect.width : 0
        let corner = size.width * 0.13
        return Color.black
            .frame(width: size.width, height: size.height)
            .overlay(alignment: .topLeading) {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: imageSize.width * scale, height: imageSize.height * scale)
                    .offset(x: -rect.minX * scale, y: -rect.minY * scale)
            }
            .overlay { PhoneGuides(kind: guides, size: size) }
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .strokeBorder(.white.opacity(0.25), lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.35), radius: 24, y: 10)
            .scaleEffect(live == nil ? 1 : 0.985)
            .animation(.spring(duration: 0.3, bounce: 0.3), value: live == nil)
            .contentShape(Rectangle())
            .gesture(dragGesture(scale: scale).simultaneously(with: zoomGesture))
            .onTapGesture(count: 2, perform: onDoubleTap)
            .onChange(of: imageSize) {
                // Llegó la imagen completa: las coordenadas del gesto en curso ya no valen.
                live = nil
                lastTranslation = .zero
                lastMagnification = 1
            }
    }

    private func dragGesture(scale: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                guard scale > 0 else { return }
                let dx = value.translation.width - lastTranslation.width
                let dy = value.translation.height - lastTranslation.height
                lastTranslation = value.translation
                var r = live ?? crop
                r.origin.x -= dx / scale
                r.origin.y -= dy / scale
                live = SmartCrop.clamp(r, to: imageSize)
            }
            .onEnded { _ in commit() }
    }

    private var zoomGesture: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                let factor = value.magnification / lastMagnification
                lastMagnification = value.magnification
                zoom(by: factor)
            }
            .onEnded { _ in commit() }
    }

    private func commit() {
        if let live { crop = live }
        live = nil
        lastTranslation = .zero
        lastMagnification = 1
    }

    /// Acerca (factor > 1) o aleja manteniendo el centro del encuadre.
    private func zoom(by factor: CGFloat) {
        let current = live ?? crop
        guard factor > 0, current.width > 0 else { return }
        let maxSize = SmartCrop.largestRect(aspect: aspect, in: imageSize)
        let minWidth = max(maxSize.width * 0.15, 64)
        let width = min(max(current.width / factor, minWidth), maxSize.width)
        let height = width / aspect
        let rect = CGRect(x: current.midX - width / 2, y: current.midY - height / 2, width: width, height: height)
        live = SmartCrop.clamp(rect, to: imageSize)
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
