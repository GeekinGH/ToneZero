//
//  FollowSilenceSettings.swift
//  ToneUseCases
//
//  Rebuilds the cached silence when a silence setting changes, so a
//  locked-screen Shortcut picks up the new length without a device read.
//  Pure local work: no access, no probe, no lock.
//
//  Only a mode change may be followed locally. A missing cache belongs to the
//  first full run; a system update, language change or damaged cache needs a
//  read of the device and is left for that run, because the UI should keep
//  naming the real reason instead of inventing bytes from an old backup.
//

import Foundation
import ToneCore

public struct FollowSettingsResult: Sendable, Equatable {
    public enum Kind: String, Sendable, Equatable {
        case rebuilt
        case cleared
        case skipped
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

    /// Rebuilds the local cache from the stored originals when only the
    /// selected mode changed. Any other unusable state is left untouched so
    /// the next unlocked run rebuilds it from the device.
    public func run(
        files: [ToneFile],
        backup: BackupStoring,
        cache: SilenceCacheStoring,
        services: SilenceServicing,
        settings: SettingsReading,
        diagnostics: DiagnosticRecording
    ) -> FollowSettingsResult {
        let config = settings.current()
        let stateCode = cache.cacheStateCode()

        if stateCode == "ready" {
            return FollowSettingsResult(kind: .unchanged, reason: "upToDate")
        }
        guard stateCode == "silenceSettingChanged" else {
            // Missing: first full run creates it. Everything else (system or
            // language change, generator update, damaged files) must not be
            // rebuilt from a backup; the next device read handles it.
            let reason = stateCode == "notGenerated" ? "cacheNotReady" : stateCode
            diagnostics.record(
                .init(operation: "followSettings", detail: "skipped:\(stateCode)")
            )
            return FollowSettingsResult(kind: .skipped, reason: reason)
        }

        guard backup.isUsable() else {
            cache.clear()
            diagnostics.record(
                .init(operation: "followSettings", detail: "cleared:noUsableBackup")
            )
            return FollowSettingsResult(kind: .cleared, reason: "noUsableBackup")
        }

        let originals = backup.loadAll()
        let bundled = SilenceDuration.writesBundledBytes(config.mode)

        var rebuilt: [(name: String, data: Data, sourceHash: String?)] = []
        for (index, file) in files.enumerated() {
            if bundled {
                guard let data = services.bundledData(for: file) else {
                    if file.optional { continue }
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
                if file.optional { continue }
                cache.clear()
                diagnostics.record(
                    .init(operation: "followSettings", detail: "originalMissing:\(file.name)")
                )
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
            diagnostics.record(
                .init(operation: "followSettings", detail: "rebuilt:\(config.mode.rawValue)")
            )
            return FollowSettingsResult(kind: .rebuilt, reason: "settingsChanged")
        } catch {
            cache.clear()
            diagnostics.record(.init(operation: "followSettings", detail: "saveFailed"))
            return FollowSettingsResult(kind: .cleared, reason: "cacheWriteFailed")
        }
    }
}
