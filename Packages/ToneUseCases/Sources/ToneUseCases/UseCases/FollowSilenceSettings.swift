//
//  FollowSilenceSettings.swift
//  ToneUseCases
//
//  Rebuilds the cached silence when a silence setting changes, so a
//  locked-screen Shortcut picks up the new length without a device read.
//  Pure local work: no access, no probe, no lock.
//

import Foundation
import ToneCore

public struct FollowSettingsResult: Sendable, Equatable {
    public enum Kind: String, Sendable, Equatable {
        case rebuilt
        case cleared
        case unchanged
    }

    public let kind: Kind
    public let reason: String

    public init(kind: Kind, reason: String) {
        self.kind = kind
        self.reason = reason
    }
}

public struct FollowSilenceSettings: Sendable {

    public init() {}

    /// Rebuilds the local cache from the stored originals when the selected
    /// mode or duration no longer matches the manifest. A missing or stale
    /// cache is cleared so the next unlocked run rebuilds it from the device.
    public func run(
        files: [ToneFile],
        backup: BackupStoring,
        cache: SilenceCacheStoring,
        services: SilenceServicing,
        settings: SettingsReading,
        diagnostics: DiagnosticRecording
    ) -> FollowSettingsResult {
        let config = settings.current()

        guard cache.isReady() else {
            return FollowSettingsResult(kind: .cleared, reason: "cacheNotReady")
        }
        guard backup.isUsable() else {
            cache.clear()
            return FollowSettingsResult(kind: .cleared, reason: "noUsableBackup")
        }

        let originals = backup.loadAll()
        let bundled = SilenceDuration.writesBundledBytes(config.mode)

        var rebuilt: [(name: String, data: Data, sourceHash: String?)] = []
        for (index, file) in files.enumerated() {
            if bundled {
                guard let data = services.bundledData(for: file) else {
                    cache.clear()
                    diagnostics.record(
                        .init(operation: "followSettings", detail: "bundledMissing:\(file.name)")
                    )
                    return FollowSettingsResult(kind: .cleared, reason: "bundledMissing")
                }
                rebuilt.append((file.name, data, nil))
                continue
            }
            guard let original = originals.indices.contains(index) ? originals[index] : nil else {
                cache.clear()
                return FollowSettingsResult(kind: .cleared, reason: "originalMissing")
            }
            let originalDuration = ToneSilence.duration(
                original, pathExtension: file.originalExtension
            )
            let target = SilenceDuration.generationTarget(
                mode: config.mode,
                originalDuration: originalDuration
            )
            guard let data = try? services.generate(
                matching: original,
                pathExtension: file.originalExtension,
                targetDuration: target
            ) else {
                cache.clear()
                diagnostics.record(
                    .init(operation: "followSettings", detail: "generateFailed:\(file.name)")
                )
                return FollowSettingsResult(kind: .cleared, reason: "generationFailed")
            }
            rebuilt.append((file.name, data, nil))
        }

        do {
            try cache.save(tones: rebuilt)
            return FollowSettingsResult(kind: .rebuilt, reason: "settingsChanged")
        } catch {
            cache.clear()
            diagnostics.record(.init(operation: "followSettings", detail: "saveFailed"))
            return FollowSettingsResult(kind: .cleared, reason: "cacheWriteFailed")
        }
    }
}
