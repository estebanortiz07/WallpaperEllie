import AppKit
import ImageIO
import SwiftUI

// Liquid Glass (macOS 26) con alternativa para macOS 14 y 15.
//
// `#if compiler(>=6.2)`: los tipos de Liquid Glass solo existen desde Xcode 26. Con un Xcode
// anterior la app compila igual y usa los materiales translúcidos de siempre.

extension View {
    /// Superficie de cristal con la forma dada. `tint` colorea el cristal (p. ej. un filtro activo)
    /// e `interactive` hace que reaccione al puntero como los controles del sistema.
    @ViewBuilder
    func glassSurface<S: Shape>(_ shape: S, tint: Color? = nil, interactive: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            self.glassEffect(MacGlass.make(tint: tint, interactive: interactive), in: shape)
        } else {
            legacyGlass(shape, tint: tint)
        }
        #else
        legacyGlass(shape, tint: tint)
        #endif
    }

    /// Botón de cristal; `prominent` lo rellena con el color de acento (la acción principal).
    @ViewBuilder
    func glassButton(prominent: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            if prominent {
                self.buttonStyle(.glassProminent)
            } else {
                self.buttonStyle(.glass)
            }
        } else {
            legacyButton(prominent: prominent)
        }
        #else
        legacyButton(prominent: prominent)
        #endif
    }

    private func legacyGlass<S: Shape>(_ shape: S, tint: Color?) -> some View {
        background {
            ZStack {
                shape.fill(.regularMaterial)
                if let tint { shape.fill(tint.opacity(0.85)) }
                shape.stroke(.white.opacity(0.15), lineWidth: 0.5)
            }
        }
    }

    @ViewBuilder
    private func legacyButton(prominent: Bool) -> some View {
        if prominent {
            self.buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
        } else {
            self.buttonStyle(.bordered).buttonBorderShape(.capsule)
        }
    }
}

#if compiler(>=6.2)
@available(macOS 26.0, *)
private enum MacGlass {
    static func make(tint: Color?, interactive: Bool) -> Glass {
        var glass = Glass.regular
        if let tint { glass = glass.tint(tint) }
        if interactive { glass = glass.interactive() }
        return glass
    }
}
#endif

/// Agrupa piezas de cristal cercanas para que se fundan entre sí al moverse (macOS 26).
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 8
    @ViewBuilder var content: Content

    var body: some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
        #else
        content
        #endif
    }
}

/// Coloca las piezas en fila y salta a la línea siguiente cuando no caben.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, lineHeight: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                y += lineHeight + lineSpacing
                x = 0
                lineHeight = 0
            }
            widest = max(widest, x + size.width)
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
        return CGSize(width: proposal.width ?? widest, height: y + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, lineHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                y += lineHeight + lineSpacing
                x = bounds.minX
                lineHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}

/// Píldora de filtro que se enciende y se apaga (General, Anime…).
struct GlassChip: View {
    let title: String
    var systemImage: String?
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let systemImage { Image(systemName: systemImage) }
                Text(title)
            }
            .font(.callout.weight(.medium))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .foregroundStyle(isOn ? Color.white : Color.primary)
            .glassSurface(Capsule(), tint: isOn ? Color.accentColor : nil, interactive: true)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .animation(.snappy(duration: 0.2), value: isOn)
    }
}

/// Botón redondo de cristal con un símbolo, para encima de las imágenes.
struct GlassIconButton: View {
    let systemImage: String
    var help: String = ""
    var tint: Color?
    var size: CGFloat = 30
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(tint ?? .primary)
                .frame(width: size, height: size)
                .glassSurface(Circle(), interactive: true)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// Insignia pequeña sobre una imagen («En uso», «Bloqueo», duración del video…).
struct GlassBadge: View {
    let text: String
    var systemImage: String?

    var body: some View {
        HStack(spacing: 3) {
            if let systemImage { Image(systemName: systemImage) }
            Text(text)
        }
        .font(.caption2.weight(.semibold))
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .glassSurface(Capsule())
    }
}

/// Tarjetas vacías que «respiran» mientras llega la primera página.
struct PlaceholderGrid: View {
    var minimum: CGFloat = 240
    var count = 12

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: minimum), spacing: 16)], spacing: 16) {
                ForEach(0..<count, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(.quaternary)
                        .aspectRatio(16 / 10, contentMode: .fit)
                }
            }
            .padding(20)
        }
        .phaseAnimator([false, true]) { content, dim in
            content.opacity(dim ? 0.45 : 1)
        } animation: { _ in
            .easeInOut(duration: 0.9)
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Imágenes de internet con caché

/// Miniaturas de internet ya decodificadas, en memoria. `AsyncImage` no guarda nada:
/// al hacer scroll de ida y vuelta volvía a descargar y decodificar cada una.
@MainActor
final class RemoteImageCache {
    static let shared = RemoteImageCache()

    private let cache: NSCache<NSURL, NSImage> = {
        let c = NSCache<NSURL, NSImage>()
        c.countLimit = 500
        return c
    }()
    private var inFlight: [URL: Task<NSImage?, Never>] = [:]

    func cached(_ url: URL) -> NSImage? { cache.object(forKey: url as NSURL) }

    func image(for url: URL, maxPixel: Int = 900) async -> NSImage? {
        if let hit = cached(url) { return hit }
        if let running = inFlight[url] { return await running.value }
        let task = Task<NSImage?, Never> { await Self.load(url, maxPixel: maxPixel) }
        inFlight[url] = task
        let image = await task.value
        inFlight[url] = nil
        if let image { cache.setObject(image, forKey: url as NSURL) }
        return image
    }

    /// Descarga y decodifica fuera del hilo principal; reintenta una vez si falla la red.
    private nonisolated static func load(_ url: URL, maxPixel: Int) async -> NSImage? {
        var data: Data?
        for attempt in 0..<2 {
            if attempt > 0 { try? await Task.sleep(for: .milliseconds(700)) }
            if let result = try? await URLSession.shared.data(from: url) {
                let ok = (result.1 as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } ?? true
                if ok {
                    data = result.0
                    break
                }
            }
        }
        guard let data else { return nil }
        return await Task.detached(priority: .utility) { () -> NSImage? in
            guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            ]
            guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
            return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        }.value
    }
}

/// Imagen de internet que rellena su espacio, con el color dominante mientras carga.
struct RemoteImage: View {
    let url: URL?
    var placeholder: Color = Color.secondary.opacity(0.15)
    var maxPixel: Int = 900

    @State private var image: NSImage?

    init(url: URL?, placeholder: Color = Color.secondary.opacity(0.15), maxPixel: Int = 900) {
        self.url = url
        self.placeholder = placeholder
        self.maxPixel = maxPixel
        _image = State(initialValue: url.flatMap { RemoteImageCache.shared.cached($0) })
    }

    var body: some View {
        placeholder
            .overlay {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .transition(.opacity)
                }
            }
            .clipped()
            .task(id: url) {
                guard let url, image == nil else { return }
                let loaded = await RemoteImageCache.shared.image(for: url, maxPixel: maxPixel)
                withAnimation(.easeOut(duration: 0.25)) { image = loaded }
            }
    }
}
