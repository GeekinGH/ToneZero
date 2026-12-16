//
//  LockTones.swift
//  ToneUseCases
//
//  Explicit lock / unlock of one or more tones. Only meaningful on a channel
//  that reports `supportsLocking == true`; on Airlift this is a clean no-op
//  rather than an error, because locking is a capability difference.
//  Uninstalling while a tone is locked is dangerous, so every lock is recorded
//  in diagnostics with an explicit warning marker.
//

import Foundation
import ToneCore

public struct LockReport: Sendable, Equatable {
    public let supported: Bool
    public let lockedPaths: [String]
    public let unsupportedPaths: [String]

    public init(supported: Bool, lockedPaths: [String], unsupportedPaths: [String]) {
        self.supported = supported
        self.lockedPaths = lockedPaths
        self.unsupportedPaths = unsupportedPaths
    }
}

public struct LockTones: Sendable {

    public init() {}

    public func lock(
        paths: [String],
        access: any ToneAccess,
        settings: SettingsReading,
        probe: AccessSnapshot,
        diagnostics: DiagnosticRecording
    ) async -> LockReport {
        guard probe.isUsable else {
            diagnostics.record(.init(operation: "lock", detail: probeCode(probe)))
            return LockReport(supported: false, lockedPaths: [], unsupportedPaths: paths)
        }
        // Locking is opt-in by the explicit call itself — there is no separate
        // intent flag that can drift from the device's real lock state. The
        // `settings` parameter is retained for call-site compatibility but is
        // intentionally not consulted here.
        guard access.supportsLocking else {
            return LockReport(supported: false, lockedPaths: [], unsupportedPaths: paths)
        }

        var locked: [String] = []
        for path in paths {
            do {
                try await access.setLocked(path, true)
                locked.append(path)
                diagnostics.record(
                    .init(operation: "lock", detail: "locked:\(path);uninstallRequiresUnlock")
                )
            } catch {
                diagnostics.record(.init(operation: "lock", detail: "failed:\(path)"))
            }
        }
        return LockReport(
            supported: true,
            lockedPaths: locked,
            unsupportedPaths: paths.filter { !locked.contains($0) }
        )
    }

    public func unlock(
        paths: [String],
        access: any ToneAccess,
        probe: AccessSnapshot,
        diagnostics: DiagnosticRecording
    ) async -> LockReport {
        guard probe.isUsable, access.supportsLocking else {
            return LockReport(supported: false, lockedPaths: [], unsupportedPaths: paths)
        }
        var unlocked: [String] = []
        for path in paths {
            do {
                try await access.setLocked(path, false)
                unlocked.append(path)
            } catch {
                diagnostics.record(.init(operation: "unlock", detail: "failed:\(path)"))
            }
        }
        return LockReport(
            supported: true,
            lockedPaths: [],
            unsupportedPaths: paths.filter { !unlocked.contains($0) }
        )
    }
}
