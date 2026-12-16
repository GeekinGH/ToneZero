//
//  Ports.swift
//  ToneUseCases
//
//  The ports an application use case is allowed to depend on. No SwiftUI,
//  UIKit, XPC or network types live here — only values and capabilities.
//  The composition root (later phase) binds these to ToneCore, ToneAccess
//  and the app's persistence; tests bind them to in-memory mocks.
//

import Foundation
import ToneCore

// MARK: - Result

/// A structured outcome. Use cases never compose localized sentences — the UI
/// maps `code` to a string. This keeps the whole application layer testable
/// on a Mac with no locale bundle loaded.
public struct UseCaseResult: Sendable, Equatable {
    public enum State: String, Sendable, Equatable {
        case performed
        case skipped
        case failed
    }

    /// Locale-independent metric about the device outcome, keyed by tone name.
    /// The UI decides how to present these; the case only carries them.
    public struct Metric: Sendable, Equatable {
        /// Peak of the decoded waveform, e.g. "−3.5 dB"; nil if undecodable.
        public let peakLabel: String?

        public init(peakLabel: String? = nil) {
            self.peakLabel = peakLabel
        }
    }

    public let state: State
    /// Machine-readable reason, e.g. "alreadySilent", "routeUnavailable".
    public let code: String
    /// Names of the tone files a case touched, for diagnostics only.
    public let affected: [String]
    /// Optional locale-independent measurements, keyed by tone file name.
    public let metrics: [String: Metric]
    /// The loudest measured peak across all checked tones.
    public let loudestPeak: String?
    /// Number of tone files actually decoded and measured.
    public let checkedCount: Int

    public init(
        state: State,
        code: String,
        affected: [String] = [],
        metrics: [String: Metric] = [:],
        loudestPeak: String? = nil,
        checkedCount: Int = 0
    ) {
        self.state = state
        self.code = code
        self.affected = affected
        self.metrics = metrics
        self.loudestPeak = loudestPeak
        self.checkedCount = checkedCount
    }

    public static func performed(
        _ code: String,
        affected: [String] = [],
        metrics: [String: Metric] = [:],
        loudestPeak: String? = nil,
        checkedCount: Int = 0
    ) -> UseCaseResult {
        .init(
            state: .performed, code: code, affected: affected, metrics: metrics,
            loudestPeak: loudestPeak, checkedCount: checkedCount
        )
    }

    public static func skipped(_ code: String, affected: [String] = []) -> UseCaseResult {
        .init(state: .skipped, code: code, affected: affected)
    }

    public static func failed(_ code: String, affected: [String] = []) -> UseCaseResult {
        .init(state: .failed, code: code, affected: affected)
    }
}

// MARK: - Device access

/// The remembered route and its last probe verdict, both persisted by the
/// setup wizard. Reading a use case never probes the device: a route of
/// `.none` or a non-ready verdict is a hard stop reported back to the caller.
public struct AccessSnapshot: Sendable, Equatable {
    public let route: AccessRoute
    /// The verdict the wizard recorded when it chose the route.
    public let lastProbe: AccessProbe

    public init(route: AccessRoute, lastProbe: AccessProbe) {
        self.route = route
        self.lastProbe = lastProbe
    }

    public var isUsable: Bool {
        route != .none && lastProbe == .ready
    }
}

public protocol AccessProviding: Sendable {
    func snapshot() -> AccessSnapshot
    /// Returns the adapter for the remembered route, or throws
    /// `ToneError.domain(.routeUnavailable)` when there is none.
    func access(for route: AccessRoute) throws -> any ToneAccess
}

// MARK: - Route persistence (wizard writes once, daily path only reads)

/// The wizard's persisted conclusion. Daily operations read this snapshot;
/// they never probe or switch routes on their own.
public protocol RouteStoring: Sendable {
    func load() -> AccessSnapshot
    func save(_ snapshot: AccessSnapshot)
}

/// Whether the Airlift channel can work on this OS. The coordinator owns the
/// version/build rule; injected here so the detection case stays pure and
/// Mac-testable without reading UIDevice.
public protocol AirliftAvailabilityChecking: Sendable {
    func isAirliftAvailable(major: Int, minor: Int, patch: Int, build: String?) -> Bool
}

/// Running OS as values, injected by the composition root.
public struct OSVersionSnapshot: Sendable, Equatable {
    public let major: Int
    public let minor: Int
    public let patch: Int
    public let build: String?

    public init(major: Int, minor: Int, patch: Int, build: String?) {
        self.major = major
        self.minor = minor
        self.patch = patch
        self.build = build
    }
}

// MARK: - Persistence

/// A snapshot of user-selected settings. Values only; no UserDefaults.
public struct SettingsSnapshot: Sendable, Equatable {
    public var mode: SilenceMode
    public var maximumSeconds: Double
    /// Locking is opt-in and only meaningful on a channel that supports it.
    public var lockEnabled: Bool
    public var osBuild: String
    public var language: String

    public init(
        mode: SilenceMode,
        maximumSeconds: Double,
        lockEnabled: Bool,
        osBuild: String,
        language: String
    ) {
        self.mode = mode
        self.maximumSeconds = maximumSeconds
        self.lockEnabled = lockEnabled
        self.osBuild = osBuild
        self.language = language
    }
}

public protocol SettingsReading: Sendable {
    func current() -> SettingsSnapshot
}

/// Original-tone backup kept in the app's Documents folder.
public protocol BackupStoring: Sendable {
    func loadAll() -> [Data?]
    func save(_ data: Data, for file: ToneFile) throws
    /// Whether every required tone has a non-empty, audible backup.
    func isUsable() -> Bool
    /// Persisted marker: silence was applied while no usable backup existed.
    func silencedWithoutBackup() -> Bool
    func setSilencedWithoutBackup(_ value: Bool)
}

/// Cached silence bytes and their manifest. Writing the manifest is the
/// observable event the verification test asserts on.
public protocol SilenceCacheStoring: Sendable {
    func isReady() -> Bool
    func snapshot() -> [String: Data]
    func save(tones: [(name: String, data: Data, sourceHash: String?)]) throws
    func clear()

    /// The domain validator's verdict as a stable machine code: "ready", or a
    /// `SilenceCacheFailure.cause` such as "notGenerated", "silenceSettingChanged",
    /// "systemUpdated", "languageChanged", "generatorChanged", "missing:<name>"
    /// or "damaged:<name>". Diagnostics record this so an exported log says why
    /// the quick path refused instead of only that it refused.
    func cacheStateCode() -> String

    /// The silence mode last written to the device by a successful apply, kept
    /// independent of the bytes in this cache. `FollowSilenceSettings` rebuilds
    /// the cache when the user switches mode, but that does NOT change the
    /// device: this value still records what is actually installed there. It is
    /// the sole basis for deciding whether a "new length" rewrite is needed —
    /// byte comparison against the device cannot infer the mode reliably.
    func recordedAppliedMode() -> SilenceMode?
    func setAppliedMode(_ mode: SilenceMode)
}

public extension SilenceCacheStoring {
    func cacheStateCode() -> String {
        isReady() ? "ready" : "unknown"
    }
}

/// Application-side status bookkeeping (survives a restart).
///
/// These are `async` on purpose: the production binding hops to the main
/// actor (the status journal is `@MainActor`). Use cases run on a generic
/// executor, so a synchronous `assumeIsolated` here would trap at runtime
/// whenever a use case records a result off the main thread.
public protocol StatusReporting: Sendable {
    func noteApplied(readBack: Bool) async
    func noteRestored() async
    func noteVerified(silenced: Bool) async
}

// MARK: - Domain algorithms as a port

/// The waveform/generation capabilities the cases need. Concrete binding to
/// ToneCore lives in the composition root; tests supply deterministic mocks.
/// Returning `Bool` instead of `ToneLoudness` keeps internal domain types out
/// of the application layer's public surface.
public protocol SilenceServicing: Sendable {
    func isSilent(_ data: Data, pathExtension: String) -> Bool
    /// Locale-independent peak of a decoded tone, for diagnostics and the
    /// verification readout. `nil` when the bytes cannot be decoded.
    func peakLabel(_ data: Data, pathExtension: String) -> String?
    /// Numeric peak in dBFS, used to order audible tones from loudest to
    /// quietest. `nil` when the bytes cannot be decoded.
    func peakDBFS(_ data: Data, pathExtension: String) -> Double?
    /// Generates a silent tone matching `original`. `nil` means no usable
    /// original was available for that slot.
    func generate(
        matching original: Data?,
        pathExtension: String,
        targetDuration: Double?
    ) throws -> Data?
    /// The fixed bundled silence bytes for a tone, used by the "bundled" mode
    /// which writes the shipped assets directly instead of generating. `nil`
    /// when the asset is unavailable.
    func bundledData(for file: ToneFile) -> Data?
}

// MARK: - Diagnostics

public struct DiagnosticRecord: Sendable, Equatable {
    public let operation: String
    public let detail: String

    public init(operation: String, detail: String) {
        self.operation = operation
        self.detail = detail
    }
}

public protocol DiagnosticRecording: Sendable {
    func record(_ record: DiagnosticRecord)
}
