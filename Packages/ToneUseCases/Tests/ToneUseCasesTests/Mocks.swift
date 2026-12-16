import Foundation
import ToneCore
import ToneAccess
@testable import ToneUseCases

// MARK: - Tone catalog used across the tests

enum TestCatalog {
    static let start = ToneFile(
        name: "StartDisclosureWithTone.m4a",
        systemPath: "/tone/StartDisclosureWithTone.m4a",
        backupName: "StartDisclosureWithTone.m4a",
        resourceName: "ToneZeroStartSilence",
        resourceExtension: "m4a",
        optional: false
    )
    static let stop = ToneFile(
        name: "StopDisclosure.caf",
        systemPath: "/tone/StopDisclosure.caf",
        backupName: "StopDisclosure.caf",
        resourceName: "ToneZeroStopSilence",
        resourceExtension: "caf",
        optional: false
    )
    static let files = [start, stop]

    /// Audible stands in for an original tone; silence stands in for a muted one.
    static let audible = Data("ORIGINAL-TONE-AUDIBLE".utf8)
    static let audible2 = Data("ORIGINAL-TONE-STOP-AUDIBLE".utf8)
    static let silence = Data("GENERATED-SILENCE".utf8)
}

// MARK: - Access mock

/// Recorded calls, so tests can assert the exact unlock / write / re-lock order.
final class MockAccess: ToneAccess, @unchecked Sendable {
    let kind: AccessKind
    let supportsLocking: Bool

    /// Current on-device bytes. A failed read throws instead.
    var stored: [String: Data]
    var readError: Error?
    var writeError: Error?
    var lockError: Error?
    var probeResult: AccessProbe = .ready
    /// Per-path failures injected during the transaction so partial unlock /
    /// re-lock states can be exercised without failing every lock call.
    var unlockFailurePaths: Set<String> = []
    var relockFailurePaths: Set<String> = []

    /// Interactions in order, e.g. "unlock:/p", "write", "lock:/p".
    private(set) var events: [String] = []
    private var lockState: [String: Bool]

    init(
        kind: AccessKind = .hotd0g,
        supportsLocking: Bool = true,
        stored: [String: Data] = [:],
        lockedPaths: [String] = []
    ) {
        self.kind = kind
        self.supportsLocking = supportsLocking
        self.stored = stored
        self.lockState = Dictionary(uniqueKeysWithValues: lockedPaths.map { ($0, true) })
    }

    var isProbeReady: Bool { probeResult == .ready }

    func probe() async -> AccessProbe { probeResult }

    func read(_ files: [ToneFile]) async throws -> [String: Data] {
        if let readError { throw readError }
        var out: [String: Data] = [:]
        let source = readOverride ?? stored
        for file in files {
            if let data = source[file.name] { out[file.name] = data }
        }
        return out
    }

    /// Fails only the first write, so a probe can exercise the rollback path
    /// (the second write restores originals and succeeds).
    var failWritesOnce = false
    private var didFailOnce = false

    func write(_ payload: [ToneWrite]) async throws {
        events.append("write")
        if failWritesOnce, !didFailOnce {
            didFailOnce = true
            throw MockError.injected
        }
        if let writeError { throw writeError }
        for item in payload { stored[item.name] = item.data }
    }

    /// Optional override: what a read returns after a write. Used to model a
    /// write the read-back cannot confirm, without touching the stored bytes.
    var readOverride: [String: Data]?

    func setLocked(_ path: String, _ locked: Bool) async throws {
        events.append("\(locked ? "lock" : "unlock"):\(path)")
        if lockError != nil { throw MockError.injected }
        if locked, relockFailurePaths.contains(path) { throw MockError.injected }
        if !locked, unlockFailurePaths.contains(path) { throw MockError.injected }
        lockState[path] = locked
    }

    func isLocked(_ path: String) async -> Bool {
        lockState[path] ?? false
    }

    func locked(_ path: String) -> Bool { lockState[path] ?? false }

    enum MockError: Error { case injected }
}

struct Provider: AccessProviding, Sendable {
    let snapshotValue: AccessSnapshot
    let access: any ToneAccess

    func snapshot() -> AccessSnapshot { snapshotValue }
    func access(for route: AccessRoute) throws -> any ToneAccess {
        guard route == snapshotValue.route, route != .none else {
            throw ToneError.domain(.routeUnavailable)
        }
        return access
    }
}

// MARK: - Persistence mocks

final class BackupMock: BackupStoring, @unchecked Sendable {
    var storage: [String: Data]
    /// nil = derive from `storage`; a fixed value forces a scenario.
    var usable: Bool?
    var silencedWithout: Bool = false
    private(set) var savedNames: [String] = []

    init(storage: [String: Data] = [:], usable: Bool? = nil) {
        self.storage = storage
        self.usable = usable
    }

    func loadAll() -> [Data?] { TestCatalog.files.map { storage[$0.name] } }
    func save(_ data: Data, for file: ToneFile) throws {
        storage[file.name] = data
        savedNames.append(file.name)
    }
    /// When `usable` is nil, derive usability from the stored bytes: every
    /// required tone must be present and audible. Mirrors the real rule.
    func isUsable() -> Bool {
        if let usable { return usable }
        return TestCatalog.files.allSatisfy { file in
            guard let data = storage[file.name], !data.isEmpty else { return false }
            return [TestCatalog.audible, TestCatalog.audible2].contains(data)
        }
    }
    func silencedWithoutBackup() -> Bool { silencedWithout }
    func setSilencedWithoutBackup(_ value: Bool) { silencedWithout = value }
}

final class CacheMock: SilenceCacheStoring, @unchecked Sendable {
    var ready: Bool = true
    var tones: [String: Data] = [:]
    private(set) var saveCount = 0
    private(set) var savedTones: [(String, Data, String?)] = []
    private(set) var clearCount = 0
    var appliedMode: SilenceMode? = nil
    /// Forces the code returned by `cacheStateCode()`; nil derives from `ready`.
    var stateCodeOverride: String? = nil

    func isReady() -> Bool { ready }
    func cacheStateCode() -> String { stateCodeOverride ?? (ready ? "ready" : "unknown") }
    func snapshot() -> [String: Data] { tones }
    func save(tones: [(name: String, data: Data, sourceHash: String?)]) throws {
        saveCount += 1
        savedTones = tones.map { ($0.name, $0.data, $0.sourceHash) }
    }
    func clear() { clearCount += 1; saveCount = 0 }
    func recordedAppliedMode() -> SilenceMode? { appliedMode }
    func setAppliedMode(_ mode: SilenceMode) { appliedMode = mode }
}

struct Settings: SettingsReading, Sendable {
    var snapshot = SettingsSnapshot(
        mode: .original, maximumSeconds: 1.8,
        lockEnabled: false, osBuild: "24B5089g", language: "zh-Hans-US"
    )
    func current() -> SettingsSnapshot { snapshot }
}

final class StatusMock: StatusReporting, @unchecked Sendable {
    private(set) var appliedReadBack: [Bool] = []
    private(set) var restored = 0
    private(set) var verified: [Bool] = []
    func noteApplied(readBack: Bool) async { appliedReadBack.append(readBack) }
    func noteRestored() async { restored += 1 }
    func noteVerified(silenced: Bool) async { verified.append(silenced) }
}

final class DiagMock: DiagnosticRecording, @unchecked Sendable {
    private(set) var records: [DiagnosticRecord] = []
    func record(_ record: DiagnosticRecord) { records.append(record) }
}

// MARK: - Silence service mock

/// Classifies by byte content, so tests stay deterministic and need no audio.
final class SilenceService: SilenceServicing, @unchecked Sendable {
    var audibleMarkers: [Data] = [TestCatalog.audible, TestCatalog.audible2]
    var generateError: Bool = false
    /// Bundled bytes returned for the "bundled" mode. nil = asset unavailable.
    var bundledBytes: Data? = TestCatalog.silence
    /// Records the target duration passed to generate, so tests can assert the
    /// mode reached the generator.
    var lastTargetDuration: Double?
    var generateCallCount = 0

    func isSilent(_ data: Data, pathExtension: String) -> Bool {
        !audibleMarkers.contains(data)
    }

    /// Deterministic peaks for tests: audible markers read loud, everything
    /// else reads as digital silence.
    func peakLabel(_ data: Data, pathExtension: String) -> String? {
        peakDBFS(data, pathExtension: pathExtension).map { String(format: "%.1f dB", $0) }
    }

    func peakDBFS(_ data: Data, pathExtension: String) -> Double? {
        audibleMarkers.contains(data) ? -3.5 : -120
    }

    func generate(
        matching original: Data?,
        pathExtension: String,
        targetDuration: Double?
    ) throws -> Data? {
        generateCallCount += 1
        lastTargetDuration = targetDuration
        guard !generateError, original != nil else { return nil }
        return TestCatalog.silence
    }

    func bundledData(for file: ToneFile) -> Data? {
        bundledBytes
    }
}

func usableProbe() -> AccessSnapshot {
    AccessSnapshot(route: .hotd0g, lastProbe: .ready)
}

func unusableProbe() -> AccessSnapshot {
    AccessSnapshot(route: .none, lastProbe: .unavailable(reason: "noChannel"))
}
