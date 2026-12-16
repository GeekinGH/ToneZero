//
//  AppComposition.swift
//  ToneZero
//
//  The composition root. It is the only place that knows both the concrete
//  adapters and the app's persistence; everything downstream talks to ports.
//  Building it once at app launch wires the 3.0 packages into the app target:
//
//      FileRouteStore ──> RouteAccessProvider ──> HomePresenter
//                              │
//                  ChannelCoordinator(hotd0g, airlift)
//
//  Daily operations read the remembered snapshot and never probe. Locking is
//  opt-in and defaults off (settings never enable it here); Airlift advertises
//  no lock capability, so the home screen hides the control on that route.
//

import Combine
import Foundation
import ToneAccess
import ToneCore
import ToneUseCases

@MainActor
final class AppComposition: ObservableObject {
    /// Replaced once at app launch with environment providers bound to the
    /// app's live pairing/tunnel state. The default keeps previews testable.
    static var shared = AppComposition()

    /// The wizard-persisted route. Written once by ChannelDetection, read on
    /// every later operation. Using the app's Application Support directory
    /// keeps it alongside the other derived state and out of the backup.
    private let routeStore: FileRouteStore
    private let coordinator: ChannelCoordinator
    private let executor: SerialExecutor
    private let hotd0g: Hotd0gAdapter
    /// Whether the paired route's local link is up (Wi-Fi + the loopback
    /// tunnel). Injected so the operation guard and the channel switch both
    /// read the live state; the direct route never consults it.
    private let pairedTransportReady: @Sendable () -> Bool
    let accessProvider: RouteAccessProvider

    /// The one-time channel detection case. It runs a full hotd0g business
    /// test in the wizard and persists the chosen route; never called on the
    /// daily path.
    private let detection = ChannelDetection()
    private let availability: DefaultAirliftAvailability
    /// Last direct-channel probe verdict, stored separately from the
    /// remembered route so Settings can still report what the wizard saw
    /// after the user chooses the paired channel. "ready" or a failure code.
    private static let directProbeKey = "ToneZeroDirectProbe"

    /// The business façade the UI calls. Owns the production ports and runs
    /// use cases; the legacy service remains only for UI state (busy/network).
    /// Built lazily because its settings reader captures `self`.
    lazy var operations: ToneOperations = {
        ToneOperations(
            accessProvider: accessProvider,
            settings: settingsReader,
            services: DomainSilenceService(bundled: Self.bundledData(for:)),
            backup: AppBackupStore(),
            cache: AppSilenceCache(),
            status: AppStatusReporter(),
            serial: self.executor,
            pairedChannelAvailable: { SystemCompatibility.airliftAvailable },
            pairedTransportReady: self.pairedTransportReady
        )
    }()

    /// Snapshot inputs for the home presenter. The App updates these as the
    /// environment changes; the presenter itself never reads the device.
    @Published var lastResult: UseCaseResult?

    /// The lock state actually read back from the device. This — not a
    /// user-intent flag — is the single source of truth for the UI toggle and
    /// for every write: a file left locked by an older install must show as
    /// locked until it is really unlocked.
    @Published private(set) var deviceLockedPaths: [String] = []

    /// Mirrors the device fact. Kept as a computed value so the toggle and the
    /// write path can never disagree.
    var lockEnabled: Bool { !deviceLockedPaths.isEmpty }

    /// Injected by the App so the package never imports the app's network or
    /// pairing types. Both are cheap value reads, not probes of the tone files.
    init(
        directory: URL? = nil,
        pairingPath: @escaping @Sendable () -> String? = { nil },
        tunnelActive: @escaping @Sendable () -> Bool = { false },
        pairedTransportReady: @escaping @Sendable () -> Bool = { true }
    ) {
        let base = directory
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        self.routeStore = FileRouteStore(directory: base)

        let executor = SerialExecutor()
        // The adapter's probe reads one real required tone, so a refusal on
        // the Library path, a missing tone or an unavailable service is
        // classified before the wizard's full read runs.
        let probePath = ToneFileCatalog.standard.first(where: { !$0.optional })?.systemPath
        let hotd0g = Hotd0gAdapter.make(probePath: probePath)
        // Pass the readers, not their values at launch: the paired channel
        // must see the tunnel / pairing file as they are right now, not as
        // they were when the app started.
        let airlift = AirliftAdapter.make(
            pairingPath: pairingPath,
            tunnelActive: tunnelActive,
            // Re-seed the native transport with the current Wi-Fi / tunnel
            // host candidates (and any user override) before each paired
            // session. Without this the Rust side kept stale default hosts
            // after 3.0 removed the 2.1.6 service wrapper.
            prepare: { NetworkStatus.syncTargetHostsToAirlift() }
        )
        self.hotd0g = hotd0g
        self.pairedTransportReady = pairedTransportReady
        self.executor = executor
        self.coordinator = ChannelCoordinator(
            adapters: [.hotd0g: hotd0g, .airlift: airlift],
            executor: executor
        )
        self.accessProvider = RouteAccessProvider(routes: routeStore, coordinator: coordinator)
        self.availability = DefaultAirliftAvailability(coordinator: coordinator)
    }

    /// The remembered route snapshot — the single source of truth for which
    /// channel the app uses. No probe happens here.
    var snapshot: AccessSnapshot { accessProvider.snapshot() }

    /// Last on-device verdict for the direct channel: "ready", a failure code,
    /// or nil when it has never been tested (or the route was reset).
    var lastDirectProbeCode: String? {
        UserDefaults.standard.string(forKey: Self.directProbeKey)
    }

    private func recordDirectProbe(_ code: String) {
        UserDefaults.standard.set(code, forKey: Self.directProbeKey)
    }

    /// Whether the remembered channel supports locking. Airlift is always
    /// false; hotd0g always true. Read from the coordinator's adapter so there
    /// is no duplicated "which channel has locks" rule in the UI.
    var supportsLocking: Bool {
        guard let adapter = try? coordinator.access(for: snapshot.route) else { return false }
        return adapter.supportsLocking
    }

    /// The home view's single entry point: translate the remembered route and
    /// recorded inputs into display values. Pure — safe to call on every render.
    /// Only a remembered paired route can be blocked by the OS (AirTraffic was
    /// closed from 27.2 beta 3); the direct route is decided by its own probe.
    func homePresentation(toneState: ToneStateKind) -> HomePresentation {
        let current = snapshot
        return HomePresenter.present(
            snapshot: current,
            toneState: toneState,
            lastResult: lastResult,
            routeBlocked: current.route == .airlift && !SystemCompatibility.airliftAvailable,
            lockSupported: supportsLocking
        )
    }

    // MARK: - Business operations (use-case façade)

    /// Each wrapper runs one use case through the façade and records the
    /// structured result for the home failure card. This is the path the UI
    /// now takes instead of the legacy service's business methods.
    @discardableResult
    func backupOriginals() async -> UseCaseResult {
        let result = await operations.backupOriginals()
        lastResult = result
        return result
    }

    @discardableResult
    func applySilence() async -> UseCaseResult {
        let result = await operations.applySilence()
        lastResult = result
        return result
    }

    /// Background-safe silence: cached bytes, one write, no read-back.
    @discardableResult
    func applyCachedSilence() async -> UseCaseResult {
        let result = await operations.applyCachedSilence()
        lastResult = result
        return result
    }

    @discardableResult
    func restoreOriginals() async -> UseCaseResult {
        let result = await operations.restoreOriginals()
        lastResult = result
        return result
    }

    @discardableResult
    func verifyStatus() async -> UseCaseResult {
        let result = await operations.verifyStatus()
        lastResult = result
        CompositionDiagnostics().record(
            .init(operation: "verify", detail: "\(result.state.rawValue):\(result.code)")
        )
        return result
    }

    @discardableResult
    func repairTone(_ file: ToneFile) async -> UseCaseResult {
        let result = await operations.repair(file: file)
        lastResult = result
        return result
    }

    @discardableResult
    func followSettings() async -> UseCaseResult {
        let result = await operations.followSettings()
        lastResult = result
        return result
    }

    // MARK: - Locking (opt-in, direct channel only)

    private let locking = LockTones()
    private lazy var settingsReader = CompositionSettings { [weak self] in
        self?.lockEnabled ?? false
    }

    /// Current lock state of every tone file, read back from the device
    /// (never from a cached flag). Airlift reports all false — no capability.
    func lockedPaths() async -> [String] {
        guard let adapter = try? coordinator.access(for: snapshot.route),
              adapter.supportsLocking else {
            deviceLockedPaths = []
            return []
        }
        // Same FIFO chain as the write use cases: reading the flags while a
        // write transaction holds them unlocked would show a false "unlocked".
        let files = ToneFileCatalog.standard
        let names: [String] = await onSerial { () -> [String] in
            var found: [String] = []
            for file in files where await adapter.isLocked(file.systemPath) {
                found.append(file.name)
            }
            return found
        } ?? []
        deviceLockedPaths = names
        return names
    }

    /// Explicit unlock, e.g. before uninstalling. Routes through the use case
    /// so the unlock is recorded and the original lock state is not restored.
    @discardableResult
    func unlockTones() async -> LockReport {
        guard let adapter = try? coordinator.access(for: snapshot.route) else {
            return LockReport(supported: false, lockedPaths: [], unsupportedPaths: [])
        }
        let paths = ToneFileCatalog.standard.map(\.systemPath)
        let report = await onSerial {
            await self.locking.unlock(
                paths: paths,
                access: adapter,
                probe: self.snapshot,
                diagnostics: CompositionDiagnostics()
            )
        } ?? LockReport(supported: false, lockedPaths: [], unsupportedPaths: paths)
        return report
    }

    /// Explicit lock, only when the channel supports it. The user's tap is the
    /// opt-in; there is no separate "intent" flag to fall out of sync with the
    /// device. After locking, refresh the read-back mirror.
    @discardableResult
    func lockTones() async -> LockReport {
        guard let adapter = try? coordinator.access(for: snapshot.route) else {
            return LockReport(supported: false, lockedPaths: [], unsupportedPaths: [])
        }
        let paths = ToneFileCatalog.standard.map(\.systemPath)
        let report = await onSerial {
            await self.locking.lock(
                paths: paths,
                access: adapter,
                settings: self.settingsReader,
                probe: self.snapshot,
                diagnostics: CompositionDiagnostics()
            )
        } ?? LockReport(supported: false, lockedPaths: [], unsupportedPaths: paths)
        if report.supported { _ = await lockedPaths() }
        return report
    }

    // MARK: - One-time channel detection (wizard only)

    /// Read-only channel check. hotd0g's XPC handshake yields a read-write
    /// extension, so reaching and reading the tones proves the channel works.
    /// No tone file is written here — the user's chosen silence mode is applied
    /// later by ApplySilence. Only the wizard calls this.
    func detectChannel() async -> DetectionResult {
        let result = await onSerial {
            await self.detection.detectHotd0g(
                files: ToneFileCatalog.standard,
                hotd0g: self.hotd0g,
                os: Self.currentOS(),
                availability: self.availability,
                routeStore: self.routeStore,
                diagnostics: CompositionDiagnostics()
            )
        } ?? DetectionResult(route: .none, needsAirliftSetup: false)
        if result.route == .hotd0g {
            recordDirectProbe("ready")
        } else if result.route == .none {
            recordDirectProbe(result.failureCode ?? "failed")
        }
        return result
    }

    /// The wizard finished Airlift pairing/tunnel setup: remember that route.
    /// A closed paired-channel window (27.2 beta 3 and later) refuses to
    /// remember an unusable paired route.
    func confirmAirlift() -> DetectionResult {
        guard SystemCompatibility.airliftAvailable else {
            return DetectionResult(route: .none, needsAirliftSetup: false, failureCode: "pairedChannelClosed")
        }
        return detection.confirmAirlift(routeStore: routeStore, diagnostics: CompositionDiagnostics())
    }

    /// "Re-detect channel" from Settings: forget the route before re-running
    /// the wizard so a prior conclusion cannot linger.
    func resetRoute() {
        detection.reset(routeStore: routeStore)
        UserDefaults.standard.removeObject(forKey: Self.directProbeKey)
        lastResult = nil
    }

    /// Manual channel choice: probe and read the target channel, remembering
    /// it only when it can actually reach the tones. No device write happens.
    func selectChannel(_ route: AccessRoute) async -> ChannelSelectionResult {
        if route == .airlift && !SystemCompatibility.airliftAvailable {
            return ChannelSelectionResult(
                route: route, outcome: .probeFailed, failureCode: "pairedChannelClosed"
            )
        }
        // Selecting the paired channel performs a real read to confirm it.
        // With the tunnel down that read would spend the native dial budget
        // (about 18 s) before failing; refuse immediately instead.
        if route == .airlift && !pairedTransportReady() {
            ToneZeroLog.shared.append(
                "select: blocked tunnelDown (wifi=\(NetworkStatus.wifiActive), tunnel=down)"
            )
            return ChannelSelectionResult(
                route: route, outcome: .probeFailed, failureCode: "tunnelDown"
            )
        }
        let result = await onSerial {
            await SelectChannel().run(
                route: route, coordinator: self.coordinator,
                files: ToneFileCatalog.standard, routeStore: self.routeStore,
                diagnostics: CompositionDiagnostics()
            )
        } ?? ChannelSelectionResult(
            route: route, outcome: .probeFailed, failureCode: "channelUnavailable"
        )
        if case .selected = result.outcome {
            lastResult = nil
        }
        if route == .hotd0g {
            if case .selected = result.outcome {
                recordDirectProbe("ready")
            } else {
                recordDirectProbe(result.failureCode ?? "failed")
            }
        }
        return result
    }

    private func onSerial<T: Sendable>(
        _ body: @escaping @MainActor () async -> T
    ) async -> T? {
        try? await coordinator.runSerialized { await body() }
    }

    // MARK: - Environment snapshots

    /// The app-bundled fixed silence asset for a tone, used by the "bundled"
    /// mode. Mirrors the lookup paths the legacy service used.
    private nonisolated static func bundledData(for file: ToneFile) -> Data? {
        let bundle = Bundle.main
        let url = bundle.url(forResource: file.resourceName, withExtension: file.resourceExtension)
            ?? bundle.url(
                forResource: file.resourceName,
                withExtension: file.resourceExtension,
                subdirectory: "Resources"
            )
            ?? bundle.url(
                forResource: file.resourceName,
                withExtension: file.resourceExtension,
                subdirectory: "SilentTones"
            )
        guard let url else { return nil }
        return try? Data(contentsOf: url)
    }

    private static func currentOS() -> OSVersionSnapshot {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return OSVersionSnapshot(
            major: v.majorVersion,
            minor: v.minorVersion,
            patch: v.patchVersion,
            build: SystemCompatibility.currentBuild
        )
    }
}

/// Forwards structured use-case diagnostics into the app log. Sendable because
/// `ToneZeroLog.append` is thread-safe; the operation/detail stay machine
/// readable so a log stays grep-friendly.
struct CompositionDiagnostics: DiagnosticRecording, Sendable {
    func record(_ record: DiagnosticRecord) {
        ToneZeroLog.shared.append("detect: \(record.operation)=\(record.detail)")
    }
}

/// Reads the app's current settings into the application-layer port. The lock
/// flag is injected as a closure so it always reflects the live toggle rather
/// than a value captured at construction time.
/// The lock flag closure is only read from the main actor; the struct is
/// passed by value into the use cases, all of which run on the main actor.
struct CompositionSettings: SettingsReading, @unchecked Sendable {
    let lockEnabled: () -> Bool

    func current() -> SettingsSnapshot {
        SettingsSnapshot(
            mode: SilenceDuration.mode,
            maximumSeconds: SilenceDuration.maximum,
            lockEnabled: lockEnabled(),
            osBuild: BuildChannel.displayVersion,
            language: Locale.current.language.languageCode?.identifier ?? "en"
        )
    }
}
