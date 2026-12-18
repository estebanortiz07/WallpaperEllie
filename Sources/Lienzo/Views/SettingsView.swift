import SwiftUI

struct SettingsView: View {
    @Environment(AppState.self) private var state
    @State private var apiKey = ""
    @State private var launchAtLogin = false

    var body: some View {
        @Bindable var state = state
        Form {
            Section("Rotación automática") {
                Picker("Cambiar fondo", selection: $state.rotationMinutes) {
                    ForEach(RotationOption.all, id: \.minutes) { Text($0.title).tag($0.minutes) }
                }
                Picker("Usar fondos de", selection: $state.rotationSource) {
                    ForEach(RotationSource.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Orden aleatorio", isOn: $state.shuffle)
                Button("Cambiar ahora") { state.next() }
            }

            Section {
                Toggle("Silenciar videos", isOn: $state.muteVideos)
                Toggle("Pausar con batería", isOn: $state.pauseOnBattery)
            } header: {
                Text("Fondos en vivo")
            } footer: {
                Text("Los videos también se pausan solos cuando una ventana o app a pantalla completa los tapa, y cuando la pantalla duerme.")
                    .foregroundStyle(.secondary)
            }

            Section {
                LabeledContent("Pantalla de bloqueo") {
                    if let lock = state.lockScreenWallpaper {
                        Text(lock.title)
                    } else {
                        Text(state.hasSeparateLockScreen ? "Fondo anterior de macOS" : "Igual que el escritorio")
                            .foregroundStyle(.secondary)
                    }
                }
                if state.hasSeparateLockScreen {
                    Button("Usar el mismo fondo que el escritorio") { state.unifyLockScreen() }
                }
            } header: {
                Text("Escritorio y pantalla de bloqueo")
            } footer: {
                Text("Para elegir dónde va un fondo, haz clic derecho sobre él. Con fondos distintos, macOS muestra el de bloqueo y Lienzo dibuja el del escritorio encima, debajo de los íconos. Por eso Lienzo debe seguir abierto, aunque sea solo en la barra de menús.")
                    .foregroundStyle(.secondary)
            }

            Section {
                SecureField("API key (opcional)", text: $apiKey)
                HStack {
                    Link("Obtener mi API key", destination: URL(string: "https://wallhaven.cc/settings/account")!)
                    Spacer()
                    Button("Guardar") { state.saveAPIKey(apiKey) }
                        .disabled(apiKey == state.wallhavenAPIKey)
                }
            } header: {
                Text("Wallhaven")
            } footer: {
                Text("No hace falta para explorar. La API key se guarda en el Llavero de macOS y sirve para usar los filtros de tu cuenta.")
                    .foregroundStyle(.secondary)
            }

            Section("General") {
                Toggle("Abrir Lienzo al iniciar sesión", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, newValue in
                        if newValue != state.launchAtLogin { state.launchAtLogin = newValue }
                    }
                Button("Mostrar carpeta de la biblioteca") { state.showLibraryFolder() }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            apiKey = state.wallhavenAPIKey
            launchAtLogin = state.launchAtLogin
        }
    }
}
