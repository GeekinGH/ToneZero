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

        // Already silent is a no-op — unless the installed bytes no longer
        // match the selected length and a usable original backup can rebuild.
        if allRequiredSilent(current, for: files, using: services) {
            if backup.isUsable() {
                let rebuilt = rebuild(from: backup.loadAll(), files: files, services: services)
                if let rebuilt, !tonesEqual(rebuilt, current) {
                    return await commit(
                        rebuilt, originals: backup.loadAll(),
                        files: files, access: access, cache: cache, services: services,
                        settings: config, status: status,
                        diagnostics: diagnostics, code: "rebuiltAtNewLength"
                    )
                }
            }
            status.noteApplied(readBack: true)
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
            status.noteApplied(readBack: false)
        }

        // Rule 2: generator needs a format template from every required tone.
        guard allRequiredReadable(current, for: files) else {
            return .failed("originalMissing")
        }
        guard let silent = rebuild(from: current, files: files, services: services) else {
            return .failed("generationFailed")
        }

        return await commit(
            silent, originals: current,
            files: files, access: access, cache: cache, services: services,
            settings: config, status: status,
            diagnostics: diagnostics, code: "silenced"
        )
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
            diagnostics.record(.init(operation: "apply", detail: "writeFailed"))
            return .failed("writeFailed")
        }

        status.noteApplied(readBack: report.verified)

        // Rule 3: no manifest on an unconfirmed write.
        if report.verified {
            let entries = zip(files, silence).compactMap { file, data -> (String, Data, String?)? in
                guard let data else { return nil }
                // sourceHash is supplied by the composition root's cache
                // adapter; the application case owns only the write decision.
                return (file.name, data, nil)
            }
            try? cache.save(tones: entries)
        } else {
            cache.clear()
        }
        return .performed(code, affected: payload.map(\.name))
    }

    // MARK: - Generation

    private func rebuild(
        from originals: [Data?],
        files: [ToneFile],
        services: SilenceServicing
    ) -> [Data?]? {
        guard originals.count == files.count else { return nil }
        return zip(files, originals).map { file, data in
            guard let data, !data.isEmpty else { return nil }
            return try? services.generate(
                matching: data,
                pathExtension: file.originalExtension,
                targetDuration: nil
            )
        }
    }
}
