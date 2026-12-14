//
//  BackupOriginalTones.swift
//  ToneUseCases
//
//  Reads the device tones and stores whatever is audible as the original.
//  Decision comes from the waveform, not from a generated comparison file —
//  an original the generator cannot rebuild is still a valid original to keep.
//

import Foundation
import ToneCore

public struct BackupOriginalTones: Sendable {

    public init() {}

    public func run(
        files: [ToneFile],
        access: any ToneAccess,
        services: SilenceServicing,
        backup: BackupStoring,
        probe: AccessSnapshot,
        diagnostics: DiagnosticRecording
    ) async -> UseCaseResult {
        guard probe.isUsable else {
            diagnostics.record(.init(operation: "backup", detail: probeCode(probe)))
            return .failed("probeUnavailable")
        }

        let read: [String: Data]
        do {
            read = try await access.read(files)
        } catch {
            diagnostics.record(.init(operation: "backup", detail: "readFailed"))
            return .failed("toneReadFailed")
        }

        let current = alignedRead(read, for: files)
        let readable = zip(files, current).filter { $0.1 != nil }
        guard !readable.isEmpty else {
            return .failed("noReadableTone")
        }
        // Already silent: there is no original on this device to keep, so
        // backing up would file silence away as an original.
        if readable.allSatisfy({ services.isSilent($0.1!, pathExtension: $0.0.originalExtension) }) {
            return .skipped("deviceAlreadySilent")
        }

        var saved: [String] = []
        for (index, file) in files.enumerated() {
            guard let data = current.indices.contains(index) ? current[index] : nil else { continue }
            // A quiet slot is not an original; never store it as one.
            if services.isSilent(data, pathExtension: file.originalExtension) { continue }
            do {
                try backup.save(data, for: file)
                saved.append(file.name)
            } catch {
                diagnostics.record(.init(operation: "backup", detail: "saveFailed:\(file.name)"))
                // Partial backup is allowed — the caller reports incompleteness.
            }
        }
        return backup.isUsable()
            ? .performed("backupComplete", affected: saved)
            : .performed("backupPartial", affected: saved)
    }
}
