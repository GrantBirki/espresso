import AppKit
import Combine
import Foundation

@MainActor
final class AppController {
    private let settings: SettingsStore
    private let espressoController: EspressoController
    private let menuBarController: MenuBarController
    private let settingsWindowController: SettingsWindowController
    private let aboutWindowController = AboutWindowController()
    private var isMenuOpen = false
    private let countdownTimer = CountdownTimer()
    private var observations: Set<AnyCancellable> = []
    private var sleepObservations: [NotificationCenter.ObservationToken] = []

    init(espressoController: EspressoController = EspressoController()) {
        settings = SettingsStore()
        self.espressoController = espressoController
        settingsWindowController = SettingsWindowController(
            settings: settings,
            state: SettingsWindowState(menuState: espressoController.menuBarState())
        )
        menuBarController = MenuBarController(
            onStart: { duration in espressoController.start(duration: duration) },
            onStop: { espressoController.stop() },
            onSettings: {},
            onAbout: {},
            onQuit: {}
        )

        menuBarController.configureActions(
            onStart: { [weak espressoController] duration in espressoController?.start(duration: duration) },
            onStop: { [weak espressoController] in espressoController?.stop() },
            onSettings: { [weak self] in self?.showSettings() },
            onAbout: { [weak self] in self?.aboutWindowController.show() },
            onQuit: { NSApp.terminate(nil) }
        )

        espressoController.onStateChange = { [weak self] in
            self?.updateVisibleState()
        }
        menuBarController.onMenuVisibilityChange = { [weak self] isOpen in
            self?.isMenuOpen = isOpen
            self?.updateCountdownTimer()
        }
        settingsWindowController.onVisibilityChange = { [weak self] in
            self?.updateCountdownTimer()
        }
    }

    func start() {
        AppLog.app.info("Espresso AppController start")
        menuBarController.start()
        settings.synchronizeLaunchAtLogin()
        // Cancel the Away timer synchronously before macOS suspends the app.
        let center = NSWorkspace.shared.notificationCenter
        sleepObservations = [
            center.addObserver(for: NSWorkspace.WillSleepMessage.self) { [weak self] _ in
                self?.espressoController.systemWillSleep()
            },
            center.addObserver(for: NSWorkspace.DidWakeMessage.self) { [weak self] _ in
                self?.espressoController.systemDidWake()
                self?.updateVisibleState()
            },
        ]
        Publishers.Merge(
            NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification),
            center.publisher(for: NSWorkspace.screensDidWakeNotification)
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _ in self?.espressoController.retryBrightnessRestore() }
        .store(in: &observations)
        Publishers.Merge(
            NotificationCenter.default.publisher(for: .NSSystemClockDidChange),
            NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _ in self?.updateVisibleState() }
        .store(in: &observations)
        updateVisibleState()
    }

    func stop() {
        sleepObservations.removeAll()
        observations.removeAll()
        espressoController.stop()
    }

    func showSettings() {
        settings.refreshLaunchAtLoginStatus()
        updateVisibleState()
        settingsWindowController.show()
    }

    private func updateVisibleState() {
        let state = espressoController.menuBarState()
        menuBarController.update(state: state)
        settingsWindowController.update(state: state)
        updateCountdownTimer()
    }

    private func updateCountdownTimer() {
        countdownTimer.update(
            session: espressoController.session,
            menuOpen: isMenuOpen,
            settingsVisible: settingsWindowController.showsCountdown
        ) { [weak self] in self?.updateCountdown() }
    }

    private func updateCountdown() {
        let state = espressoController.menuBarState()
        if isMenuOpen {
            menuBarController.updateCountdown(state.statusTitle)
        }
        if settingsWindowController.showsCountdown {
            settingsWindowController.update(state: state)
        }
    }
}

@MainActor
final class CountdownTimer {
    private(set) var timer: Timer?

    func update(
        session: AwakeSession?,
        menuOpen: Bool,
        settingsVisible: Bool,
        refresh: @escaping @MainActor () -> Void
    ) {
        guard session?.deadline != nil, menuOpen || settingsVisible else {
            timer?.invalidate()
            timer = nil
            return
        }
        refresh()
        guard timer == nil else { return }

        let timer = Timer(timeInterval: 1, repeats: true) { _ in
            MainActor.assumeIsolated { refresh() }
        }
        timer.tolerance = 0.1
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }
}
