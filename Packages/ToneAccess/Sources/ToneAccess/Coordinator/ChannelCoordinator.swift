//
//  ChannelCoordinator.swift
//  ToneAccess
//
//  Holds the remembered route and hands out the matching adapter. It never
//  probes on a normal operation and never changes the route on failure — only
//  the wizard (via ChannelDetection, P5) may write a new one.
//

import Foundation
import ToneCore

/// Pure value describing the running OS. Injected so the coordinator is
/// testable on a Mac and so no domain or platform file imports UIKit.
public struct OSVersion: Sendable, Equatable {
    public let major: Int
    public let minor: Int
    public let patch: Int
    /// e.g. "24B5089g". The build, not the version number, separates the
    /// 27.2 builds where AirTraffic still works from the ones where it does not.
    public let build: String?

    public init(major: Int, minor: Int, patch: Int, build: String?) {
        self.major = major
        self.minor = minor
        self.patch = patch
        self.build = build
    }
}

public final class ChannelCoordinator: Sendable {
    /// Builds where the AirTraffic escape still works in 27.2. Beta 3
    /// (24B5099f), RC (24B115), final (24B119) and 27.2.1 (24B156) all report
    /// the same 27.2.0 version number, so only the build distinguishes them.
    private static let working27_2Builds: Set<String> = ["24B5084k", "24B5089g"]

    private let adapters: [AccessKind: any ToneAccess]
    private let executor: SerialExecutor

    public init(
        adapters: [AccessKind: any ToneAccess],
        executor: SerialExecutor = SerialExecutor()
    ) {
        self.adapters = adapters
        self.executor = executor
    }

    /// The Airlift window. 18.0 has no native call recording (introduced in
    /// 18.1), so it is excluded; 27.2 beta 3 and later are closed.
    public func airliftIsAvailable(on version: OSVersion) -> Bool {
        if version.major < 18 { return false }
        if version.major == 18, version.minor < 1 { return false }
        if version.major < 27 { return true }
        if version.major > 27 { return false }
        if version.minor < 2 { return true }
        if version.minor == 2,
           let build = version.build,
           Self.working27_2Builds.contains(build) {
            return true
        }
        return false
    }

    /// Returns the adapter for a route. A remembered `.none` is a hard stop —
    /// the caller must send the user back to the wizard, not try another route.
    public func access(for route: AccessRoute) throws -> any ToneAccess {
        switch route {
        case .none:
            throw ToneError.domain(.routeUnavailable)
        case .hotd0g:
            guard let adapter = adapters[.hotd0g] else {
                throw ToneError.environment(.channelPatched)
            }
            return adapter
        case .airlift:
            guard let adapter = adapters[.airlift] else {
                throw ToneError.environment(.channelPatched)
            }
            return adapter
        }
    }

    public func runSerialized<T: Sendable>(
        _ body: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try await executor.run(body)
    }
}
