//
//  ChannelDetection.swift
//  ToneUseCases
//
//  The wizard's one-time channel probe. hotd0g's XPC handshake hands back a
//  read-write sandbox extension for the tone directory: if we can reach the
//  directory and read the required tones, the channel is usable. The probe is
//  therefore READ-ONLY — it never writes a tone file, so detection leaves the
//  device byte-for-byte untouched and no "probe silence" spec can leak onto
//  the device. Once the route is remembered, daily operations write using the
//  silence mode the user chose in the wizard; that generation lives in its own
//  use case and is not part of channel detection.
//
//  This case is the ONLY writer of the persisted route. Daily operations read
//  it through AccessSnapshot and never re-probe or auto-switch.
//

import Foundation
import ToneCore

/// Outcome of the wizard probe. The UI maps `route` + `needsAirliftSetup` to
/// the next step; it never composes the decision itself.
public struct DetectionResult: Sendable, Equatable {
    public let route: AccessRoute
    /// True when hotd0g failed but Airlift can work on this OS — the wizard
    /// should show the pairing/tunnel setup step.
    public let needsAirliftSetup: Bool
    /// Structured reason for hotd0g's failure, for diagnostics only.
    public let failureCode: String?

    public init(route: AccessRoute, needsAirliftSetup: Bool = false, failureCode: String? = nil) {
        self.route = route
        self.needsAirliftSetup = needsAirliftSetup
        self.failureCode = failureCode
    }
}

public struct ChannelDetection: Sendable {

    public init() {}

    /// Checks whether hotd0g can reach the tone directory, read-only. The
    /// XPC handshake already yields a read-write extension, so reaching and
    /// reading the required tones is proof the channel is usable; writing a
    /// probe silence would only risk leaving a stray spec on the device.
    /// The chosen silence mode is applied later by ApplySilence, not here.
    public func detectHotd0g(
        files: [ToneFile],
        hotd0g: any ToneAccess,
        os: OSVersionSnapshot,
        availability: AirliftAvailabilityChecking,
        routeStore: RouteStoring,
        diagnostics: DiagnosticRecording
    ) async -> DetectionResult {
        // 1. Connectivity/signature gate. A mismatch or unavailable channel
        //    never reaches the read path.
        let probe = await hotd0g.probe()
        guard probe == .ready else {
            let code = detectionProbeCode(probe)
            return finish(
                .init(route: .none, needsAirliftSetup: false, failureCode: code),
                os: os, availability: availability, routeStore: routeStore,
                diagnostics: diagnostics, operation: "detect"
            )
        }

        // 2. Read every required tone. A readable directory with the required
        //    files present means the granted extension covers the tones, so
        //    the channel can also write them when the user applies silence.
        let read: [String: Data]
        do {
            read = try await hotd0g.read(files)
        } catch {
            return finish(
                .init(route: .none, needsAirliftSetup: false, failureCode: "readFailed"),
                os: os, availability: availability, routeStore: routeStore,
                diagnostics: diagnostics, operation: "detect"
            )
        }
        let tones = alignedRead(read, for: files)
        guard allRequiredReadable(tones, for: files) else {
            return finish(
                .init(route: .none, needsAirliftSetup: false, failureCode: "originalMissing"),
                os: os, availability: availability, routeStore: routeStore,
                diagnostics: diagnostics, operation: "detect"
            )
        }

        // 3. Read-through succeeded — remember the route. Nothing was written.
        let result = DetectionResult(route: .hotd0g)
        routeStore.save(.init(route: result.route, lastProbe: .ready))
        diagnostics.record(.init(operation: "detect", detail: "hotd0gReady"))
        return result
    }

    /// After the wizard's Airlift pairing/tunnel setup succeeds, record that
    /// route. Airlift has no signature gate but the setup itself is the proof.
    public func confirmAirlift(
        routeStore: RouteStoring,
        diagnostics: DiagnosticRecording
    ) -> DetectionResult {
        let result = DetectionResult(route: .airlift)
        routeStore.save(.init(route: result.route, lastProbe: .ready))
        diagnostics.record(.init(operation: "detect", detail: "airliftReady"))
        return result
    }

    /// Explicit user action "re-detect channel" from Settings: forget the old
    /// route before re-running the wizard so a prior failure cannot linger.
    public func reset(routeStore: RouteStoring) {
        routeStore.save(.init(route: .none, lastProbe: .unavailable(reason: "redetecting")))
    }

    // MARK: - Helpers

    /// A failed hotd0g probe falls back only where Airlift can actually work.
    /// On a patched OS there is no channel — remember `.none` and say so.
    private func finish(
        _ failed: DetectionResult,
        os: OSVersionSnapshot,
        availability: AirliftAvailabilityChecking,
        routeStore: RouteStoring,
        diagnostics: DiagnosticRecording,
        operation: String
    ) -> DetectionResult {
        let canUseAirlift = availability.isAirliftAvailable(
            major: os.major, minor: os.minor, patch: os.patch, build: os.build
        )
        let result = DetectionResult(
            route: .none,
            needsAirliftSetup: canUseAirlift,
            failureCode: failed.failureCode
        )
        routeStore.save(.init(route: .none, lastProbe: .unavailable(reason: failed.failureCode ?? "failed")))
        diagnostics.record(.init(operation: operation, detail: failed.failureCode ?? "failed"))
        return result
    }

    private func detectionProbeCode(_ probe: AccessProbe) -> String {
        switch probe {
        case .ready: return "probeReady"
        case .unavailable(let reason):
            // Canonical direct-channel failure codes pass through verbatim so
            // the wizard can explain the actual cause. Legacy transport words
            // stay namespaced.
            if Self.canonicalFailureCodes.contains(reason) { return reason }
            return "probeUnavailable:\(reason)"
        case .signatureMismatch: return "signatureMismatch"
        case .needsPairing: return "needsPairing"
        case .tunnelDown: return "tunnelDown"
        }
    }

    static let canonicalFailureCodes: Set<String> = [
        "signatureMismatch", "carrierMissing", "libraryRefused",
        "serviceUnavailable", "serviceStuck", "originalMissing",
        "readFailed", "grantDenied"
    ]
}
