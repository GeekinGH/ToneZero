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
    private let hotd0g: Hotd0gAdapter
    let accessProvider: RouteAccessProvider

    /// The one-time channel detection case. It runs a full hotd0g business
    /// test in the wizard and persists the chosen route; never called on the
    /// daily path.
    private let detection = ChannelDetection()
    private let availability: DefaultAirliftAvailability

    /// Snapshot inputs for the home presenter. The App updates these as the
    /// environment changes; the presenter itself never reads the device.
    @Published var lastResult: UseCaseResult?
    @Published var systemBlocked = false
    @Published var lockEnabled = false

    /// Injected by the App so the package never imports the app's network or
    /// pairing types. Both are cheap value reads, not probes of the tone files.
    private let pairingPathProvider: () -> String?
    private let tunnelActiveProvider: () -> Bool

    init(
        directory: URL? = nil,
        pairingPath: @escaping () -> String? = { nil },
        tunnelActive: @escaping () -> Bool = { false }
    ) {
        let base = directory
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        self.routeStore = FileRouteStore(directory: base)
        self.pairingPathProvider = pairingPath
        self.tunnelActiveProvider = tunnelActive

        let executor = SerialExecutor()
        let hotd0g = Hotd0gAdapter.make()
        let airlift = AirliftAdapter.make(
            pairingPath: pairingPath(),
            tunnelActive: tunnelActive()
        )
        self.hotd0g = hotd0g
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

    /// Whether the remembered channel supports locking. Airlift is always
    /// false; hotd0g always true. Read from the coordinator's adapter so there
    /// is no duplicated "which channel has locks" rule in the UI.
    var supportsLocking: Bool {
        guard let adapter = try? coordinator.access(for: snapshot.route) else { return false }
        return adapter.supportsLocking
    }

    /// The home view's single entry point: translate the remembered route and
    /// recorded inputs into display values. Pure — safe to call on every render.
    func homePresentation(toneState: ToneStateKind) -> HomePresentation {
        HomePresenter.present(
            snapshot: snapshot,
            toneState: toneState,
            lastResult: lastResult,
            systemBlocked: systemBlocked,
            lockSupported: supportsLocking && lockEnabled
        )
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
              adapter.supportsLocking else { return [] }
        var result: [String] = []
        for file in ToneFileCatalog.standard where await adapter.isLocked(file.systemPath) {
            result.append(file.name)
        }
        return result
    }

    /// Explicit unlock, e.g. before uninstalling. Routes through the use case
    /// so the unlock is recorded and the original lock state is not restored.
    @discardableResult
    func unlockTones() async -> LockReport {
        guard let adapter = try? coordinator.access(for: snapshot.route) else {
            return LockReport(supported: false, lockedPaths: [], unsupportedPaths: [])
        }
        return await locking.unlock(
            paths: ToneFileCatalog.standard.map(\.systemPath),
            access: adapter,
            probe: snapshot,
            diagnostics: CompositionDiagnostics()
        )
    }

    /// Opt-in lock, only when the user enabled it and the channel supports it.
    @discardableResult
    func lockTones() async -> LockReport {
        guard let adapter = try? coordinator.access(for: snapshot.route) else {
            return LockReport(supported: false, lockedPaths: [], unsupportedPaths: [])
        }
        return await locking.lock(
            paths: ToneFileCatalog.standard.map(\.systemPath),
            access: adapter,
            settings: settingsReader,
            probe: snapshot,
            diagnostics: CompositionDiagnostics()
        )
    }

    // MARK: - One-time channel detection (wizard only)

    /// Runs the full hotd0g business test once. The case restores the originals
    /// on any failure, so a failed probe never leaves the device half-silenced.
    /// Only the wizard calls this; daily operations never do.
    func detectChannel() async -> DetectionResult {
        let result = await detection.detectHotd0g(
            files: ToneFileCatalog.standard,
            hotd0g: hotd0g,
            services: DomainSilenceService(),
            settings: Self.currentSettings(),
            os: Self.currentOS(),
            availability: availability,
            routeStore: routeStore,
            diagnostics: CompositionDiagnostics()
        )
        systemBlocked = result.route == .none && !result.needsAirliftSetup
        return result
    }

    /// The wizard finished Airlift pairing/tunnel setup: remember that route.
    func confirmAirlift() -> DetectionResult {
        detection.confirmAirlift(routeStore: routeStore, diagnostics: CompositionDiagnostics())
    }

    /// "Re-detect channel" from Settings: forget the route before re-running
    /// the wizard so a prior conclusion cannot linger.
    func resetRoute() {
        detection.reset(routeStore: routeStore)
        lastResult = nil
        systemBlocked = false
    }

    // MARK: - Environment snapshots

    /// Map the app's three silence choices onto the domain's mode. The two
    /// enums are intentionally separate so the app's persisted keys stay
    /// stable when the domain evolves.
    private static func currentSettings() -> SettingsSnapshot {
        let appMode = SilenceDuration.mode
        let domainMode: ToneCore.SilenceMode
        switch appMode {
        case .original: domainMode = .original
        case .generated: domainMode = .generated
        case .bundled: domainMode = .bundled
        }
        return SettingsSnapshot(
            mode: domainMode,
            maximumSeconds: SilenceDuration.maximum,
            lockEnabled: false, // locking is opt-in; the wizard never enables it
            osBuild: BuildChannel.displayVersion,
            language: Locale.current.language.languageCode?.identifier ?? "en"
        )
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
private struct CompositionDiagnostics: DiagnosticRecording, Sendable {
    func record(_ record: DiagnosticRecord) {
        ToneZeroLog.shared.append("detect: \(record.operation)=\(record.detail)")
    }
}

/// Reads the app's current settings into the application-layer port. The lock
/// flag is injected as a closure so it always reflects the live toggle rather
/// than a value captured at construction time.
private struct CompositionSettings: SettingsReading, Sendable {
    let lockEnabled: () -> Bool

    func current() -> SettingsSnapshot {
        let appMode = SilenceDuration.mode
        let domainMode: ToneCore.SilenceMode
        switch appMode {
        case .original: domainMode = .original
        case .generated: domainMode = .generated
        case .bundled: domainMode = .bundled
        }
        return SettingsSnapshot(
            mode: domainMode,
            maximumSeconds: SilenceDuration.maximum,
            lockEnabled: lockEnabled(),
            osBuild: BuildChannel.displayVersion,
            language: Locale.current.language.languageCode?.identifier ?? "en"
        )
    }
}
