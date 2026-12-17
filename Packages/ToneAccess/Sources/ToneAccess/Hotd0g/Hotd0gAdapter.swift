//
//  Hotd0gAdapter.swift
//  ToneAccess
//
//  First-choice channel: direct on-device file access through the hotd0g
//  XPC shim. Implements the same ToneAccess port as the Airlift adapter, so
//  the use-case layer never branches on channel identity.
//
//  Two rules are enforced here and must not be relaxed:
//   * No system-version gate. Any version is tried for real; the wizard's
//     probe — not a version table — decides the route (P5).
//   * All file operations go through the shared serial executor, because the
//     shim's sandbox extension is process-wide and two concurrent walks of the
//     same path can strand a file in Media.
//

import Foundation
import ToneCore

public final class Hotd0gAdapter: ToneAccess, @unchecked Sendable {
    public let kind: AccessKind = .hotd0g
    /// Only hotd0g offers the immutable-flag lock. Airlift reports false.
    public let supportsLocking: Bool = true

    private let bridge: any Hotd0gBridging
    private let executor: SerialExecutor

    /// A probe file the wizard asks the shim to read. Passed in so the adapter
    /// holds no hard-coded device path and stays testable off-device.
    private let probePath: String?

    init(
        bridge: any Hotd0gBridging,
        executor: SerialExecutor = SerialExecutor(),
        probePath: String? = nil
    ) {
        self.bridge = bridge
        self.executor = executor
        self.probePath = probePath
    }

    /// Convenience factory used by the app. The real bridge exists only on
    /// iOS; on other platforms this traps, which is acceptable because the
    /// adapter is only constructed inside the iOS app target.
    public static func make(probePath: String? = nil) -> Hotd0gAdapter {
        #if canImport(Hotd0gShimC)
        return Hotd0gAdapter(bridge: LiveHotd0gBridge(), probePath: probePath)
        #else
        fatalError("hotd0g shim is only available in the iOS app target")
        #endif
    }

    // MARK: - Probe

    /// A full capability check driven by what the device actually does, not by
    /// a preflight verdict (P5: the on-device probe decides the route):
    ///   1. connect — the XPC link (the shim skips the gated control call).
    ///   2. read    — one real file read, if a probe path was supplied.
    ///   3. signing — only a fallback attribution when a real attempt failed.
    ///
    /// The signature identifier is diagnostic, not a gate. A guest container
    /// such as LiveContainer can report a bundle-id mismatch (the kernel sees
    /// the host's `application-identifier`, the app sees its own bundle id)
    /// while `siriactionsd` still honours the host's real signature and every
    /// read/write succeeds. A mismatch is therefore never allowed to reject a
    /// channel that works. It is consulted only AFTER a real failure, and only
    /// to explain a failed XPC connect: that is the point where a wrong
    /// signature produces NSCocoaErrorDomain 4097.
    ///
    /// A failed file read keeps its own reason (carrier, grant, missing tone…)
    /// even when the identifier disagrees. Rewriting those to signatureMismatch
    /// would send a user with a carrier/grant problem off to re-sign, which
    /// cannot help. Any version reaches the real attempts; there is no OS gate.
    public func probe() async -> AccessProbe {
        // Explicit probes always re-search the carrier: a folder that appears
        // in Files after launch, or iCloud Drive just switched on, must be
        // picked up. A successful carrier is cached for the rest of this run;
        // failures are never cached.
        bridge.resetCarrier()
        let link = bridge.connect()
        guard link.ok else {
            // Only a failed connection is attributed to a mismatched identity:
            // that is the signature-sensitive step. Everything else reports the
            // shim's own reason so the UI can give an accurate next step.
            if bridge.signingInfo().bundleMismatch {
                return .signatureMismatch
            }
            return .unavailable(reason: link.failureReason)
        }
        if let path = probePath {
            let read = await readOne(path)
            if !read.ok {
                // Honest reason even under a mismatch: in a guest container a
                // missing carrier or a refused grant is not a signing problem.
                return .unavailable(reason: read.failureReason)
            }
        }
        // The real connect (and read, when present) succeeded. That is the
        // channel's capability; the identifier must not overrule it.
        return .ready
    }

    // MARK: - Read / write

    public func read(_ files: [ToneFile]) async throws -> [String: Data] {
        try await executor.run {
            var result: [String: Data] = [:]
            for file in files {
                let reply = self.bridge.readFile(file.systemPath)
                if reply.ok {
                    result[file.name] = reply.data ?? Data()
                    continue
                }
                // Optional tones (not shipped on every iOS) never block; a
                // missing required tone is a hard domain error.
                if reply.error == ToneError.domain(.originalMissing), file.optional {
                    continue
                }
                // Fallbacks are tried after the authoritative path fails,
                // mirroring 2.1.6's read order.
                var recovered = false
                for fallback in file.fallbackPaths {
                    let alt = self.bridge.readFile(fallback)
                    if alt.ok {
                        result[file.name] = alt.data ?? Data()
                        recovered = true
                        break
                    }
                }
                if recovered { continue }
                if file.optional { continue }
                throw reply.error
            }
            return result
        }
    }

    public func write(_ payload: [ToneWrite]) async throws {
        try await executor.run {
            for item in payload {
                // The shim writes in place with open(O_WRONLY|O_TRUNC) — no
                // .atomic, no rename — so the granted sandbox extension stays
                // valid. Read-back verification is the use case's job (P2).
                let reply = self.bridge.writeFile(item.path, item.data)
                if !reply.ok { throw reply.error }
            }
        }
    }

    // MARK: - Locking

    public func setLocked(_ path: String, _ locked: Bool) async throws {
        try await executor.run {
            let reply = self.bridge.setFileLocked(path, locked)
            if !reply.ok { throw reply.error }
        }
    }

    public func isLocked(_ path: String) async -> Bool {
        // A read-only status query; executed off the serial chain is safe, but
        // routing it through the executor keeps all shim calls on one queue.
        let reply = try? await executor.run { self.bridge.fileFlags(path) }
        return reply?.locked ?? false
    }

    // MARK: - Internals

    private func readOne(_ path: String) async -> Hotd0gCallResult {
        (try? await executor.run { self.bridge.readFile(path) })
            ?? Hotd0gCallResult(ok: false, stage: "connect", detail: "executor failed")
    }
}

/// Exposed so the wizard (P5) can ask the adapter about its signature state
/// without reaching into the bridge. Kept as data, not a composed sentence.
public extension Hotd0gAdapter {
    var signingSummary: String { bridge.signingInfo().summary }
}
