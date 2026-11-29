import Combine
import Foundation
import os

@MainActor
final class EspressoController {
    private let assertionClient: SleepAssertionClient
    private let brightness: DisplayBrightness
    private var previousBrightness: Float?
    private let continuousTime: () -> TimeInterval
    private let now: () -> Date
    private let uptime: () -> TimeInterval
    private let thermalState: @Sendable () -> ProcessInfo.ThermalState
    private let pendingHeat = OSAllocatedUnfairLock<ThermalPressure?>(initialState: nil)
    private let recordThermalStop: (ThermalStopEvent) -> Void
    private var thermalReleasePending: ThermalPressure?
    private var thermalObservation: AnyCancellable?
    private var needsToCoolDown = false
    private var assertionID: SleepAssertionIdentifier?
    private var assertionTimer: Timer?

    private(set) var session: AwakeSession?
    private var errorMessage: String?
    var onStateChange: (() -> Void)?

    private var needsBrightnessRestore: Bool {
        previousBrightness != nil && session?.duration != .away
    }

    init(
        assertionClient: SleepAssertionClient = IOKitSleepAssertionClient(),
        brightness: DisplayBrightness = MacBookBrightness(),
        continuousTime: @escaping () -> TimeInterval = { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9 },
        now: @escaping () -> Date = Date.init,
        uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        thermalState: @escaping @Sendable () -> ProcessInfo.ThermalState = { ProcessInfo.processInfo.thermalState },
        notificationCenter: NotificationCenter = .default,
        recordThermalStop: @escaping (ThermalStopEvent) -> Void = { $0.log() }
    ) {
        self.assertionClient = assertionClient
        self.brightness = brightness
        self.continuousTime = continuousTime
        self.now = now
        self.uptime = uptime
        self.thermalState = thermalState
        self.recordThermalStop = recordThermalStop

        // Foundation requires a thermal-state read before notification registration.
        needsToCoolDown = ThermalPressure(thermalState()) != nil
        thermalObservation = notificationCenter.publisher(
            for: ProcessInfo.thermalStateDidChangeNotification, object: ProcessInfo.processInfo
        )
        .sink { @Sendable [weak self, pendingHeat] _ in
            // A hot interval can end before the main run loop handles this notification.
            pendingHeat.withLock { pending in
                pending = ThermalPressure.peak(pending, ThermalPressure(thermalState()))
            }
            RunLoop.main.perform(inModes: [.common]) { [weak self] in
                MainActor.assumeIsolated { self?.thermalStateDidChange() }
            }
            CFRunLoopWakeUp(CFRunLoopGetMain())
        }
        thermalStateDidChange()
    }

    func start(duration: AwakeDuration) {
        let heat = consumeThermalReading()
        needsToCoolDown = heat.current != nil
        guard !needsToCoolDown else {
            stop(for: heat.peak)
            return
        }
        guard releaseCurrentAssertion(for: heat.peak), duration != .away || previousBrightness == nil else {
            onStateChange?()
            return
        }

        switch assertionClient.createAssertion(duration: duration) {
        case let .success(assertion):
            assertionID = assertion
            session = AwakeSession(duration: duration, startTime: sessionTime(for: duration))
            errorMessage = nil
            if duration == .away {
                guard let level = brightness.read(), brightness.set(0) else {
                    _ = releaseCurrentAssertion(for: nil)
                    errorMessage = "Couldn't dim the built-in display"
                    onStateChange?()
                    return
                }
                previousBrightness = level
            }
            expireIfNeeded()
            AppLog.power.info("Espresso started for \(duration.menuTitle, privacy: .public)")
        case let .failure(error):
            assertionID = nil
            session = nil
            errorMessage = error.userMessage
            AppLog.power.error("Espresso failed to start: \(error.code, privacy: .public)")
        }

        onStateChange?()
    }

    func stop(for pressure: ThermalPressure? = nil) {
        errorMessage = nil
        _ = releaseCurrentAssertion(for: pressure)
        onStateChange?()
    }

    func systemWillSleep() {
        if session?.duration == .away {
            cancelAssertionTimer()
        }
    }

    func systemDidWake() {
        if session?.duration == .away {
            expireIfNeeded()
        } else {
            retryBrightnessRestore()
        }
    }

    func retryBrightnessRestore() {
        guard needsBrightnessRestore else { return }
        restoreBrightness()
        onStateChange?()
    }

    private func sessionTime(for duration: AwakeDuration?) -> TimeInterval {
        duration == .away ? continuousTime() : uptime()
    }

    func expireIfNeeded(at time: TimeInterval? = nil) {
        guard let session, let remaining = session.remainingTime(at: time ?? sessionTime(for: session.duration))
        else { return }
        cancelAssertionTimer()
        guard remaining > 0 else {
            thermalStateDidChange()
            if self.session != nil {
                stop()
            }
            return
        }
        let timer = Timer(timeInterval: remaining, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.expireIfNeeded() }
        }
        assertionTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func menuBarState(at date: Date? = nil) -> MenuBarState {
        MenuBarState(
            session: session,
            errorMessage: errorMessage,
            brightnessWarning: needsBrightnessRestore ? "Couldn't restore brightness. Use the brightness keys." : nil,
            needsToCoolDown: needsToCoolDown,
            now: date ?? now(),
            sessionTime: sessionTime(for: session?.duration),
            isStopping: assertionID != nil && session == nil
        )
    }

    private func consumeThermalReading() -> (current: ThermalPressure?, peak: ThermalPressure?) {
        pendingHeat.withLock { pending in
            let current = ThermalPressure(thermalState())
            defer { pending = nil }
            return (current, ThermalPressure.peak(pending, current))
        }
    }

    private func thermalStateDidChange() {
        let heat = consumeThermalReading()
        let availabilityChanged = needsToCoolDown != (heat.current != nil)
        needsToCoolDown = heat.current != nil
        if session != nil, let pressure = heat.peak {
            stop(for: pressure)
        } else if availabilityChanged {
            onStateChange?()
        }
    }

    private func releaseCurrentAssertion(for pressure: ThermalPressure?) -> Bool {
        cancelAssertionTimer()
        let newThermalStop = session == nil ? nil : pressure
        session = nil
        defer { restoreBrightness() }
        guard let assertionID else { return true }
        if assertionClient.releaseAssertion(assertionID) {
            self.assertionID = nil
            if let reason = thermalReleasePending ?? newThermalStop {
                thermalReleasePending = nil
                recordThermalStop(.stopped(reason))
            }
            return true
        }

        if let reason = newThermalStop {
            thermalReleasePending = reason
            recordThermalStop(.releasePending(reason))
        }
        let retry = Timer(timeInterval: 5, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                _ = self?.releaseCurrentAssertion(for: nil)
                self?.onStateChange?()
            }
        }
        retry.tolerance = 0.5
        assertionTimer = retry
        RunLoop.main.add(retry, forMode: .common)
        return false
    }

    private func restoreBrightness() {
        guard let previousBrightness else { return }
        guard brightness.set(previousBrightness) else {
            AppLog.power.error("Unable to restore built-in display brightness")
            return
        }
        self.previousBrightness = nil
    }

    private func cancelAssertionTimer() {
        assertionTimer?.invalidate()
        assertionTimer = nil
    }
}
