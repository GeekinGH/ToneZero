//
//  LockAwareWrite.swift
//  ToneUseCases
//
//  One shared write transaction. Every case that changes tone files goes
//  through it, so the lock rules cannot drift between apply / restore /
//  repair:
//
//    ensureUnlocked → write → waveform re-verify → re-lock by policy
//
//  Locking only happens when BOTH the channel supports it and the user
//  enabled it. `.restore` never locks. A failed write restores the original
//  lock state ("补锁") before throwing.
//

import Foundation
import ToneCore

/// Why a write is happening. Decides the post-write lock policy.
public enum WritePurpose: Sendable, Equatable {
    /// Silence / switching length: re-lock when the policy allows.
    case apply
    /// Restore / repair: leave files unlocked even if the user enabled locks.
    case restore
}

public struct WriteReport: Sendable, Equatable {
    public let accessKind: AccessKind
    public let didUnlock: Bool
    public let didRelock: Bool
    public let verified: Bool

    public init(accessKind: AccessKind, didUnlock: Bool, didRelock: Bool, verified: Bool) {
        self.accessKind = accessKind
        self.didUnlock = didUnlock
        self.didRelock = didRelock
        self.verified = verified
    }
}

/// Shared transaction. Deliberately a struct with injected closures — it is
/// not a use case the UI calls directly, and no case imports another.
public struct LockAwareWrite: Sendable {

    public init() {}

    /// Performs the write with lock awareness.
    ///
    /// - Parameters:
    ///   - writes: payload aligned to the tone files being changed.
    ///   - purpose: `.apply` re-locks on success; `.restore` never does.
    ///   - settings: opt-in flag. Ignored when the channel cannot lock.
    ///   - access: the adapter from the remembered route.
    ///   - verify: waveform re-check closure. `false` means the read-back was
    ///     unavailable, not that the write failed — it is reported, not thrown.
    public func run(
        _ writes: [ToneWrite],
        purpose: WritePurpose,
        settings: SettingsSnapshot,
        access: any ToneAccess,
        verify: @Sendable () async -> Bool
    ) async throws -> WriteReport {
        guard !writes.isEmpty else {
            return WriteReport(
                accessKind: access.kind, didUnlock: false, didRelock: false, verified: true
            )
        }

        let lockingEnabled = settings.lockEnabled && access.supportsLocking
        var originallyLocked: [String] = []

        // 1. Ensure unlocked before touching the files. Capture the original
        //    state so a failure can put it back.
        if lockingEnabled {
            for write in writes where await access.isLocked(write.path) {
                originallyLocked.append(write.path)
                try await access.setLocked(write.path, false)
            }
        }
        let didUnlock = !originallyLocked.isEmpty

        // 2. Write, then re-verify. On failure, restore the lock state.
        do {
            try await access.write(writes)
            let verified = await verify()

            var relocked = false
            // 3. Re-lock by policy. On `.apply`, lock every written file so a
            //    freshly silenced tone cannot be reinstated by a background
            //    process. `.restore` deliberately leaves files unlocked: the
            //    originals are now active and must stay writable. Only a failed
            //    write restores the original lock state (补锁, in `catch`).
            if lockingEnabled, purpose == .apply {
                for write in writes {
                    try await access.setLocked(write.path, true)
                    relocked = true
                }
            }

            return WriteReport(
                accessKind: access.kind,
                didUnlock: didUnlock,
                didRelock: relocked,
                verified: verified
            )
        } catch {
            // 补锁: never leave a file less locked than we found it.
            if lockingEnabled {
                for path in originallyLocked {
                    try? await access.setLocked(path, true)
                }
            }
            throw error
        }
    }
}
