import AppKit
import SwiftUI

@main
struct LienzoApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var state = AppState.shared

    init() {
        // Caché más grande: las miniaturas de Wallhaven ya vistas salen del disco.
        URLCache.shared = URLCache(memoryCapacity: 64 * 1024 * 1024, diskCapacity: 512 * 1024 * 1024)
    }

    var body: some Scene {
        WindowGroup("Lienzo", id: "main") {
            ContentView()
                .environment(state)
                .frame(minWidth: 920, minHeight: 600)
        }
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Importar fondos…") { state.showImporter = true }
                    .keyboardShortcut("i")
                Button("Siguiente fondo") { state.next() }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
            }
        }

        MenuBarExtra("Lienzo", systemImage: "photo.on.rectangle.angled") {
            MenuBarView()
                .environment(state)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environment(state)
                .frame(width: 520)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        MainActor.assumeIsolated { AppState.shared.restoreOnLaunch() }
    }

    /// Cerrar la ventana no cierra la app: el fondo en vivo y la rotación siguen
    /// funcionando desde la barra de menús.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
