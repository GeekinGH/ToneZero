//
//  ApplySilence.swift
//  ToneUseCases
//
//  Writes generated silence to the device. Three rules this case owns:
//
//  1. No usable backup → back up first. The read is what stops silence from
//     being written over the only copy of the originals.
//  2. Generation needs every required original — a silent file in the wrong
//     format can disable call recording.
//  3. The cache manifest is written only after a verified write. A write the
//     read-back could not confirm must never be recorded as a cached truth.
//
//  The write itself goes through LockAwareWrite; this case never touches the
//  lock directly.
//

import Foundation
import ToneCore

public struct ApplySilence: Sendable {

    public init() {}

    public func run(
        files: [ToneFile],
        access: any ToneAccess,
        services: SilenceServicing,
        backup: BackupStoring,
        cache: SilenceCacheStoring,
        settings: SettingsReading,
        status: StatusReporting,
        probe: AccessSnapshot,
        diagnostics: DiagnosticRecording
    ) async -> UseCaseResult {
        guard probe.isUsable else {
            diagnostics.record(.init(operation: "apply", detail: probeCode(probe)))
            return .failed("probeUnavailable")
        }

        let config = settings.current()
        let read: [String: Data]
        do {
            read = try await access.read(files)
        } catch {
            diagnostics.record(.init(operation: "apply", detail: "readFailed"))
            return .failed("toneReadFailed")
        }
        let current = alignedRead(read, for: files)

        // Already silent: the decision to rewrite is a MODE change, never a
        // byte comparison. The bytes on the device cannot reliably tell us
        // which mode produced them (a channel switch or an iOS re-encode
        // changes them without any user intent). The recorded applied mode is
        // the only trustworthy fact: equal → idempotent no-op, different (or
        // unknown) → rebuild at the selected mode and report "new length".
        if allRequiredSilent(current, for: files, using: services) {
            // Only a DIFFERENT recorded mode triggers a rewrite. An unknown
            // (nil) record — e.g. a device silenced by an older build — is
            // treated as already matching: never rewrite on missing history.
            if let recorded = cache.recordedAppliedMode(), recorded != config.mode,
               backup.isUsable() {
                let rebuilt = rebuild(
                    from: backup.loadAll(), files: files, services: services, mode: config.mode
                )
                if let rebuilt {
                    return await commit(
                        rebuilt, originals: backup.loadAll(),
                        files: files, access: access, cache: cache, services: services,
                        settings: config, status: status,
                        diagnostics: diagnostics, code: "rebuiltAtNewLength"
                    )
                }
            }
            if !backup.isUsable() {
                // The originals were silenced but the backup is gone: remember
                // it so Restore explains that a language change is required.
                backup.setSilencedWithoutBackup(true)
            }

            let cacheRebuilt = rebuildCacheIfNeeded(
                current: current, rebuilt: nil, files: files,
                services: services, cache: cache, diagnostics: diagnostics
            )

            // The device is already silent at the selected mode: record that
            // fact so later runs stay idempotent.
            cache.setAppliedMode(config.mode)
            await status.noteApplied(readBack: true)
            if !backup.isUsable() {
                return .skipped("alreadySilentBackupMissing")
            }
            if cacheRebuilt {
                return .skipped("alreadySilentCacheRebuilt")
            }
            return .skipped("alreadySilent")
        }

        // Rule 1: back up before the first write.
        if !backup.isUsable() {
            for (index, file) in files.enumerated() {
                guard let data = current.indices.contains(index) ? current[index] : nil,
                      !services.isSilent(data, pathExtension: file.originalExtension) else { continue }
                try? backup.save(data, for: file)
            }
            if !backup.isUsable() {
                // Rule 2: a required original could not be captured. Writing
                // silence now would destroy the only copy.
                return .failed("backupIncomplete")
            }
            await status.noteApplied(readBack: false)
        }

        // Rule 2: generator needs a format template from every required tone.
        guard allRequiredReadable(current, for: files) else {
            return .failed("originalMissing")
        }
        guard let silent = rebuild(from: current, files: files, services: services, mode: config.mode) else {
            return .failed("generationFailed")
        }

        return await commit(
            silent, originals: current,
            files: files, access: access, cache: cache, services: services,
            settings: config, status: status,
            diagnostics: diagnostics, code: "silenced"
        )
    }

    /// The silence already on the device is itself the most reliable copy of
    /// "what works here". When the lock-screen cache was deleted, rebuild it
    /// from the installed bytes (or from the regenerated bytes) without any
    /// extra device session — the read above already happened.
    private func rebuildCacheIfNeeded(
        current: [Data?],
        rebuilt: [Data?]?,
        files: [ToneFile],
        services: SilenceServicing,
        cache: SilenceCacheStoring,
        diagnostics: DiagnosticRecording
    ) -> Bool {
        guard !cache.isReady() else { return false }
        let source = rebuilt ?? current
        let entries = zip(files, source).compactMap { file, data -> (String, Data, String?)? in
            guard let data, !data.isEmpty,
                  services.isSilent(data, pathExtension: file.originalExtension)
            else { return nil }
            return (file.name, data, nil)
        }
        let requiredCount = files.filter { !$0.optional }.count
        guard entries.count >= requiredCount else {
            diagnostics.record(.init(operation: "apply", detail: "cacheRebuildIncomplete"))
            return false
        }
        do {
            try cache.save(tones: entries)
            diagnostics.record(.init(operation: "apply", detail: "cacheRebuiltFromDevice"))
            return true
        } catch {
            diagnostics.record(.init(operation: "apply", detail: "cacheRebuildFailed"))
            return false
        }
    }

    // MARK: - Commit

    private func commit(
        _ silence: [Data?],
        originals: [Data?],
        files: [ToneFile],
        access: any ToneAccess,
        cache: SilenceCacheStoring,
        services: SilenceServicing,
        settings: SettingsSnapshot,
        status: StatusReporting,
        diagnostics: DiagnosticRecording,
        code: String
    ) async -> UseCaseResult {
        let payload = writePayload(silence, for: files)
        let transaction = LockAwareWrite()
        let report: WriteReport
        do {
            report = try await transaction.run(
                payload,
                purpose: .apply,
                settings: settings,
                access: access,
                verify: { [files, silence, services, access] in
                    guard let read = try? await access.read(files) else { return false }
                    let actual = alignedRead(read, for: files)
                    return zip(files, silence).enumerated().allSatisfy { index, pair in
                        let (file, expected) = pair
                        guard let expected else { return true }
                        guard let readBack = actual.indices.contains(index) ? actual[index] : nil
                        else { return false }
                        // Byte equality first; a lossy re-encode that is still
                        // silent is also a success.
                        return readBack == expected
                            || services.isSilent(readBack, pathExtension: file.originalExtension)
                    }
                }
            )
        } catch {
            // Classify the failure so the log can tell a signature/channel
            // problem from a lock or I/O problem on the next reproduction.
            diagnostics.record(.init(operation: "apply", detail: writeFailureCode(error)))
            if error is LockTransactionError { return .failed("lockRestoreFailed") }
            return .failed("writeFailed")
        }

        // Rule 3: no manifest on an unconfirmed write — and never report
        // success when the read-back could not confirm the bytes landed.
        guard report.verified else {
            await status.noteApplied(readBack: false)
            cache.clear()
            diagnostics.record(.init(operation: "apply", detail: "writeUnverified"))
            return .failed("writeUnverified")
        }
        await status.noteApplied(readBack: true)

        let entries = zip(files, silence).compactMap { file, data -> (String, Data, String?)? in
            guard let data else { return nil }
            // sourceHash is supplied by the composition root's cache
            // adapter; the application case owns only the write decision.
            return (file.name, data, nil)
        }
        do {
            try cache.save(tones: entries)
            cache.setAppliedMode(settings.mode)
        } catch {
            // The write landed on the device but the quick copy could not be
            // saved: drop whatever old copy is there and say so in the log, so
            // a later quick run never writes bytes for a different mode.
            cache.clear()
            diagnostics.record(.init(operation: "apply", detail: "cacheSaveFailed"))
        }
        if report.accessKind == .airlift {
            diagnostics.record(.init(operation: "apply", detail: "airliftWriteVerified"))
        }
        return .performed(code, affected: payload.map(\.name))
    }

    // MARK: - Generation

    /// Produces the silence bytes for every slot according to the selected
    /// mode: bundled writes the shipped assets directly, generated targets the
    /// encoder floor, original targets each tone's own length. This mirrors the
    /// 2.1.6 behaviour the design keeps unchanged.
    private func rebuild(
        from originals: [Data?],
        files: [ToneFile],
        services: SilenceServicing,
        mode: SilenceMode
    ) -> [Data?]? {
        guard originals.count == files.count else { return nil }
        if SilenceDuration.writesBundledBytes(mode) {
            return files.map { services.bundledData(for: $0) }
        }
        return zip(files, originals).map { file, data in
            guard let data, !data.isEmpty else { return nil }
            let originalDuration = ToneSilence.duration(data, pathExtension: file.originalExtension)
            let target = SilenceDuration.generationTarget(
                mode: mode,
                originalDuration: originalDuration
            )
            return try? services.generate(
                matching: data,
                pathExtension: file.originalExtension,
                targetDuration: target
            )
        }
    }
}
