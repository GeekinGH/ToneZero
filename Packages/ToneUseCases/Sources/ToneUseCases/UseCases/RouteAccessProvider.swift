//
//  RouteAccessProvider.swift
//  ToneUseCases
//
//  The daily-path binding between the remembered route and the adapter. It
//  reads the persisted snapshot and asks the coordinator for that adapter —
//  no probe, no alternate-route attempt, no route change on failure. Only the
//  wizard's ChannelDetection writes the snapshot.
//

import Foundation
import ToneCore
import ToneAccess

/// Default `AccessProviding`. Composition root constructs this with the app's
/// UserDefaults-backed RouteStoring and the ChannelCoordinator holding both
/// adapters. Tests inject in-memory versions.
public struct RouteAccessProvider: AccessProviding {

    private let routes: RouteStoring
    private let coordinator: ChannelCoordinator

    public init(routes: RouteStoring, coordinator: ChannelCoordinator) {
        self.routes = routes
        self.coordinator = coordinator
    }

    public func snapshot() -> AccessSnapshot {
        routes.load()
    }

    /// Returns the adapter for the remembered route. `.none` and a mismatch
    /// are hard stops — the caller sends the user back to the wizard instead
    /// of quietly trying the other channel.
    public func access(for route: AccessRoute) throws -> any ToneAccess {
        let remembered = routes.load()
        guard remembered.route != .none,
              remembered.lastProbe == .ready,
              route == remembered.route else {
            throw ToneError.domain(.routeUnavailable)
        }
        return try coordinator.access(for: route)
    }
}

/// In-memory RouteStoring for tests and previews. Production uses a
/// UserDefaults-backed implementation in the composition root.
public final class InMemoryRouteStore: RouteStoring, @unchecked Sendable {
    private var value: AccessSnapshot
    private(set) var saveCount = 0

    public init(initial: AccessSnapshot = .init(route: .none, lastProbe: .unavailable(reason: "unset"))) {
        self.value = initial
    }

    public func load() -> AccessSnapshot { value }

    public func save(_ snapshot: AccessSnapshot) {
        value = snapshot
        saveCount += 1
    }
}

/// Default Airlift availability rule, forwarding to the coordinator so there
/// is exactly one source of truth for the version/build window.
public struct DefaultAirliftAvailability: AirliftAvailabilityChecking {
    private let coordinator: ChannelCoordinator

    public init(coordinator: ChannelCoordinator) {
        self.coordinator = coordinator
    }

    public func isAirliftAvailable(major: Int, minor: Int, patch: Int, build: String?) -> Bool {
        coordinator.airliftIsAvailable(
            on: OSVersion(major: major, minor: minor, patch: patch, build: build)
        )
    }
}
