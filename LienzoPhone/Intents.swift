import AppIntents
import UniformTypeIdentifiers

/// Acción de Atajos: entrega el siguiente fondo guardado en Lienzo.
/// Se combina con la acción del sistema «Establecer fondo de pantalla».
struct NextWallpaperIntent: AppIntent {
    static var title: LocalizedStringResource = "Siguiente fondo de Lienzo"
    static var description = IntentDescription(
        "Devuelve el siguiente fondo de tu biblioteca de Lienzo. Úsalo con «Establecer fondo de pantalla»."
    )

    @Parameter(title: "Aleatorio", default: true)
    var shuffle: Bool

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        let items = PhoneLibraryStorage.load()
        guard !items.isEmpty else { throw LienzoIntentError.emptyLibrary }

        let defaults = UserDefaults.standard
        let lastID = defaults.string(forKey: "intentLastWallpaperID")
        let pick: SavedWallpaper
        if shuffle {
            pick = items.filter { $0.id.uuidString != lastID }.randomElement() ?? items[0]
        } else {
            let index = items.firstIndex { $0.id.uuidString == lastID }.map { ($0 + 1) % items.count } ?? 0
            pick = items[index]
        }
        defaults.set(pick.id.uuidString, forKey: "intentLastWallpaperID")

        let file = IntentFile(fileURL: PhoneLibraryStorage.fileURL(for: pick), filename: pick.fileName, type: .jpeg)
        return .result(value: file)
    }
}

enum LienzoIntentError: Error, CustomLocalizedStringResourceConvertible {
    case emptyLibrary

    var localizedStringResource: LocalizedStringResource {
        "Tu biblioteca de Lienzo está vacía. Guarda algún fondo con «A Lienzo» primero."
    }
}

struct LienzoShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: NextWallpaperIntent(),
            phrases: ["Siguiente fondo de \(.applicationName)"],
            shortTitle: "Siguiente fondo",
            systemImageName: "photo.on.rectangle"
        )
    }
}
