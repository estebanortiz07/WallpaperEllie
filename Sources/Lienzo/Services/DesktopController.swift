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

/// Aplica fondos al escritorio:
/// - imágenes: con la API oficial `NSWorkspace.setDesktopImageURL`.
/// - videos: con una ventana sin bordes por pantalla en el nivel del escritorio,
///   debajo de los íconos, como hace Wallpaper Engine.
@MainActor
@Observable
final class DesktopController {
    private struct LiveSlot {
        let window: NSWindow
        let player: AVQueuePlayer
        let looper: AVPlayerLooper
    }

    private(set) var liveURL: URL?
    private(set) var userPaused = false
    /// Pausa automática: pantallas dormidas, sesión bloqueada o con batería.
    private(set) var systemPaused = false

    var isLive: Bool { liveURL != nil }

    var isMuted = true {
        didSet { slots.forEach { $0.player.isMuted = isMuted } }
    }

    var pauseOnBattery = true {
        didSet { updatePowerState() }
    }

    @ObservationIgnored private var slots: [LiveSlot] = []
    @ObservationIgnored private var sleeping = false
    @ObservationIgnored private var onBattery = false
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var powerTimer: Timer?

    init() {
        observeSystem()
    }

    // MARK: - Imágenes

    func setStatic(_ url: URL) throws {
        stopLive()
        try applyDesktopImage(url)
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

    // MARK: - Videos en vivo

    /// - Parameter poster: fotograma que se pone como fondo estático, para que el
    ///   escritorio, la pantalla de bloqueo y Mission Control combinen con el video.
    func setLive(_ url: URL, poster: URL?) throws {
        stopLive()
        if let poster, FileManager.default.fileExists(atPath: poster.path) {
            try? applyDesktopImage(poster)
        }
        liveURL = url
        buildWindows()
    }

    func stopLive() {
        tearDownWindows()
        liveURL = nil
        userPaused = false
    }

    func setUserPaused(_ paused: Bool) {
        userPaused = paused
        refreshPlayback()
    }

    private func buildWindows() {
        guard let url = liveURL else { return }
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

            let player = AVQueuePlayer()
            player.isMuted = isMuted
            player.preventsDisplaySleepDuringVideoPlayback = false
            let looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))

            window.contentView = PlayerView(player: player)
            window.setFrame(screen.frame, display: true)
            window.orderFront(nil)

            // Si la ventana queda tapada (apps a pantalla completa, ventanas maximizadas)
            // pausamos para ahorrar batería y GPU.
            let token = NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshPlayback() }
            }
            observers.append(token)

            slots.append(LiveSlot(window: window, player: player, looper: looper))
        }
        refreshPlayback()
    }

    private func tearDownWindows() {
        for slot in slots {
            slot.player.pause()
            slot.looper.disableLooping()
            slot.player.removeAllItems()
            slot.window.orderOut(nil)
            slot.window.close()
        }
        slots.removeAll()
    }

    private func refreshPlayback() {
        systemPaused = sleeping || (pauseOnBattery && onBattery)
        for slot in slots {
            let visible = slot.window.occlusionState.contains(.visible)
            if userPaused || systemPaused || !visible {
                slot.player.pause()
            } else {
                slot.player.play()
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
                guard let self, self.liveURL != nil else { return }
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
