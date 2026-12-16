import Darwin
import Foundation
import UIKit

/// How well this iOS release fits the **paired (Airlift/AirTraffic) channel**.
///
/// This verdict only describes the paired channel's version window
/// (iOS/iPadOS 18.1 through 27.2 beta 2). The direct (hotd0g) channel is never
/// gated by version: the first-run wizard probes it on this device and lets the
/// actual result decide. `.patched` therefore only blocks a remembered paired
/// route, never the direct channel.
enum SystemSupport: Equatable {
    case supported
    case unverified
    case knownUnsupported
    /// Apple closed the AirTraffic file boundary in iOS 27.2 beta 3. A paired
    /// route on these releases fails cleanly with `pairedChannelClosed`; the
    /// direct channel remains available if its own probe succeeds.
    case patched
}

/// The paired channel's supported window follows the Airlift AirTraffic
/// sandbox escape: iOS/iPadOS 18.1 through 27.2 beta 2. iOS 18.0 has no native
/// call recording — Apple introduced it in 18.1 — so there are no tones to
/// read or write there. Apple closed the escape in 27.2 beta 3 and every
/// release after it.
enum SystemCompatibility {
    /// The 27.2 builds where the paired channel still works — beta 1 and
    /// beta 2. All of them report the same 27.2.0 version number as beta 3,
    /// RC and final, so the build string is the only signal that separates
    /// them. Exact match on purpose: beta 3 (24B5099f), beta 4 (24B5110a),
    /// RC (24B115), final (24B119) and 27.2.1 (24B156) are outside the window.
    private static let working27_2Builds: Set<String> = ["24B5084k", "24B5089g"]

    /// Paired-channel support for the running OS. Never consulted to block
    /// the direct channel.
    static var support: SystemSupport {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        // Native call recording — and therefore the disclosure tones — first
        // shipped in 18.1 (2024-10-28). There is nothing to act on in 18.0.
        if version.majorVersion < 18 { return .knownUnsupported }
        if version.majorVersion == 18, version.minorVersion < 1 { return .knownUnsupported }
        if version.majorVersion > 27 { return .patched }
        if version.majorVersion == 27, version.minorVersion >= 2 {
            if version.minorVersion == 2, let build = currentBuild, working27_2Builds.contains(build) {
                return .supported
            }
            return .patched
        }
        return .supported
    }

    /// Whether the paired channel can work on this iOS release. The direct
    /// channel does not consult this value; it is decided by a live probe.
    static var airliftAvailable: Bool { support == .supported }

    /// On-device pairing (Settings › Developer Mode › Pair with ToneZero) is
    /// only offered on iOS 27 and later. Below that the pairing file has to be
    /// generated on a computer (iloader or idevice_pair) and imported.
    static var supportsOnDevicePairing: Bool {
        ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27
    }

    /// The OS build string, e.g. "24B119" or "24B5089g". Releases inside one
    /// major.minor are indistinguishable by version number — 27.2 beta 1/2
    /// work and beta 3 does not — so the build both drives `support` and is
    /// the field a bug report needs.
    static var currentBuild: String? {
        var size = 0
        guard sysctlbyname("kern.osversion", nil, &size, nil, 0) == 0, size > 0 else {
            return nil
        }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.osversion", &buffer, &size, nil, 0) == 0 else {
            return nil
        }
        let build = String(cString: buffer).trimmingCharacters(in: .whitespacesAndNewlines)
        return build.isEmpty ? nil : build
    }

    /// e.g. "iOS 27.2 (24B119)". Used in the warning card, Settings and the log.
    /// The build is part of it because it is the only way to tell two releases
    /// of the same version apart.
    static var currentVersionDescription: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let platform = UIDevice.current.userInterfaceIdiom == .pad ? "iPadOS" : "iOS"
        let number = "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
        guard let build = currentBuild else { return "\(platform) \(number)" }
        return "\(platform) \(number) (\(build))"
    }

    static var supportedRangeDescription: String {
        String(localized: "iOS/iPadOS 18.1–27.2 beta 2")
    }

    /// Short status line shown in Settings under the "Paired channel" row,
    /// so the value never repeats the row title.
    static var supportDescription: String {
        switch support {
        case .supported:
            return String(localized: "In range — supported")
        case .unverified:
            return String(localized: "Not verified on this release.")
        case .knownUnsupported:
            return String(localized: "Outside its range (iOS/iPadOS 18.1–27.2 beta 2).")
        case .patched:
            return String(localized: "Apple closed AirTraffic in iOS 27.2 beta 3 — use the direct channel.")
        }
    }
}

/// Which channel this build belongs to.
///
/// A local test build carries a `ToneZeroBetaLabel` entry in its Info.plist that
/// no release build has: `scripts/local-build-check.sh --beta "beta 4"` adds it
/// after the archive. That way one line of source identifies every beta — the
/// label is part of the binary, so it can also be read on the phone where the
/// build script's output is not visible — and a release cannot accidentally
/// ship the word "beta" because nothing in the project sets the key.
enum BuildChannel {

    /// `nil` for a release build.
    static var betaLabel: String? {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: "ToneZeroBetaLabel") as? String
        else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static var shortVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    }

    /// A beta is identified either by the label entry or by a pre-release
    /// marketing version such as `3.0.0-beta.49`. The latter is what makes a
    /// release `3.0.0` compare newer than every beta of it in a side-load
    /// source, so the release is offered as an install instead of "Open".
    static var isBeta: Bool { betaLabel != nil || shortVersion.contains("-beta") }

    /// For the log: `release`, or the beta label itself.
    static var name: String { betaLabel ?? (isBeta ? "beta" : "release") }

    /// `2.1.5 (41)`, or `2.1.5 (41) · beta 4` on a test build. Read from the
    /// bundle rather than hard-coded, so it moves with the build settings.
    static var displayVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? ""
        let build = info?["CFBundleVersion"] as? String ?? ""
        let base: String
        if version.isEmpty && build.isEmpty {
            base = "?"
        } else if version.isEmpty {
            base = build
        } else if build.isEmpty {
            base = version
        } else {
            base = "\(version) (\(build))"
        }
        // The marketing version already carries `-beta.<build>` on a beta
        // build; only append a label when it adds information.
        guard let betaLabel, !version.contains("-beta") else { return base }
        return "\(base) · \(betaLabel)"
    }

    /// One token for a log line: `2.1.5 (41) release`, `2.1.5 (41) beta 4`.
    static var logLabel: String { "\(displayVersion) \(name)" }
}
