//
//  ApplyCachedSilence.swift
//  ToneUseCases
//
//  The locked-screen / Shortcut fast path. Writes the byte-exact silence a
//  previous unlocked run cached for this device in one round trip. It never
//  reads the tones: a read moves a file out of its folder and back, which is
//  unsafe inside a background execution budget.
//
//  Refuses when the route is not usable, the cache is not ready, or there is
//  no usable original backup. It never falls back to the reading path — that
//  decision belongs to the user opening the app, not to a background job.
//

import Foundation
import ToneCore

public struct ApplyCachedSilence: Sendable {

    public init() {}

    public func run(
        files: [ToneFile],
        access: any ToneAccess,
        backup: BackupStoring,
        cache: SilenceCacheStoring,
        settings: SettingsReading,
        status: StatusReporting,
        probe: AccessSnapshot,
        diagnostics: DiagnosticRecording
    ) async -> UseCaseResult {
        guard probe.isUsable else {
            diagnostics.record(.init(operation: "applyCached", detail: probeCode(probe)))
            return .failed("probeUnavailable")
        }
        guard backup.isUsable() else {
            diagnostics.record(.init(operation: "applyCached", detail: "noBackup"))
            return .failed("noBackup")
        }
        guard cache.isReady() else {
            // Record why: a mode mismatch, a system/language change and damaged
            // files all used to look like one bare "cacheUnavailable".
            diagnostics.record(
                .init(operation: "applyCached", detail: "cacheUnavailable:\(cache.cacheStateCode())")
            )
            return .failed("cacheUnavailable")
        }

        let snapshot = cache.snapshot()
        let writes: [ToneWrite] = files.compactMap { file in
            guard let data = snapshot[file.name], !data.isEmpty else { return nil }
            return ToneWrite(
                name: file.name,
                path: file.systemPath,
                data: data,
                backupBeforeOverwrite: false
            )
        }
        // Optional tones ("StartDisclosure.caf" is not shipped on every iOS
        // release) are not required in the cache: a slot the device does not
        // have must not fail the whole quick write.
        let writtenNames = Set(writes.map(\.name))
        let missingRequired = files.filter { !$0.optional && !writtenNames.contains($0.name) }
        guard missingRequired.isEmpty else {
            diagnostics.record(
                .init(operation: "applyCached", detail: "cacheIncomplete:\(missingRequired.map(\.name).joined(separator: ","))")
            )
            return .failed("cacheIncomplete")
        }

        let config = settings.current()
        do {
            _ = try await LockAwareWrite().run(
                writes,
                purpose: .apply,
                settings: config,
                access: access,
                verify: { true }   // The write return code is the source of truth.
            )
        } catch {
            diagnostics.record(.init(operation: "applyCached", detail: writeFailureCode(error)))
            if error is LockTransactionError { return .failed("lockRestoreFailed") }
            return .failed("writeFailed")
        }

        await status.noteApplied(readBack: false)
        // The cached bytes belong to this mode; record it so a later full run
        // does not think the device still sits at the previous length.
        cache.setAppliedMode(config.mode)
        return .performed("silencedQuick", affected: writes.map(\.name))
    }
}
