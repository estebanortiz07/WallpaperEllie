import SwiftUI

@main
struct LienzoPhoneApp: App {
    @State private var state = PhoneState()

    init() {
        // La caché por defecto es diminuta: con esta, las miniaturas y los fondos ya vistos
        // salen del disco en vez de volver a descargarse.
        URLCache.shared = URLCache(memoryCapacity: 64 * 1024 * 1024, diskCapacity: 512 * 1024 * 1024)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(state)
        }
    }
}

struct RootView: View {
    @Environment(PhoneState.self) private var state

    var body: some View {
        TabView {
            ExploreTab()
                .tabItem { Label("Explorar", systemImage: "sparkle.magnifyingglass") }
            LibraryTab()
                .tabItem { Label("Mis fondos", systemImage: "photo.stack") }
        }
        .minimizingTabBar()
        .overlay(alignment: .top) {
            if let toast = state.toast {
                Label(toast, systemImage: "checkmark.circle.fill")
                    .font(.callout.weight(.medium))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 11)
                    .glassSurface(Capsule())
                    .shadow(color: .black.opacity(0.15), radius: 12, y: 4)
                    .padding(.horizontal)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity).combined(with: .scale(scale: 0.9)))
                    .onTapGesture { state.toast = nil }
            }
        }
        .animation(.spring(duration: 0.4, bounce: 0.3), value: state.toast)
        .alert("Aviso", isPresented: Binding(
            get: { state.errorMessage != nil },
            set: { if !$0 { state.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(state.errorMessage ?? "")
        }
    }
}
