//
//  SelectChannel.swift
//  ToneUseCases
//
//  Manual channel choice for testing and recovery. Unlike the wizard's full
//  business probe, this case is deliberately NON-DESTRUCTIVE: it probes the
//  chosen adapter and performs one read of the disclosure tones, then remembers
//  the route only when at least the required tones can actually be read.
//  No silence is written, so switching channels never changes the tone state.
//
//  A failed selection leaves the previously remembered route untouched — a
//  bad test must not take down a channel that already works.
//

import Foundation
import ToneAccess
import ToneCore

public struct ChannelSelectionResult: Sendable, Equatable {
    public enum Outcome: String, Sendable, Equatable {
        case selected
        case probeFailed
        case readFailed
        case unreadable
    }

    public let route: AccessRoute
    public let outcome: Outcome
    /// How many required tone files were read with bytes.
    public let filesRead: Int
    public let failureCode: String?

    public init(
        route: AccessRoute,
        outcome: Outcome,
        filesRead: Int = 0,
        failureCode: String? = nil
    ) {
        self.route = route
        self.outcome = outcome
        self.filesRead = filesRead
        self.failureCode = failureCode
    }
}

public struct SelectChannel: Sendable {

    public init() {}

    /// Selects a channel after confirming it can reach the device.
    ///
    /// - Parameters:
    ///   - route: the channel the user chose. `.none` is rejected.
    ///   - coordinator: supplies the adapter for the chosen route.
    ///   - files: the tones to read as the capability test.
    ///   - routeStore: the persisted route, written only on success.
    public func run(
        route: AccessRoute,
        coordinator: ChannelCoordinator,
        files: [ToneFile],
        routeStore: RouteStoring,
        diagnostics: DiagnosticRecording
    ) async -> ChannelSelectionResult {
        guard route != .none else {
            return ChannelSelectionResult(
                route: route, outcome: .probeFailed, failureCode: "invalidRoute"
            )
        }
        guard let access = try? coordinator.access(for: route) else {
            diagnostics.record(.init(operation: "select", detail: "channelUnavailable"))
            return ChannelSelectionResult(
                route: route, outcome: .probeFailed, failureCode: "channelUnavailable"
            )
        }

        let probe = await access.probe()
        guard probe == .ready else {
            let code = selectionProbeCode(probe)
            diagnostics.record(.init(operation: "select", detail: code))
            return ChannelSelectionResult(
                route: route, outcome: .probeFailed, failureCode: code
            )
        }

        let read: [String: Data]
        do {
            read = try await access.read(files)
        } catch {
            // Keep the concrete cause instead of collapsing everything into
            // "readFailed": the switch UI and the log both need to tell a
            // missing pairing file / tunnel from a locked file or a patched OS.
            let code = readFailureCode(error)
            diagnostics.record(.init(operation: "select", detail: "readFailed:\(code)"))
            return ChannelSelectionResult(
                route: route, outcome: .readFailed, failureCode: code
            )
        }
        let aligned = alignedRead(read, for: files)
        let required = zip(files, aligned).filter { !$0.0.optional }
        let readable = required.filter { $0.1 != nil }.count
        guard readable == required.count else {
            diagnostics.record(.init(operation: "select", detail: "unreadable"))
            return ChannelSelectionResult(
                route: route, outcome: .unreadable, filesRead: readable,
                failureCode: "unreadable"
            )
        }

        routeStore.save(.init(route: route, lastProbe: .ready))
        diagnostics.record(.init(operation: "select", detail: "\(route.rawValue)Ready"))
        return ChannelSelectionResult(route: route, outcome: .selected, filesRead: readable)
    }

    private func selectionProbeCode(_ probe: AccessProbe) -> String {
        switch probe {
        case .ready: return "probeReady"
        case .unavailable(let reason):
            if Self.canonicalFailureCodes.contains(reason) { return reason }
            return "probeUnavailable:\(reason)"
        case .signatureMismatch: return "signatureMismatch"
        case .needsPairing: return "needsPairing"
        case .tunnelDown: return "tunnelDown"
        }
    }

    /// Projects a read failure onto the same canonical vocabulary the probe
    /// uses, so the UI can offer the right next step (pairing setup, loopback
    /// settings, unlock) and the log records the real cause.
    private func readFailureCode(_ error: Error) -> String {
        guard let tone = error as? ToneError else { return "readFailed" }
        switch tone {
        case .transport(.tunnelDown), .transport(.reconnectFailed):
            return "tunnelDown"
        case .transport(.xpcInterrupted):
            return "readFailed"
        case .environment(.needsPairing):
            return "needsPairing"
        case .environment(.channelPatched):
            return "channelPatched"
        case .environment(.unrecognizedResponse):
            return "unrecognizedResponse"
        case .environment(.signatureMismatch):
            return "signatureMismatch"
        case .environment(.unsupportedOS):
            return "unsupportedOS"
        case .environment(.lockingUnsupported):
            return "readFailed"
        case .domain(.fileLocked):
            return "fileLocked"
        case .domain(.originalMissing):
            return "originalMissing"
        case .domain(.routeUnavailable):
            return "routeUnavailable"
        case .domain:
            return "readFailed"
        }
    }

    static let canonicalFailureCodes: Set<String> = [
        "signatureMismatch", "carrierMissing", "libraryRefused",
        "serviceUnavailable", "serviceStuck", "originalMissing",
        "readFailed", "grantDenied"
    ]
}
