//
//  ToneAccess.swift
//  ToneCore
//
//  The port between the domain and the two device-access adapters.
//  Domain layer: pure Swift, no SwiftUI / UIKit / XPC / network.
//

import Foundation

/// One on-device call-recording disclosure tone.
///
/// Mirrors the fields the 2.1.6 service actually uses, so the migrated use
/// cases do not have to invent paths. `systemPath` is the authoritative
/// location; `fallbackPaths` is only tried after it fails.
public struct ToneFile: Sendable, Equatable, Hashable {
    public let name: String
    public let systemPath: String
    public let backupName: String
    public let resourceName: String
    public let resourceExtension: String
    /// Not shipped on every iOS release; a missing optional tone never blocks.
    public let optional: Bool
    public var fallbackPaths: [String]

    public init(
        name: String,
        systemPath: String,
        backupName: String,
        resourceName: String,
        resourceExtension: String,
        optional: Bool,
        fallbackPaths: [String] = []
    ) {
        self.name = name
        self.systemPath = systemPath
        self.backupName = backupName
        self.resourceName = resourceName
        self.resourceExtension = resourceExtension
        self.optional = optional
        self.fallbackPaths = fallbackPaths
    }

    /// The original file's own extension, used as a container hint when
    /// generating a matching silent tone from the on-device original.
    public var originalExtension: String {
        (name as NSString).pathExtension
    }
}

/// One write instruction. The payload is generated once and shared by both
/// channels, so switching routes never changes the bytes.
public struct ToneWrite: Sendable, Equatable {
    public let name: String
    public let path: String
    public let data: Data
    public let backupBeforeOverwrite: Bool

    public init(name: String, path: String, data: Data, backupBeforeOverwrite: Bool) {
        self.name = name
        self.path = path
        self.data = data
        self.backupBeforeOverwrite = backupBeforeOverwrite
    }
}

public enum AccessKind: String, Sendable, Equatable, Hashable {
    case hotd0g
    case airlift
}

/// A remembered route. Persisted by the wizard once; read on every later run.
/// `.none` means no usable channel was detected and the user must re-run the
/// wizard.
public enum AccessRoute: String, Codable, Sendable, Equatable {
    case hotd0g
    case airlift
    case none
}

/// Structured probe result — the UI localizes these, adapters never compose
/// sentences. Codable is derived via `ProbeWire` so persistence needs no
/// hand-written mapping in the storage layer.
public enum AccessProbe: Sendable, Equatable {
    case ready
    case unavailable(reason: String)
    case signatureMismatch
    case needsPairing
    case tunnelDown
}

extension AccessProbe: Codable {
    private enum Kind: String, Codable {
        case ready, unavailable, signatureMismatch, needsPairing, tunnelDown
    }
    private struct Wire: Codable {
        var kind: Kind
        var reason: String?
    }
    public init(from decoder: Decoder) throws {
        let wire = try Wire(from: decoder)
        switch wire.kind {
        case .ready: self = .ready
        case .unavailable: self = .unavailable(reason: wire.reason ?? "")
        case .signatureMismatch: self = .signatureMismatch
        case .needsPairing: self = .needsPairing
        case .tunnelDown: self = .tunnelDown
        }
    }
    public func encode(to encoder: Encoder) throws {
        let wire: Wire
        switch self {
        case .ready: wire = .init(kind: .ready)
        case .unavailable(let reason): wire = .init(kind: .unavailable, reason: reason)
        case .signatureMismatch: wire = .init(kind: .signatureMismatch)
        case .needsPairing: wire = .init(kind: .needsPairing)
        case .tunnelDown: wire = .init(kind: .tunnelDown)
        }
        try wire.encode(to: encoder)
    }
}

/// The single port every channel implements. Business code must not branch on
/// `.hotd0g` / `.airlift`; it uses `probe`, `supportsLocking` and `kind` only.
public protocol ToneAccess: Sendable {
    var kind: AccessKind { get }
    var supportsLocking: Bool { get }
    func probe() async -> AccessProbe
    func read(_ files: [ToneFile]) async throws -> [String: Data]
    func write(_ payload: [ToneWrite]) async throws
    func setLocked(_ path: String, _ locked: Bool) async throws
    func isLocked(_ path: String) async -> Bool
}
