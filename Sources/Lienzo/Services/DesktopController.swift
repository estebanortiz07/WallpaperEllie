import AppKit
import AVFoundation
import IOKit.ps
import Observation

/// Vista cuyo layer es un AVPlayerLayer que rellena toda la pantalla.
final class PlayerView: NSView {
    private let playerLayer = AVPlayerLayer()

    init(player: AVPlayer) {
        super.init(frame: .zero)
        playerLayer.player = player
        playerLayer.videoGravity = .resizeAspectFill
        playerLayer.backgroundColor = NSColor.black.cgColor
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) no se usa") }

    override func makeBackingLayer() -> CALayer { playerLayer }
}

/// Vista que rellena la pantalla con una imagen (recortando, sin deformar).
final class ImageFillView: NSView {
    init(url: URL) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.contentsGravity = .resizeAspectFill
        layer?.contents = NSImage(contentsOf: url)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) no se usa") }
}

/// Aplica fondos en dos capas:
/// - **Sistema**: la imagen que macOS guarda como fondo, con `NSWorkspace.setDesktopImageURL`.
///   Es la que se ve en la pantalla de bloqueo.
/// - **Capa de Lienzo**: una ventana sin bordes por pantalla, al nivel del escritorio y debajo
///   de los íconos, con un video o una imagen. Permite que el escritorio muestre algo distinto
///   de la pantalla de bloqueo, y es como funcionan los fondos en vivo.
@MainActor
@Observable
final class DesktopController {
    enum Overlay: Equatable {
        case image(URL)
        case video(URL)
    }

    private struct Slot {
        let window: NSWindow
        let player: AVQueuePlayer?
        let looper: AVPlayerLooper?
    }

    private(set) var overlay: Overlay?
    private(set) var userPaused = false
    /// Pausa automática: pantallas dormidas, sesión bloqueada o con batería.
    private(set) var systemPaused = false

    var isLive: Bool {
        if case .video = overlay { return true }
        return false
    }

    var isMuted = true {
        didSet { slots.forEach { $0.player?.isMuted = isMuted } }
    }

    var pauseOnBattery = true {
        didSet { updatePowerState() }
    }

    @ObservationIgnored private var slots: [Slot] = []
    @ObservationIgnored private var sleeping = false
    @ObservationIgnored private var onBattery = false
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var occlusionObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var powerTimer: Timer?

    init() {
        observeSystem()
    }

    /// Imagen que macOS tiene como fondo en la pantalla principal (fuera de Lienzo).
    static func systemDesktopURL() -> URL? {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return nil }
        return NSWorkspace.shared.desktopImageURL(for: screen)
    }

    /// - Parameters:
    ///   - system: imagen para el fondo del sistema (y la pantalla de bloqueo). `nil` = no tocarlo.
    ///   - overlay: lo que Lienzo dibuja encima en el escritorio. `nil` = nada.
    func show(system: URL?, overlay newOverlay: Overlay?) throws {
        if let system { try applyDesktopImage(system) }
        guard newOverlay != overlay else { return }
        tearDownWindows()
        overlay = newOverlay
        userPaused = false
        buildWindows()
    }

    func setUserPaused(_ paused: Bool) {
        userPaused = paused
        refreshPlayback()
    }

    private func applyDesktopImage(_ url: URL) throws {
        let options: [NSWorkspace.DesktopImageOptionKey: Any] = [
            .imageScaling: NSImageScaling.scaleProportionallyUpOrDown.rawValue,
            .allowClipping: true,
        ]
        for screen in NSScreen.screens {
            try NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: options)
        }
    }

    // MARK: - Ventanas del escritorio

    private func buildWindows() {
        guard let overlay else { return }
        let desktopLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))

        for screen in NSScreen.screens {
            let window = NSWindow(contentRect: screen.frame, styleMask: [.borderless],
                                  backing: .buffered, defer: false)
            window.level = desktopLevel
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            window.ignoresMouseEvents = true
            window.isOpaque = true
            window.hasShadow = false
            window.backgroundColor = .black
            window.isReleasedWhenClosed = false
            window.isExcludedFromWindowsMenu = true
            window.animationBehavior = .none

            var player: AVQueuePlayer?
            var looper: AVPlayerLooper?
            switch overlay {
            case .image(let url):
                window.contentView = ImageFillView(url: url)
            case .video(let url):
                let p = AVQueuePlayer()
                p.isMuted = isMuted
                p.preventsDisplaySleepDuringVideoPlayback = false
                looper = AVPlayerLooper(player: p, templateItem: AVPlayerItem(url: url))
                window.contentView = PlayerView(player: p)
                player = p

                // Si la ventana queda tapada (apps a pantalla completa, ventanas maximizadas)
                // pausamos para ahorrar batería y GPU.
                let token = NotificationCenter.default.addObserver(
                    forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated { self?.refreshPlayback() }
                }
                occlusionObservers.append(token)
            }

            window.setFrame(screen.frame, display: true)
            window.orderFront(nil)
            slots.append(Slot(window: window, player: player, looper: looper))
        }
        refreshPlayback()
    }

    private func tearDownWindows() {
        occlusionObservers.forEach { NotificationCenter.default.removeObserver($0) }
        occlusionObservers.removeAll()
        for slot in slots {
            slot.player?.pause()
            slot.looper?.disableLooping()
            slot.player?.removeAllItems()
            slot.window.orderOut(nil)
            slot.window.close()
        }
        slots.removeAll()
    }

    private func refreshPlayback() {
        systemPaused = sleeping || (pauseOnBattery && onBattery)
        for slot in slots {
            guard let player = slot.player else { continue }
            let visible = slot.window.occlusionState.contains(.visible)
            if userPaused || systemPaused || !visible {
                player.pause()
            } else {
                player.play()
            }
        }
    }

    // MARK: - Sistema

    private func observeSystem() {
        let center = NotificationCenter.default
        let workspace = NSWorkspace.shared.notificationCenter

        observers.append(center.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                            object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.overlay != nil else { return }
                self.tearDownWindows()
                self.buildWindows()
            }
        })

        let sleepNames: [Notification.Name] = [NSWorkspace.screensDidSleepNotification,
                                               NSWorkspace.sessionDidResignActiveNotification]
        let wakeNames: [Notification.Name] = [NSWorkspace.screensDidWakeNotification,
                                              NSWorkspace.sessionDidBecomeActiveNotification]
        for name in sleepNames {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.sleeping = true; self?.refreshPlayback() }
            })
        }
        for name in wakeNames {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.sleeping = false; self?.refreshPlayback() }
            })
        }

        powerTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updatePowerState() }
        }
        updatePowerState()
    }

    private func updatePowerState() {
        onBattery = Self.isOnBattery()
        refreshPlayback()
    }

    private static func isOnBattery() -> Bool {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(snapshot)?.takeUnretainedValue() else { return false }
        return (type as String) == kIOPSBatteryPowerValue
    }
}
