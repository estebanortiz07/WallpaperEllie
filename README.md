# Lienzo · fondos de pantalla para macOS y iPhone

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
- **Barra de menús**: un panel con el fondo actual, siguiente fondo, pausar o reanudar, silenciar y rotación
  sin abrir la ventana.
- **Liquid Glass** en macOS 26 (compilando con Xcode 26): filtros flotantes, botones, tarjeta del fondo
  actual, avisos y panel de la barra de menús de cristal; en macOS 14 y 15 usa materiales translúcidos.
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

## App para iPhone

Está en `LienzoPhone/` (proyecto `LienzoPhone.xcodeproj`) y comparte con la de Mac el código de
Wallhaven (`Sources/Lienzo/Shared/`).

- **Wallhaven, solo fondos horizontales en 4K o más** (los verticales de Wallhaven son casi todos el mismo
  estilo de ilustración). Temas rápidos, búsqueda, orden y anime desactivado por defecto.
- **Vista celular** (por defecto): cada fondo se ve ya recortado como la pantalla del iPhone, con el mismo
  recorte inteligente del editor. Primero sale desde la miniatura y, en las tarjetas que ves, se cambia por el
  recorte desde la imagen completa (unos 6 MB cada una; con el Modo de datos reducidos no se descarga).
  **Original** muestra la imagen horizontal completa.
- **Liquid Glass** en iOS 26 (compilando con Xcode 26): filtros, selector de vista, botones, avisos y
  barra de pestañas de cristal; en iOS 17 y 18 usa materiales translúcidos. Respuesta háptica, tarjetas
  que se hunden al tocarlas y el color dominante de cada fondo mientras carga.
- **Recorte inteligente**: Vision busca caras o la zona más llamativa y centra el encuadre ahí,
  con el sujeto un poco por debajo del centro para dejar sitio al reloj.
- **Editor con vista previa realista**: la forma de tu pantalla con la Isla Dinámica, el reloj de la
  pantalla de bloqueo o los íconos de inicio encima. Arrastra, pellizca o toca dos veces para el recorte
  automático. Avisa si la imagen se verá borrosa.
- **Exporta a la resolución exacta** de tu modelo (por ejemplo 1179×2556).
- **Guarda en Fotos** o en la biblioteca de Lienzo. También puedes importar tus propias fotos.
- **Acción de Atajos «Siguiente fondo de Lienzo»**: combinada con «Establecer fondo de pantalla» en una
  automatización, cambia el fondo sola (iOS no deja que las apps lo hagan directamente).

### Instalarla en tu iPhone

1. En Xcode → Settings → Components, instala **iOS**.
2. Abre `LienzoPhone.xcodeproj`.
3. Selecciona el proyecto → target **LienzoPhone** → **Signing & Capabilities** → en *Team* elige tu Apple ID
   (*Add an Account…* si no aparece). Si dice que el *Bundle Identifier* no está disponible, cámbialo por otro
   único (por ejemplo, añade tu nombre al final).
4. Conecta el iPhone por cable y elígelo arriba, en la lista de dispositivos.
5. En el iPhone activa **Ajustes → Privacidad y seguridad → Modo de desarrollador** (se reinicia).
6. En Xcode pulsa ▶︎ (⌘R).
7. La primera vez, en el iPhone: **Ajustes → General → VPN y gestión de dispositivos** → confía en tu Apple ID.

Con un Apple ID gratuito la app caduca a los 7 días: vuelve a pulsar ▶︎ en Xcode para renovarla.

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
├── Models/     Wallpaper
├── Shared/     Tipos y cliente de la API de Wallhaven (también los usa el iPhone)
├── Services/   LibraryStore, DesktopController (imagen y video), Thumbnailer, Keychain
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
- Más fuentes: carpetas vigiladas o iCloud Drive.
- Colecciones propias y sincronización entre Macs.
