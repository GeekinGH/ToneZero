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

    init(
        bridge: any AirliftBridging,
        environment: AirliftEnvironment,
        executor: SerialExecutor = SerialExecutor()
    ) {
        self.bridge = bridge
        self.environment = environment
        self.executor = executor
    }

    /// Factory used by the app's composition root. The environment is a
    /// snapshot captured by the caller (pairing file path + tunnel state);
    /// the adapter reads it and never dials or scans on the daily path.
    /// The live bridge exists only where AirliftFFI is present.
    public static func make(
        pairingPath: String?,
        tunnelActive: Bool
    ) -> AirliftAdapter {
        #if canImport(AirliftFFI)
        AirliftAdapter(
            bridge: LiveAirliftBridge(),
            environment: AirliftEnvironment(pairingPath: pairingPath, tunnelActive: tunnelActive)
        )
        #else
        fatalError("AirliftFFI is only available in the iOS app target")
        #endif
    }

    /// Read-only decision from the remembered environment snapshot. No dial,
    /// no Bonjour, no network call — those belong to the wizard, not here.
    public func probe() async -> AccessProbe {
        guard let pairing = environment.pairingPath, !pairing.isEmpty else {
            return .needsPairing
        }
        guard environment.tunnelActive else {
            return .tunnelDown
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
