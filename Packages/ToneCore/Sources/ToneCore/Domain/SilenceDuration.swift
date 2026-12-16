//
//  SilenceDuration.swift
//  ToneCore
//
//  How long the silent announcement is, as three choices rather than a slider.
//
//  Domain layer: the three modes and the rules that turn a mode plus a probed
//  original length into a generation target. Persistence (UserDefaults) and
//  on-device probing belong to the app/platform layers and are injected here
//  as values — the domain never reads a preference or a system path.
//

import Foundation

/// The three lengths a release offers.
public enum SilenceMode: String, CaseIterable, Sendable, Equatable, Identifiable {
    /// Every tone at its own original length — the shipped behaviour.
    case original
    /// Generated at the encoder's floor: 0.02 s in, two packets out (~0.04 s).
    case generated
    /// The three fixed silent assets in the bundle (0.01 s / 0.02 s).
    case bundled

    public var id: String { rawValue }
}

public enum SilenceDuration {
    /// One Opus packet at 48 kHz (960 / 48000) is 20 ms. The encoder always
    /// emits one priming packet on top, so 0.02 s of input writes about 0.04 s.
    public static let minimum: Double = 0.02
    public static let step: Double = 0.02

    /// Only used to read a cache manifest written before the mode was recorded.
    public static let legacyDefaultSeconds: Double = 1.0

    /// Reported as the ceiling while no backup exists to measure against.
    public static let fallbackMaximum: Double = 2.5

    /// Backup filenames, mirroring the device's tone set. Probing these needs
    /// no device session, so the originals' lengths are known before the first
    /// silence run.
    public static let originalNames = [
        "StartDisclosureWithTone.m4a", "StartDisclosure.caf", "StopDisclosure.caf"
    ]

    /// Target handed to the generator for one tone.
    ///
    /// `original` passes the tone's own length rather than nil: nil means the
    /// historical path, which writes one priming packet more than the input.
    /// Passing the length lets the generator drop one priming packet so the
    /// file is exactly as long as the original.
    public static func generationTarget(
        mode: SilenceMode, originalDuration: Double?
    ) -> Double? {
        switch mode {
        case .original:
            guard let duration = originalDuration, duration > 0 else { return nil }
            return duration
        case .generated:
            return minimum
        case .bundled:
            return nil
        }
    }

    /// The length recorded in a cache manifest and a log line. Exact for the
    /// two fixed modes; for `original` it is the longest original, which is a
    /// label only — each tone is generated at its own length.
    public static func seconds(mode: SilenceMode, maximum: Double) -> Double {
        switch mode {
        case .original: return maximum
        case .generated: return minimum
        case .bundled: return 0.01
        }
    }

    /// True when the fixed bundled bytes are written instead of generating.
    public static func writesBundledBytes(_ mode: SilenceMode) -> Bool {
        mode == .bundled
    }

    /// True for anything that is not equal length. Only `original` has been
    /// confirmed on devices other than the tested ones, so both other choices
    /// carry a warning in Settings.
    public static func isExperimental(_ mode: SilenceMode) -> Bool {
        mode != .original
    }

    /// Longest original, rounded up to the step. Used as the label recorded
    /// for `original`; never as a generation target.
    public static func maximum(fromOriginalDurations durations: [Double]) -> Double {
        let longest = durations.filter { $0 > 0 }.max() ?? 0
        guard longest > 0 else { return fallbackMaximum }
        return (longest / step).rounded(.up) * step
    }
}
