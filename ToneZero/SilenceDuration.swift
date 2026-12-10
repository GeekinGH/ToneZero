//
//  SilenceDuration.swift
//  ToneZero
//
//  How long the silent announcement is, as three choices rather than a slider.
//
//  Why this exists: a call recording starts only after the disclosure tone
//  finishes, so a shorter silent tone starts the recording earlier. Beta builds
//  carried a continuous slider so the shortest length a given phone accepts
//  could be found by trial. A release does not need that: only three points
//  matter, and the slider was actively ambiguous. With originals of 1.80 /
//  1.46 / 1.78 s, a slider at 1.79 s reads as "slightly shorter than the
//  longest", but its effect on the two short tones is different from its effect
//  on the long one, and no number on screen said so.
//
//  The default is the untouched, stock behaviour: every tone generated at its
//  own original length, no stretching, no shortening.
//

import Foundation

/// The three lengths a release offers.
enum SilenceMode: String, CaseIterable, Identifiable {
    /// Every tone at its own original length — the shipped behaviour.
    case original
    /// Generated at the encoder's floor: 0.02 s in, two packets out (~0.04 s).
    case generated
    /// The three fixed silent assets in the bundle (0.01 s / 0.02 s).
    case bundled

    var id: String { rawValue }
}

enum SilenceDuration {
    private static let modeKey = "ToneZeroSilenceMode"

    // Written by the beta builds that had a slider. Read once, to migrate;
    // never written again.
    private static let legacySecondsKey = "ToneZeroSilenceDurationSeconds"
    private static let legacyBundledKey = "ToneZeroUseBundledSilence"

    /// One Opus packet at 48 kHz (960 / 48000) is 20 ms. The encoder always
    /// emits one priming packet on top, so 0.02 s of input writes about 0.04 s.
    /// This is the generator's floor, not the bundled files' floor.
    static let minimum: Double = 0.02
    static let step: Double = 0.02

    /// Only used to read a cache manifest written before the mode was recorded,
    /// which always meant a 1 s generated silence.
    static let legacyDefaultSeconds: Double = 1.0

    /// Reported as the ceiling while no backup exists to measure against. Above
    /// every original seen so far, so a migrated beta value is never mistaken
    /// for "at the top".
    private static let fallbackMaximum: Double = 2.5

    /// Backup filenames, mirroring `CallRecordingToneService.files`. Probing
    /// these needs no device session, so the originals' lengths are known
    /// before the first silence run.
    private static let originalNames = [
        "StartDisclosureWithTone.m4a", "StartDisclosure.caf", "StopDisclosure.caf"
    ]

    // MARK: - Mode

    static var mode: SilenceMode {
        get {
            if let raw = UserDefaults.standard.string(forKey: modeKey),
               let stored = SilenceMode(rawValue: raw) {
                return stored
            }
            return migratedMode()
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: modeKey) }
    }

    /// Maps the beta-build keys onto the three choices, so an upgrade does not
    /// silently change what the phone writes. The bundled switch was its own
    /// preference; a custom length becomes the generated floor, because a
    /// shortened silence was the only reason to move the slider — except at the
    /// very top, where it meant equal length and stays `original`.
    private static func migratedMode() -> SilenceMode {
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: legacyBundledKey) { return .bundled }
        if let raw = defaults.object(forKey: legacySecondsKey) as? Double {
            return raw >= maximum - step ? .original : .generated
        }
        return .original
    }

    /// The length written into a cache manifest and a log line. Exact for the
    /// two fixed modes; for `original` it is the longest original, which is a
    /// label only — each tone is generated at its own length.
    static var seconds: Double {
        switch mode {
        case .original: return maximum
        case .generated: return minimum
        case .bundled: return 0.01
        }
    }

    /// Target handed to the generator for one tone.
    ///
    /// `original` passes the tone's *own* length rather than nothing, because
    /// no target means the historical path, which writes one packet more than
    /// the input — the 0.02 s overshoot. Passing the length lets the generator
    /// drop one priming packet, so the file is exactly as long as the original.
    /// `generated` passes the encoder floor.
    static func generationTarget(original: Data, pathExtension ext: String) -> Double? {
        switch mode {
        case .original:
            guard case .success(let spec) = SilenceGenerator.probe(original, pathExtension: ext),
                  spec.duration > 0 else { return nil }
            return spec.duration
        case .generated:
            return minimum
        case .bundled:
            return nil
        }
    }

    /// True when the fixed bundled bytes are written instead of generating.
    static var writesBundledBytes: Bool { mode == .bundled }

    /// True for anything that is not equal length. Only `original` has been
    /// confirmed on devices other than the ones this was tested on, so both
    /// other choices carry the warning in Settings.
    static var isExperimental: Bool { mode != .original }

    // MARK: - Originals

    /// Longest original on this device, rounded up to the step. Used as the
    /// ceiling a custom length would have had, and as the label recorded for
    /// `original`; never as a generation target.
    static var maximum: Double {
        let dir = CallRecordingToneService.backupDirectoryURL
        var longest = 0.0
        for name in originalNames {
            let url = dir.appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: url.path),
                  case .success(let spec) = SilenceGenerator.probe(url: url),
                  spec.duration > 0 else { continue }
            longest = max(longest, spec.duration)
        }
        guard longest > 0 else { return fallbackMaximum }
        return (longest / step).rounded(.up) * step
    }
}
