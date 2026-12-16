//
//  AirliftAdapter.swift
//  ToneAccess
//
//  The Airlift (pairing-file + tunnel) channel, behind the same ToneAccess
//  port as hotd0g. No version gates: the environment snapshot is injected by
//  the wizard's remembered probe, and the adapter only reads it.
//

import Foundation
import ToneCore

/// Airlift adapter. Locking is not a capability of this channel: `setLocked`
/// throws `.lockingUnsupported` and `isLocked` is always false — a capability
/// difference, not a degraded hotd0g path.
public struct AirliftAdapter: ToneAccess {
    public let kind: AccessKind = .airlift
    public let supportsLocking: Bool = false

    private let bridge: any AirliftBridging
    private let environment: AirliftEnvironment
    private let executor: SerialExecutor
    /// Refreshes the native transport's dial candidates (Wi-Fi address,
    /// loopback tunnel host, user override) before every session. In 2.1.6
    /// this ran before each paired-channel call; the 3.0 port must keep doing
    /// it, otherwise the Rust core keeps stale/default hosts after the network
    /// changes and a read fails before the tunnel is even attempted.
    private let prepare: @Sendable () -> Void

    init(
        bridge: any AirliftBridging,
        environment: AirliftEnvironment,
        executor: SerialExecutor = SerialExecutor(),
        prepare: @escaping @Sendable () -> Void = {}
    ) {
        self.bridge = bridge
        self.environment = environment
        self.executor = executor
        self.prepare = prepare
    }

    /// Factory used by the app's composition root. The pairing path and tunnel
    /// state are supplied as LIVE readers, not values captured at launch — so
    /// enabling the tunnel or importing a pairing file is seen on the very
    /// next probe. The live bridge exists only where AirliftFFI is present.
    public static func make(
        pairingPath: @escaping @Sendable () -> String?,
        tunnelActive: @escaping @Sendable () -> Bool,
        prepare: @escaping @Sendable () -> Void = {}
    ) -> AirliftAdapter {
        #if canImport(AirliftFFI)
        AirliftAdapter(
            bridge: LiveAirliftBridge(),
            environment: AirliftEnvironment(pairingPath: pairingPath, tunnelActive: tunnelActive),
            prepare: prepare
        )
        #else
        fatalError("AirliftFFI is only available in the iOS app target")
        #endif
    }

    /// Read-only decision from the remembered environment snapshot. No dial,
    /// no Bonjour, no network call — those belong to the wizard, not here.
    ///
    /// `tunnelActive` is a UI hint for the wizard's Wi-Fi card, NOT a gate here.
    /// The native airlift transport opens its own RPPairing tunnel on demand —
    /// device logs showed a `.tunnelDown` probe rejected while that same
    /// channel then connected and read/wrote the tones successfully. Gating on
    /// the app-layer flag produced "channel unusable" for a working channel.
    /// Real reachability is proven by `read()` at the point of use; probe only
    /// confirms the prerequisite we actually control — a pairing file.
    public func probe() async -> AccessProbe {
        guard let pairing = environment.pairingPath, !pairing.isEmpty else {
            return .needsPairing
        }
        return .ready
    }

    /// Batch read first (one AirTraffic session), then retry individual
    /// failures one file at a time — a missing optional tone must not fail
    /// the others. All native calls run through the shared serial executor.
    public func read(_ files: [ToneFile]) async throws -> [String: Data] {
        guard !files.isEmpty else { return [:] }
        guard case .ready = await probe() else {
            throw ToneError.environment(.needsPairing)
        }
        guard let pairing = environment.pairingPath else {
            throw ToneError.environment(.needsPairing)
        }

        return try await executor.run {
            self.prepare()
            let paths = files.map(\.systemPath)
            let results = await self.bridge.readBatch(paths: paths, pairingPath: pairing)

            var found: [String: Data] = [:]
            if let results {
                for (index, result) in results.enumerated() {
                    guard files.indices.contains(index) else { continue }
                    switch result {
                    case .success(let data):
                        found[files[index].name] = data
                    case .entryFailure, .failure:
                        // Recovered below by an individual read.
                        break
                    }
                }
            }

            for file in files where found[file.name] == nil {
                let candidates = [file.systemPath] + file.fallbackPaths
                var lastError: ToneError?
                for path in candidates {
                    let result = await self.bridge.read(path: path, pairingPath: pairing)
                    switch result {
                    case .success(let data):
                        found[file.name] = data
                        lastError = nil
                        break
                    case .failure(let error):
                        lastError = error
                    case .entryFailure(let reason):
                        lastError = AirliftCallResult.classify(reason: reason)
                    }
                    if found[file.name] != nil { break }
                }
                if found[file.name] == nil, !file.optional, let lastError {
                    throw lastError
                }
            }
            return found
        }
    }

    /// Writes are staged locally by the bridge, then pushed into the fixed
    /// disclosure-tone directory in one AirTraffic operation.
    public func write(_ payload: [ToneWrite]) async throws {
        guard !payload.isEmpty else { return }
        guard let pairing = environment.pairingPath else {
            throw ToneError.environment(.needsPairing)
        }
        try await executor.run {
            self.prepare()
            let files = payload.map { (name: $0.name, data: $0.data) }
            let result = await self.bridge.write(files: files, pairingPath: pairing)
            if case .failure(let error) = result {
                throw error
            }
        }
    }

    public func setLocked(_ path: String, _ locked: Bool) async throws {
        throw CapabilityError.lockingUnsupported
    }

    public func isLocked(_ path: String) async -> Bool { false }
}
