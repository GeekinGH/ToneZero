//
//  HomePresentation.swift
//  ToneUseCases
//
//  The home screen's state layer: it translates use-case results and the
//  remembered route into display values. It does not read the device, does not
//  probe a channel, and does not compose localized sentences — the App maps
//  `reasonCode` / `routeBadge` to strings in Localizable.strings. Keeping this
//  a pure function makes the whole state layer testable on a Mac, which is the
//  point of P7: "the state layer only translates use-case results".
//

import Foundation
import ToneCore

// MARK: - Route badge (from the remembered route, never a live probe)

/// Which channel the wizard remembered. The badge reflects persisted state;
/// showing a live "connected" indicator here would be a probe the design
/// explicitly forbids on the daily path.
public enum RouteBadge: String, Sendable, Equatable {
    case direct // hotd0g: writes the system tones in place
    case paired // Airlift: pairing file + loopback tunnel
    case none   // no usable route — guide to the wizard
}

// MARK: - Tone state summary

/// A locale-free summary of what the status journal knows. The App maps its
/// richer `ToneZeroDisplayState` to these cases with no logic of its own.
public enum ToneStateKind: String, Sendable, Equatable {
    case untouched
    case silencedVerified
    case silencedUnverified
    case silencedAfterRestart
    case silencedLegacy
    case original
    case lost
}

// MARK: - Failure presentation

/// A structured failure reason plus whether the failure is one the user can
/// act on by re-running channel detection. Reasons that are not channel
/// faults (e.g. "alreadySilent") never offer a re-detect button.
public struct FailurePresentation: Sendable, Equatable {
    /// Machine-readable reason, e.g. "routeUnavailable", "signatureMismatch".
    /// The App maps this to a localized string.
    public let reasonCode: String
    /// Whether to show the "re-detect channel" affordance for this failure.
    public let offersRedetect: Bool

    public init(reasonCode: String, offersRedetect: Bool) {
        self.reasonCode = reasonCode
        self.offersRedetect = offersRedetect
    }
}

// MARK: - The home presentation model

/// Everything the home view needs, already reduced to display values.
public struct HomePresentation: Sendable, Equatable {
    public let routeBadge: RouteBadge
    /// True when no usable route is remembered — the view shows the wizard
    /// entry instead of device actions.
    public let showsSetupGuide: Bool
    public let toneState: ToneStateKind
    public let canSilence: Bool
    public let canRestore: Bool
    public let canCheck: Bool
    /// The remembered channel supports file locking. Airlift returns false —
    /// a capability difference, not a defect; the view hides the lock control.
    public let lockingAvailable: Bool
    public let failure: FailurePresentation?

    public init(
        routeBadge: RouteBadge,
        showsSetupGuide: Bool,
        toneState: ToneStateKind,
        canSilence: Bool,
        canRestore: Bool,
        canCheck: Bool,
        lockingAvailable: Bool,
        failure: FailurePresentation?
    ) {
        self.routeBadge = routeBadge
        self.showsSetupGuide = showsSetupGuide
        self.toneState = toneState
        self.canSilence = canSilence
        self.canRestore = canRestore
        self.canCheck = canCheck
        self.lockingAvailable = lockingAvailable
        self.failure = failure
    }
}

// MARK: - Presenter

public enum HomePresenter {
    /// Failure codes that are channel faults and can be retried by re-running
    /// the wizard's detection. Everything else is a domain outcome (already
    /// silent, no backup, generation failed) and must not offer re-detection.
    private static let redetectableCodes: Set<String> = [
        "routeUnavailable",
        "probeUnavailable",
        "signatureMismatch",
        "needsPairing",
        "tunnelDown",
        "signatureMismatch:",
    ]

    /// Reduces the inputs to a single display model.
    ///
    /// - Parameters:
    ///   - snapshot: the wizard-persisted route. Read only; never probed here.
    ///   - toneState: the status journal's conclusion, translated by the App.
    ///   - lastResult: the most recent use-case result, if any. A `.failed`
    ///     result produces a structured reason; anything else clears it.
    ///   - routeBlocked: whether the remembered route is blocked by the OS —
    ///     for example a paired route on a release where Apple closed
    ///     AirTraffic. It only affects that remembered route; the direct
    ///     route is never blocked by an OS version.
    ///   - lockSupported: whether the remembered channel advertises locking.
    public static func present(
        snapshot: AccessSnapshot,
        toneState: ToneStateKind,
        lastResult: UseCaseResult?,
        routeBlocked: Bool,
        lockSupported: Bool
    ) -> HomePresentation {
        let badge = routeBadge(for: snapshot.route)
        let usable = snapshot.isUsable && !routeBlocked
        let showsGuide = snapshot.route == .none

        var failure: FailurePresentation?
        if let result = lastResult, result.state == .failed {
            let code = result.code
            // A probe/route failure prefix still counts as channel-related.
            let redetectable = redetectableCodes.contains(code)
                || code.hasPrefix("probeUnavailable:")
            failure = FailurePresentation(reasonCode: code, offersRedetect: redetectable)
        }

        return HomePresentation(
            routeBadge: badge,
            showsSetupGuide: showsGuide,
            toneState: toneState,
            // Silence/restore/check all touch the device: require a usable
            // remembered route and an unblocked OS. Re-detection is offered
            // from the failure card, not by silently switching routes here.
            canSilence: usable,
            canRestore: usable,
            canCheck: usable,
            // Locking is only meaningful on the direct channel, and only if
            // that channel advertises the capability. Airlift -> always false.
            lockingAvailable: usable && snapshot.route == .hotd0g && lockSupported,
            failure: failure
        )
    }

    private static func routeBadge(for route: AccessRoute) -> RouteBadge {
        switch route {
        case .hotd0g: return .direct
        case .airlift: return .paired
        case .none: return .none
        }
    }
}
