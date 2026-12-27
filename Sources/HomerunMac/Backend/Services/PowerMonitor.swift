import Foundation
import HomerunCore
import IOKit
import IOKit.ps
import IOKit.pwr_mgt

/// Tells the agent about power, heat and sleep (M3.1), and holds the keep-awake assertion.
///
/// homerund runs `dispatchMain()`, not a run loop, so everything here works on a dispatch queue:
/// the power source and thermal state are read every 15 s (and on every change of either that
/// macOS posts), and system sleep comes through `IORegisterForSystemPower` on the queue. Before
/// the Mac sleeps the agent gets up to 20 s to pause, so the routing variable and the heartbeat
/// say "away" first; macOS waits at most 30 s for the answer.
public final class PowerMonitor: @unchecked Sendable {
    public typealias Handler = @Sendable (PowerState) async -> Void

    // IOKit's message constants are function-like C macros, which Swift does not import:
    // iokit_common_msg(x) = 0xE0000000 | x.
    private static let canSystemSleep: UInt32 = 0xE000_0270
    private static let systemWillSleep: UInt32 = 0xE000_0280
    private static let systemHasPoweredOn: UInt32 = 0xE000_0300
    private static let sleepGraceSeconds = 20

    private let queue = DispatchQueue(label: "homerun.power")
    private var handler: Handler = { _ in }
    private let log: @Sendable (String) -> Void
    private var state = PowerState()
    private var timer: DispatchSourceTimer?
    private var thermalObserver: (any NSObjectProtocol)?
    private var rootPort: io_connect_t = 0
    private var notifyPort: IONotificationPortRef?
    private var notifier: io_object_t = 0
    private var assertion: IOPMAssertionID = 0

    public init(log: @escaping @Sendable (String) -> Void) {
        self.log = log
    }

    /// Reads the state once, reports it to `handler`, and starts watching.
    public func start(_ handler: @escaping Handler) {
        queue.async { [self] in
            self.handler = handler
            state = PowerState(onBattery: MacSystemFacts.onBattery, batteryPercent: MacSystemFacts.batteryPercent,
                               thermal: Self.thermal(), sleeping: false)
            report()
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + 15, repeating: 15)
            timer.setEventHandler { [weak self] in self?.poll() }
            timer.resume()
            self.timer = timer
            thermalObserver = NotificationCenter.default.addObserver(
                forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: nil) { [weak self] _ in
                self?.queue.async { self?.poll() }
            }
            registerForSleep()
        }
    }

    /// Holds off idle sleep (not a closed lid or the Sleep menu) while serving.
    public func setKeepAwake(_ on: Bool) {
        queue.async { [self] in
            if on, assertion == 0 {
                var id: IOPMAssertionID = 0
                let result = IOPMAssertionCreateWithName(
                    kIOPMAssertionTypePreventUserIdleSystemSleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                    "Homerun is serving GitHub Actions jobs" as CFString, &id)
                if result == kIOReturnSuccess { assertion = id; log("power: keeping the Mac awake while serving") }
                else { log("power: could not keep the Mac awake (\(result))") }
            } else if !on, assertion != 0 {
                IOPMAssertionRelease(assertion)
                assertion = 0
                log("power: the Mac may sleep again")
            }
        }
    }

    private func poll() {
        let next = PowerState(onBattery: MacSystemFacts.onBattery, batteryPercent: MacSystemFacts.batteryPercent,
                              thermal: Self.thermal(), sleeping: state.sleeping)
        guard next != state else { return }
        state = next
        report()
    }

    private func report(then done: (@Sendable () -> Void)? = nil) {
        let snapshot = state, handler = handler
        Task {
            await handler(snapshot)
            done?()
        }
    }

    private static func thermal() -> PowerState.Thermal {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return .nominal
        case .fair: return .fair
        case .serious: return .serious
        case .critical: return .critical
        @unknown default: return .serious
        }
    }

    // MARK: Sleep

    private func registerForSleep() {
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        rootPort = IORegisterForSystemPower(refcon, &notifyPort, { refcon, _, message, argument in
            guard let refcon else { return }
            Unmanaged<PowerMonitor>.fromOpaque(refcon).takeUnretainedValue().sleepMessage(message, argument)
        }, &notifier)
        guard rootPort != 0, let notifyPort else {
            log("power: could not register for sleep notifications")
            return
        }
        IONotificationPortSetDispatchQueue(notifyPort, queue)
    }

    /// On `queue`.
    private func sleepMessage(_ message: UInt32, _ argument: UnsafeMutableRawPointer?) {
        let id = Int(bitPattern: argument)
        switch message {
        case Self.canSystemSleep:
            // Idle sleep asks first; the keep-awake assertion already says no while serving.
            IOAllowPowerChange(rootPort, id)
        case Self.systemWillSleep:
            state.sleeping = true
            let port = rootPort
            let allowed = AllowOnce { IOAllowPowerChange(port, id) }
            report { allowed.run() }
            queue.asyncAfter(deadline: .now() + .seconds(Self.sleepGraceSeconds)) { allowed.run() }
        case Self.systemHasPoweredOn:
            state.sleeping = false
            state.onBattery = MacSystemFacts.onBattery
            state.batteryPercent = MacSystemFacts.batteryPercent
            state.thermal = Self.thermal()
            report()
        default:
            break
        }
    }
}

/// Runs its action once, from whichever caller comes first.
private final class AllowOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var action: (() -> Void)?

    init(_ action: @escaping () -> Void) { self.action = action }

    func run() {
        let action = lock.withLock { () -> (() -> Void)? in
            defer { self.action = nil }
            return self.action
        }
        action?()
    }
}
