//
//  ChannelDetection.swift
//  ToneUseCases
//
//  The wizard's one-time channel probe. Unlike a connectivity check, this
//  runs the WHOLE business on hotd0g: read originals → generate matching
//  silence → write → read back + waveform verify. Only a verified round trip
//  earns route = .hotd0g. On failure the originals are written back first,
//  then the wizard is told whether Airlift is an option on this OS.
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

    /// Runs the full hotd0g business once. On any failure the originals are
    /// restored before returning, so a failed probe never leaves the device
    /// half-silenced.
    public func detectHotd0g(
        files: [ToneFile],
        hotd0g: any ToneAccess,
        services: SilenceServicing,
        settings: SettingsSnapshot,
        os: OSVersionSnapshot,
        availability: AirliftAvailabilityChecking,
        routeStore: RouteStoring,
        diagnostics: DiagnosticRecording
    ) async -> DetectionResult {
        // 1. Connectivity/signature gate. A mismatch or unavailable channel
        //    never reaches the write path.
        let probe = await hotd0g.probe()
        guard probe == .ready else {
            let code = detectionProbeCode(probe)
            return finish(
                .init(route: .none, needsAirliftSetup: false, failureCode: code),
                os: os, availability: availability, routeStore: routeStore,
                diagnostics: diagnostics, operation: "detect"
            )
        }

        // 2. Read every required original. Generation needs a real format
        //    template — a silent file in the wrong spec can disable recording.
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
        let originals = alignedRead(read, for: files)
        guard allRequiredReadable(originals, for: files) else {
            return finish(
                .init(route: .none, needsAirliftSetup: false, failureCode: "originalMissing"),
                os: os, availability: availability, routeStore: routeStore,
                diagnostics: diagnostics, operation: "detect"
            )
        }
        guard let silence = rebuild(from: originals, files: files, services: services) else {
            return finish(
                .init(route: .none, needsAirliftSetup: false, failureCode: "generationFailed"),
                os: os, availability: availability, routeStore: routeStore,
                diagnostics: diagnostics, operation: "detect"
            )
        }

        // 3. Write the generated silence, then require a waveform-confirmed
        //    read-back. This is the actual capability test.
        let payload = writePayload(silence, for: files)
        let transaction = LockAwareWrite()
        var verified = false
        do {
            let report = try await transaction.run(
                payload,
                purpose: .apply,
                settings: settings,
                access: hotd0g,
                verify: { [files, silence, services, hotd0g] in
                    guard let readBack = try? await hotd0g.read(files) else { return false }
                    return verifiedSilence(readBack, for: files, expected: silence, using: services)
                }
            )
            verified = report.verified
        } catch {
            await rollback(originals, files: files, access: hotd0g)
            return finish(
                .init(route: .none, needsAirliftSetup: false, failureCode: "writeFailed"),
                os: os, availability: availability, routeStore: routeStore,
                diagnostics: diagnostics, operation: "detect"
            )
        }

        guard verified else {
            // Read-back disagreed: restore originals so the probe leaves no
            // trace, then treat hotd0g as unavailable.
            await rollback(originals, files: files, access: hotd0g)
            return finish(
                .init(route: .none, needsAirliftSetup: false, failureCode: "verifyFailed"),
                os: os, availability: availability, routeStore: routeStore,
                diagnostics: diagnostics, operation: "detect"
            )
        }

        // 4. Full business passed — remember the route. No further probe on
        //    any later operation.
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

    /// Writes back the bytes read before the probe. Uses `.restore` purpose so
    /// no lock is applied — the device must be left exactly as found.
    private func rollback(
        _ originals: [Data?],
        files: [ToneFile],
        access: any ToneAccess
    ) async {
        let payload = writePayload(originals, for: files)
        let settings = SettingsSnapshot(
            mode: .original, maximumSeconds: 0, lockEnabled: false,
            osBuild: "", language: ""
        )
        _ = try? await LockAwareWrite().run(
            payload,
            purpose: .restore,
            settings: settings,
            access: access,
            verify: { false }
        )
    }

    private func rebuild(
        from originals: [Data?],
        files: [ToneFile],
        services: SilenceServicing
    ) -> [Data?]? {
        guard originals.count == files.count else { return nil }
        return zip(files, originals).map { file, data in
            guard let data, !data.isEmpty else { return nil }
            return try? services.generate(
                matching: data,
                pathExtension: file.originalExtension,
                targetDuration: nil
            )
        }
    }

    private func detectionProbeCode(_ probe: AccessProbe) -> String {
        switch probe {
        case .ready: return "probeReady"
        case .unavailable(let reason): return "probeUnavailable:\(reason)"
        case .signatureMismatch: return "signatureMismatch"
        case .needsPairing: return "needsPairing"
        case .tunnelDown: return "tunnelDown"
        }
    }
}

/// Waveform re-check after a probe write: byte equality or an actually-silent
/// re-encode both count as verified. Pure helper shared by the case.
private func verifiedSilence(
  _ readBack: [String: Data],
  for files: [ToneFile],
  expected: [Data?],
  using services: SilenceServicing
) -> Bool {
    let actual = alignedRead(readBack, for: files)
    return zip(files, expected).enumerated().allSatisfy { index, pair in
        let (file, wanted) = pair
        guard let wanted else { return true }
        guard let got = actual.indices.contains(index) ? actual[index] : nil else { return false }
        return got == wanted || services.isSilent(got, pathExtension: file.originalExtension)
    }
}
