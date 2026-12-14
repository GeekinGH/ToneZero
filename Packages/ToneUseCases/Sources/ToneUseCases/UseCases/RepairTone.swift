//
//  RepairTone.swift
//  ToneUseCases
//
//  Puts one tone back from the local backup using the write channel only.
//  A read moves a file out of place; a write creates a symlink and drops the
//  payload through it. So this is the one path that cannot make a damaged
//  read worse. Restored bytes are the *audible original* — a working device
//  matters more than preserving silence.
//

import Foundation
import ToneCore

public enum RepairOutcome: String, Sendable, Equatable {
    case restoredFromBackup
    case noBackup
    case writeBackFailed
}

public struct RepairTone: Sendable {

    /// Number of write attempts with a short backoff between them. Injected so
    /// tests do not sleep.
    public let attempts: Int
    public let backoffNanos: UInt64

    public init(attempts: Int = 3, backoffNanos: UInt64 = 0) {
        self.attempts = max(1, attempts)
        self.backoffNanos = backoffNanos
    }

    public func run(
        file: ToneFile,
        backedUpData: Data?,
        settings: SettingsReading,
        access: any ToneAccess,
        probe: AccessSnapshot,
        diagnostics: DiagnosticRecording
    ) async -> RepairOutcome {
        guard probe.isUsable else {
            diagnostics.record(.init(operation: "repair", detail: probeCode(probe)))
            return .writeBackFailed
        }

        guard let data = backedUpData, !data.isEmpty else {
            return .noBackup
        }

        let write = ToneWrite(
            name: file.name,
            path: file.systemPath,
            data: data,
            backupBeforeOverwrite: false
        )
        // Repair is a restore: lock-aware but never re-locks.
        let transaction = LockAwareWrite()
        for attempt in 0..<attempts {
            do {
                _ = try await transaction.run(
                    [write],
                    purpose: .restore,
                    settings: settings.current(),
                    access: access,
                    verify: { true }   // write channel is the source of truth here
                )
                return .restoredFromBackup
            } catch {
                diagnostics.record(
                    .init(operation: "repair", detail: "attempt\(attempt + 1)Failed")
                )
                if attempt < attempts - 1, backoffNanos > 0 {
                    try? await Task.sleep(nanoseconds: backoffNanos)
                }
            }
        }
        return .writeBackFailed
    }
}
