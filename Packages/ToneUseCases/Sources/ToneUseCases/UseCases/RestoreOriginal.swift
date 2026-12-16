//
//  RestoreOriginal.swift
//  ToneUseCases
//
//  Puts the backed-up originals back. The write goes through LockAwareWrite
//  with `.restore`, so files are never re-locked — the originals are active
//  again and must stay writable.
//

import Foundation
import ToneCore

public struct RestoreOriginal: Sendable {

    public init() {}

    public func run(
        files: [ToneFile],
        access: any ToneAccess,
        services: SilenceServicing,
        backup: BackupStoring,
        settings: SettingsReading,
        status: StatusReporting,
        probe: AccessSnapshot,
        diagnostics: DiagnosticRecording
    ) async -> UseCaseResult {
        guard probe.isUsable else {
            diagnostics.record(.init(operation: "restore", detail: probeCode(probe)))
            return .failed("probeUnavailable")
        }

        let originals = backup.loadAll()
        let usable = backup.isUsable()
        let hadSilencedWithoutBackup = backup.silencedWithoutBackup()

        // Nothing to restore and nothing ever changed → no device read.
        if !usable, !hadSilencedWithoutBackup {
            await status.noteRestored()
            return .skipped("alreadyOriginal")
        }

        let read: [String: Data]
        do {
            read = try await access.read(files)
        } catch {
            diagnostics.record(.init(operation: "restore", detail: "readFailed"))
            return .failed("toneReadFailed")
        }
        let current = alignedRead(read, for: files)

        if !usable {
            // We silenced without a backup. If a readable tone is audible,
            // iOS already regenerated the originals — nothing to write.
            let readable = zip(files, current).filter { $0.1 != nil }
            if !readable.isEmpty,
               readable.contains(where: { !services.isSilent($0.1!, pathExtension: $0.0.originalExtension) }) {
                backup.setSilencedWithoutBackup(false)
                await status.noteRestored()
                return .performed("originalsRegenerated")
            }
            return .failed("languageRestoreRequired")
        }

        if tonesEqual(current, originals) {
            backup.setSilencedWithoutBackup(false)
            await status.noteRestored()
            return .skipped("alreadyOriginal")
        }

        let payload = writePayload(originals, for: files)
        let transaction = LockAwareWrite()
        do {
            let report = try await transaction.run(
                payload,
                purpose: .restore,
                settings: settings.current(),
                access: access,
                verify: { [files, originals, services, access] in
                    guard let read = try? await access.read(files) else { return false }
                    let actual = alignedRead(read, for: files)
                    return zip(files, originals).enumerated().allSatisfy { index, pair in
                        let (file, expected) = pair
                        guard let expected else { return true }
                        guard let readBack = actual.indices.contains(index) ? actual[index] : nil
                        else { return false }
                        // Restored originals must be audible — silence here
                        // means the restore did not take effect.
                        return readBack == expected
                            && !services.isSilent(readBack, pathExtension: file.originalExtension)
                    }
                }
            )
            // A restore that the read-back cannot confirm must not be
            // reported as success nor flip the remembered state to original.
            guard report.verified else {
                diagnostics.record(.init(operation: "restore", detail: "writeUnverified"))
                return .failed("writeUnverified")
            }
            backup.setSilencedWithoutBackup(false)
            await status.noteRestored()
            return .performed("restored", affected: payload.map(\.name))
        } catch {
            diagnostics.record(.init(operation: "restore", detail: writeFailureCode(error)))
            if error is LockTransactionError { return .failed("lockRestoreFailed") }
            return .failed("writeFailed")
        }
    }
}
