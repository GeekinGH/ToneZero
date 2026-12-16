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
//  Lock decisions come from the file's ACTUAL lock flag, never from a setting
//  flag: a file that is locked on the device writes nothing until it is
//  unlocked, no matter what the UI thinks. The lock state observed before the
//  write is restored afterwards for `.apply` (so a write never changes whether
//  a file is locked); `.restore` deliberately leaves files unlocked.
//
//  Invariant: a file is never left less locked than it was found.
//    - If unlocking fails halfway, the files already unlocked are re-locked
//      before the error is thrown.
//    - If the write fails, every file that was unlocked is re-locked.
//    - If writing succeeded but re-locking fails, the failure is surfaced as
//      `LockTransactionError.relockFailed` — never as a silent success: the
//      caller must not report "done" while the protection the user had set is
//      missing.
//
//  Channel detection is read-only and never uses this transaction.
//

import Foundation
import ToneCore

/// Why a write is happening. Decides the post-write lock policy.
public enum WritePurpose: Sendable, Equatable {
    /// Silence / switching length: preserve the exact lock state found.
    case apply
    /// Restore / repair: leave files unlocked even if the user enabled locks.
    case restore
}

/// A failure after the bytes were written: the lock state could not be put
/// back. Distinct from a write failure so the UI does not say "the silence
/// could not be written" when it actually was.
public enum LockTransactionError: Error, Sendable, Equatable {
    case relockFailed(paths: [String])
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
    ///   - purpose: `.apply` restores the original lock state on success;
    ///     `.restore` leaves files unlocked.
    ///   - settings: kept for call-site compatibility; the lock flag here is
    ///     no longer the source of truth — each file's real `isLocked` is.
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

        // Only a lock-capable channel needs this. Unlock every file that is
        // ACTUALLY locked — independent of any setting flag — because the OS
        // refuses writes to immutable files. Record what we found so the
        // original state can be put back afterwards.
        let canLock = access.supportsLocking
        var originallyLocked: [String] = []
        if canLock {
            for write in writes where await access.isLocked(write.path) {
                do {
                    try await access.setLocked(write.path, false)
                    originallyLocked.append(write.path)
                } catch {
                    // Never leave an earlier file unlocked because a later
                    // unlock failed: put back what we already changed.
                    for path in originallyLocked {
                        try? await access.setLocked(path, true)
                    }
                    throw error
                }
            }
        }
        let didUnlock = !originallyLocked.isEmpty

        // Write. On failure, restore the lock state before throwing.
        do {
            try await access.write(writes)
        } catch {
            for path in originallyLocked {
                try? await access.setLocked(path, true)
            }
            throw error
        }

        // The bytes are on the device from here on. A read-back that cannot
        // confirm them is reported as `verified == false`, never thrown.
        let verified = await verify()

        // Re-lock by policy:
        //   .apply   – restore the exact state found: a locked tone stays
        //              locked, a free one stays free.
        //   .restore – deliberately leave files unlocked: the originals are
        //              active and must stay writable.
        var failedRelocks: [String] = []
        let shouldRelock = canLock && purpose != .restore
        if shouldRelock {
            for path in originallyLocked {
                do {
                    try await access.setLocked(path, true)
                } catch {
                    failedRelocks.append(path)
                }
            }
        }
        guard failedRelocks.isEmpty else {
            // The write already landed; saying "writeFailed" would lie.
            throw LockTransactionError.relockFailed(paths: failedRelocks)
        }

        return WriteReport(
            accessKind: access.kind,
            didUnlock: didUnlock,
            didRelock: shouldRelock && !originallyLocked.isEmpty,
            verified: verified
        )
    }
}
