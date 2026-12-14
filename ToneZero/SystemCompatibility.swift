import Darwin
import Foundation
import UIKit

/// How well this iOS release has been verified against the AirTraffic sandbox
/// escape ToneZero relies on.
///
/// A verdict is normally advisory: a release we have not tested may still
/// expose the tone files, and only an actual read settles it. `.patched` is the
/// one exception — see its own note.
enum SystemSupport: Equatable {
    case supported
    case unverified
    case knownUnsupported
    /// Apple closed the AirTraffic file boundary in iOS 27.2. Writes that
    /// resolve outside Media are silently skipped, symlink staging is rejected,
    /// and a new symlink cannot be created through AFC either. Nothing can be
    /// written back — including the restore step of a read — so this is the one
    /// verdict that refuses an operation instead of warning about it.
    case patched
}

/// Supported system range follows the airlift AirTraffic sandbox escape:
/// iOS/iPadOS 18.1 through 27.2 beta 2. iOS 18.0 has no native call
/// recording — Apple introduced it in 18.1 — so there are no tones to
/// read or write there. Apple closed the escape in 27.2 beta 3 and every
/// release after it.
enum SystemCompatibility {
    /// The 27.2 builds where the escape still works — beta 1 and beta 2, the
    /// range the upstream compatibility tables call "27.2 B2". All of them
    /// report the same 27.2.0 version number as beta 3, RC and final, so the
    /// build string is the only signal that separates them. Exact match on
    /// purpose: beta 3 (24B5099f), beta 4 (24B5110a), RC (24B115), final
    /// (24B119) and 27.2.1 (24B156) stay blocked.
    private static let working27_2Builds: Set<String> = ["24B5084k", "24B5089g"]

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

    /// Boolean convenience for callers that only need a quick answer. No
    /// operation is refused on the strength of this value — `blocksOperations`
    /// is the one that refuses.
    static var isSupported: Bool { support == .supported }

    /// Whether every device operation has to be refused. The version number
    /// alone cannot answer this: 27.2 beta 1/2 (open) and beta 3 / final /
    /// 27.2.1 (closed) all report 27.2.0 to `ProcessInfo`, so `support`
    /// compares the build as well.
    static var blocksOperations: Bool { support == .patched }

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

    /// Short status line shown in Settings next to the current version.
    static var supportDescription: String {
        switch support {
        case .supported:
            return String(localized: "Verified range — supported.")
        case .unverified:
            return String(localized: "Not yet verified — you can still try; the actual read decides.")
        case .knownUnsupported:
            return String(localized: "Outside the supported range — unlikely to work, but you can still try.")
        case .patched:
            return String(localized: "Apple closed this channel in iOS 27.2, so the tone files cannot be read or written here.")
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

    static var isBeta: Bool { betaLabel != nil }

    /// For the log: `release`, or the beta label itself.
    static var name: String { betaLabel ?? "release" }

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
        guard let betaLabel else { return base }
        return "\(base) · \(betaLabel)"
    }

    /// One token for a log line: `2.1.5 (41) release`, `2.1.5 (41) beta 4`.
    static var logLabel: String { "\(displayVersion) \(name)" }
}
