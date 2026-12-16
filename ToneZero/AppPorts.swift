//
//  AppPorts.swift
//  ToneZero
//
//  Production bindings for the use-case ports that touch app-owned files and
//  the status journal. The use cases stay pure and Mac-testable; all real IO
//  lives here, reusing the directories and formats 2.1.6 already validated on
//  device so the upgrade does not split the on-disk cache format.
//

import Foundation
import ToneCore
import ToneUseCases

// MARK: - Backup

/// Original-tone backup in Documents/ToneZeroBackups, visible in Files and
/// kept across 2.x, the 3.0 betas, and the current layout (see ToneStorage).
final class AppBackupStore: BackupStoring, @unchecked Sendable {
    private let files: [ToneFile]
    private let directory: URL

    init(files: [ToneFile] = ToneFileCatalog.standard, directory: URL? = nil) {
        self.files = files
        self.directory = directory ?? ToneStorage.backupDirectory
    }

    func loadAll() -> [Data?] {
        files.map { file in
            let url = directory.appending(path: file.backupName)
            guard let data = try? Data(contentsOf: url), !data.isEmpty else { return nil }
            return data
        }
    }

    func save(_ data: Data, for file: ToneFile) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: directory.appending(path: file.backupName), options: .atomic)
    }

    func isUsable() -> Bool {
        let required = files.filter { !$0.optional }
        let loaded = loadAll()
        return zip(files, loaded).allSatisfy { file, data in
            file.optional || (data != nil && data?.isEmpty == false)
        } && required.count > 0
    }

    func silencedWithoutBackup() -> Bool {
        UserDefaults.standard.bool(forKey: "ToneZeroSilencedWithoutBackup")
    }

    func setSilencedWithoutBackup(_ value: Bool) {
        UserDefaults.standard.set(value, forKey: "ToneZeroSilencedWithoutBackup")
    }
}

// MARK: - Silence cache

/// Wraps the domain `SilenceCache` against the app's existing cache directory.
/// The manifest format is identical to 2.1.6's, so an upgrade reuses a valid
/// cache rather than forcing a foreground run.
///
/// The configuration is resolved on every call instead of being captured at
/// launch: the selected silence mode is part of the cache key, and a value
/// frozen at construction time kept stamping the old mode into the manifest
/// after the user switched modes in Settings. The next launch then saw a
/// manifest whose mode disagreed with the saved setting and refused every
/// locked-screen run with `cacheUnavailable` until the cache was deleted and
/// rebuilt.
final class AppSilenceCache: SilenceCacheStoring, @unchecked Sendable {
    // Qualify with the module: the app target also has a legacy `SilenceCache`
    // type, which would otherwise shadow the domain one here.
    private let configurationProvider: @Sendable () -> SilenceCacheConfiguration
    private let requiredNames: [String]
    private let allowedNames: Set<String>

    init(
        configurationProvider: @escaping @Sendable () -> SilenceCacheConfiguration = {
            SilenceCache.configuration
        },
        files: [ToneFile] = ToneFileCatalog.standard
    ) {
        self.configurationProvider = configurationProvider
        self.requiredNames = files.filter { !$0.optional }.map(\.name)
        self.allowedNames = Set(files.map(\.name))
    }

    private var cache: ToneCore.SilenceCache {
        ToneCore.SilenceCache(configuration: configurationProvider())
    }

    private func loadState() -> SilenceCacheState {
        cache.load(requiredNames: requiredNames, allowedNames: allowedNames)
    }

    func isReady() -> Bool {
        if case .ready = loadState() { return true }
        return false
    }

    func cacheStateCode() -> String {
        switch loadState() {
        case .ready: return "ready"
        case .unusable(let failure): return failure.cause
        }
    }

    func snapshot() -> [String: Data] {
        guard case .ready(let snap) = loadState() else { return [:] }
        return Dictionary(uniqueKeysWithValues: snap.tones.map { ($0.name, $0.data) })
    }

    func save(tones: [(name: String, data: Data, sourceHash: String?)]) throws {
        try cache.save(tones: tones.map {
            (name: $0.name, silence: $0.data, sourceHash: $0.sourceHash, originalSeconds: nil)
        })
    }

    func clear() {
        cache.clear()
    }

    // The mode last written to the device, kept SEPARATELY from the cache
    // manifest: FollowSilenceSettings rewrites the manifest when the user
    // switches mode, but that does not touch the device. UserDefaults survives
    // relaunches; a reinstall clears it together with everything else.
    private static let appliedModeKey = "ToneZeroDeviceAppliedSilenceMode"

    // Qualify with ToneCore: the app target declares its own `SilenceMode`
    // mirror in SilenceDuration.swift, which would otherwise shadow the
    // domain type the port requires.
    func recordedAppliedMode() -> ToneCore.SilenceMode? {
        guard let raw = UserDefaults.standard.string(forKey: Self.appliedModeKey)
        else { return nil }
        return ToneCore.SilenceMode(rawValue: raw)
    }

    func setAppliedMode(_ mode: ToneCore.SilenceMode) {
        UserDefaults.standard.set(mode.rawValue, forKey: Self.appliedModeKey)
    }
}

// MARK: - Status reporting

/// Forwards use-case bookkeeping to the existing status journal so the home
/// card keeps showing the same transitions the app always recorded.
struct AppStatusReporter: StatusReporting, Sendable {
    func noteApplied(readBack: Bool) async {
        await MainActor.run {
            ToneZeroStatusStore.shared.noteApplied(readBack: readBack)
        }
    }

    func noteRestored() async {
        await MainActor.run {
            ToneZeroStatusStore.shared.noteRestored()
        }
    }

    func noteVerified(silenced: Bool) async {
        await MainActor.run {
            ToneZeroStatusStore.shared.noteVerified(silenced: silenced)
        }
    }
}
