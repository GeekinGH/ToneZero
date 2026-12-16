//
//  ToneError.swift
//  ToneCore
//
//  Three-way error model. Adapters produce structured causes; the UI layer
//  localizes them. No layer concatenates user-facing sentences in the domain.
//

import Foundation

public enum ToneError: Error, Sendable, Equatable {
    /// A channel's transport failed: XPC interruption (hotd0g) or a tunnel
    /// failure (Airlift). The coordinator may reconnect once.
    case transport(TransportReason)
    /// A device-operation invariant was violated. Never retried blindly.
    case domain(DomainReason)
    /// The environment cannot support the operation: signing, a patched
    /// exploit, missing pairing, or a channel that cannot lock.
    case environment(EnvironmentReason)

    public enum TransportReason: String, Sendable, Equatable {
        case xpcInterrupted
        case tunnelDown
        case reconnectFailed
    }

    public enum DomainReason: String, Sendable, Equatable {
        case originalMissing
        case backupIncomplete
        case generationFailed
        case verificationMismatch
        case fileLocked
        case routeUnavailable
    }

    public enum EnvironmentReason: String, Sendable, Equatable {
        case signatureMismatch
        case channelPatched
        case needsPairing
        case lockingUnsupported
        case unsupportedOS
        /// The native layer returned a failure whose text matched none of the
        /// known causes. Kept distinct from `channelPatched` so the log and the
        /// channel test can say "unrecognised reply" instead of a wrong verdict.
        case unrecognizedResponse
    }
}

/// Channel-specific capabilities are expressed as data, not as subclasses:
/// Airlift returns false and `setLocked` throws `.lockingUnsupported`.
public enum CapabilityError: Error, Sendable, Equatable {
    case lockingUnsupported
}
