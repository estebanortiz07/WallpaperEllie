# Lienzo · fondos de pantalla para macOS

App nativa (SwiftUI + AppKit) para explorar, guardar y aplicar fondos de pantalla en tu Mac,
incluidos **fondos en vivo (video)** al estilo Wallpaper Engine.

## Qué hace

- **Explorar Wallhaven**: busca en la API pública de [wallhaven.cc](https://wallhaven.cc) con filtros de orden
  (top, recientes, aleatorio…), periodo, resolución mínima, proporción (16:10 para MacBook, ultrawide…) y categorías.
  Scroll infinito y vista previa a tamaño completo.
- **Un clic para usarlo como fondo** o guardarlo en tu biblioteca.
- **Escritorio y pantalla de bloqueo por separado**: con clic derecho sobre un fondo eliges si va en ambos,
  solo en el escritorio o solo en la pantalla de bloqueo (también con el botón del candado al pasar el mouse).
- **Biblioteca local** con favoritos, búsqueda, orden, renombrar, eliminar y «Mostrar en Finder».
- **Importar** arrastrando o con ⌘I: imágenes (JPG, PNG, HEIC, WebP…), videos (MP4, MOV) y carpetas completas.
- **Proyectos de Wallpaper Engine**: si apuntas a una carpeta con `project.json` de tipo *video*
  (o a la carpeta del Workshop que tiene muchas), los importa con su título y etiquetas.
- **Fondos en vivo**: el video se reproduce en bucle detrás de los íconos del escritorio, en todas las pantallas
  y en todos los Spaces. Se pausa solo cuando:
  - una ventana o app a pantalla completa lo tapa,
  - la pantalla duerme o se bloquea la sesión,
  - estás con batería (opcional).
- **Rotación automática** cada 5 min… 1 día, a partir de favoritos, toda la biblioteca, solo imágenes o solo videos.
- **Barra de menús**: siguiente fondo, pausar o reanudar, silenciar y rotación sin abrir la ventana.
- API key de Wallhaven opcional guardada en el **Llavero**. Opción **abrir al iniciar sesión**.

## Compilar y ejecutar

Requisitos: **macOS 14 Sonoma o posterior** y **Xcode 15+ completo**, instalado desde la App Store.
Las Command Line Tools solas no bastan, porque no incluyen el complemento de macros de SwiftUI.
Tras instalar Xcode, ejecuta `sudo xcode-select -s /Applications/Xcode.app/Contents/Developer`.

```bash
cd lienzo-mac
./build-app.sh
open build/Lienzo.app
```

Para desarrollar con Xcode: `open Package.swift` y ejecuta el esquema **Lienzo** (⌘R).

> La app se firma *ad-hoc*. La primera vez, si macOS la bloquea, haz clic derecho en la app → **Abrir**.

## Dónde guarda las cosas

`~/Library/Application Support/Lienzo/`

- `Wallpapers/`: los archivos originales
- `Thumbnails/`: las miniaturas de la cuadrícula
- `Posters/`: un fotograma de cada video, que se usa como fondo estático de respaldo
- `library.json`: el índice (títulos, favoritos, origen…)

## Estructura

```
Sources/Lienzo/
├── App/        LienzoApp (ventana, barra de menús y Ajustes) y AppState (estado y rotación)
├── Models/     Wallpaper y los tipos de la API de Wallhaven
├── Services/   WallhavenClient, LibraryStore, DesktopController (imagen y video), Thumbnailer, Keychain
└── Views/      Explorar, Biblioteca, Ajustes y barra de menús
```

## Limitaciones conocidas

- macOS no permite elegir la pantalla de bloqueo por separado: siempre muestra el fondo del sistema.
  Para lograrlo, Lienzo pone la imagen de bloqueo como fondo del sistema y dibuja la del escritorio en
  una capa propia, debajo de los íconos. Si cierras Lienzo del todo, el escritorio muestra la imagen de bloqueo
  hasta que lo vuelvas a abrir (cerrar la ventana no basta para eso: la app sigue en la barra de menús).
  Los videos no se reproducen en la pantalla de bloqueo; ahí se usa un fotograma.

- macOS solo permite cambiar por API el fondo del **Space actual**. Los fondos en vivo sí aparecen en todos los Spaces.
- De Wallpaper Engine solo se admiten los proyectos de tipo **video**. Los de tipo *scene* (formato propietario)
  y *web* aún no.
- Wallhaven limita a 45 peticiones por minuto.

## Ideas para después

- Fondos *web* (HTML) con `WKWebView`, para los proyectos web de Wallpaper Engine.
- Un fondo distinto por pantalla.
- Más fuentes: Unsplash, Reddit (r/wallpapers), carpetas vigiladas o iCloud Drive.
- Colecciones propias y sincronización entre Macs.
