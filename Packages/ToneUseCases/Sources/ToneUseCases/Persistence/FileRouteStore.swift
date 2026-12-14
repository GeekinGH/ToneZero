//
//  FileRouteStore.swift
//  ToneUseCases
//
//  Production `RouteStoring`: the wizard writes the remembered route once,
//  every later run reads it back. This is the missing piece that makes
//  "detect once, then follow the remembered route" actually persist across
//  launches — before this, only the in-memory test store existed.
//
//  The directory is injected (Application Support in the App, a temporary
//  directory in tests) so this is pure Foundation and fully testable on a Mac.
//  The domain enums carry a small Codable conformance at their source; this
//  file only defines the on-disk DTO shape.
//

import Foundation
import ToneCore

public final class FileRouteStore: RouteStoring, @unchecked Sendable {
    private let fileURL: URL
    private let lock = NSLock()

    /// The directory is injected so tests use a temporary directory and never
    /// touch the app's real Application Support.
    public init(directory: URL, fileName: String = "AccessRoute.json") {
        self.fileURL = directory.appending(path: fileName)
    }

    public func load() -> AccessSnapshot {
        lock.lock()
        defer { lock.unlock() }
        // Fast path for first launch: an explicit "unset" snapshot, identical
        // to InMemoryRouteStore's initial value.
        let unset = AccessSnapshot(
            route: .none,
            lastProbe: .unavailable(reason: "unset")
        )
        guard let data = try? Data(contentsOf: fileURL) else { return unset }
        guard let dto = try? JSONDecoder().decode(DTO.self, from: data) else { return unset }
        return AccessSnapshot(route: dto.route, lastProbe: dto.probe)
    }

    public func save(_ snapshot: AccessSnapshot) {
        lock.lock()
        defer { lock.unlock() }
        let dto = DTO(route: snapshot.route, probe: snapshot.lastProbe)
        guard let data = try? JSONEncoder().encode(dto) else { return }
        // Atomic write: a crash mid-write must not leave a truncated route
        // file that reads back as "unset" and silently sends the user to the
        // wizard on every launch.
        try? data.write(to: fileURL, options: [.atomic])
    }

    // MARK: - Codable DTO

    private struct DTO: Codable {
        var route: AccessRoute
        var probe: AccessProbe
    }
}
