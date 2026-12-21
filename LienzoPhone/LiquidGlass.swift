import SwiftUI

// Liquid Glass (iOS 26) con alternativa para iOS 17 y 18.
//
// `#if compiler(>=6.2)`: los tipos de Liquid Glass solo existen desde Xcode 26. Con un Xcode
// anterior la app compila igual y usa los materiales translúcidos de siempre.

extension View {
    /// Superficie de cristal con la forma dada. `tint` colorea el cristal (p. ej. el elemento
    /// elegido) e `interactive` hace que reaccione al toque como los controles del sistema.
    @ViewBuilder
    func glassSurface<S: Shape>(_ shape: S, tint: Color? = nil, interactive: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.glassEffect(LiquidGlass.make(tint: tint, interactive: interactive), in: shape)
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
        if #available(iOS 26.0, *) {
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

    /// En iOS 26 la barra de pestañas se encoge al bajar por la cuadrícula y vuelve al subir.
    @ViewBuilder
    func minimizingTabBar() -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.tabBarMinimizeBehavior(.onScrollDown)
        } else {
            self
        }
        #else
        self
        #endif
    }

    private func legacyGlass<S: Shape>(_ shape: S, tint: Color?) -> some View {
        background {
            ZStack {
                shape.fill(.ultraThinMaterial)
                if let tint { shape.fill(tint.opacity(0.85)) }
                shape.stroke(.white.opacity(0.18), lineWidth: 0.5)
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
@available(iOS 26.0, *)
private enum LiquidGlass {
    static func make(tint: Color?, interactive: Bool) -> Glass {
        var glass = Glass.regular
        if let tint { glass = glass.tint(tint) }
        if interactive { glass = glass.interactive() }
        return glass
    }
}
#endif

/// Agrupa piezas de cristal cercanas para que se fundan entre sí al moverse (iOS 26).
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 8
    @ViewBuilder var content: Content

    var body: some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
        #else
        content
        #endif
    }
}

/// Selector de opciones en una cápsula de cristal; la opción elegida se desliza con un muelle.
struct GlassSegmented<Option: Hashable & Identifiable>: View {
    @Binding var selection: Option
    let options: [Option]
    let title: (Option) -> String
    let icon: ((Option) -> String)?

    @Namespace private var namespace

    init(selection: Binding<Option>, options: [Option], title: @escaping (Option) -> String,
         icon: ((Option) -> String)? = nil) {
        _selection = selection
        self.options = options
        self.title = title
        self.icon = icon
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options) { option in
                let isSelected = option == selection
                Button {
                    guard !isSelected else { return }
                    withAnimation(.spring(duration: 0.32, bounce: 0.22)) { selection = option }
                } label: {
                    HStack(spacing: 6) {
                        if let icon { Image(systemName: icon(option)) }
                        Text(title(option))
                    }
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity)
                    .foregroundStyle(isSelected ? Color.white : Color.primary)
                    .background {
                        if isSelected {
                            Capsule()
                                .fill(Color.accentColor)
                                .matchedGeometryEffect(id: "selection", in: namespace)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .glassSurface(Capsule())
        .sensoryFeedback(.selection, trigger: selection)
    }
}

/// Botón que se encoge un poco al pulsarlo, con muelle: da respuesta inmediata al toque.
struct PressableStyle: ButtonStyle {
    var scale: CGFloat = 0.96

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .brightness(configuration.isPressed ? -0.04 : 0)
            .animation(.spring(duration: 0.28, bounce: 0.35), value: configuration.isPressed)
    }
}

extension Color {
    /// Color a partir de un hexadecimal como «#424153» (los colores dominantes de Wallhaven).
    init?(hex: String) {
        let digits = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        self.init(red: Double((value >> 16) & 0xFF) / 255,
                  green: Double((value >> 8) & 0xFF) / 255,
                  blue: Double(value & 0xFF) / 255)
    }
}
