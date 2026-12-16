//
//  SilenceDuration.swift
//  ToneZero
//
//  App-side persistence and device probing for the domain's three silence
//  modes. The mode enum and every length formula have ONE definition in
//  ToneCore — this file only stores the choice and measures the backup.
//
//  History: the app target used to declare its own mirror `SilenceMode` and
//  formulas, and three places switched over it by hand to map onto the domain
//  enum. A fourth mode could be added to one copy and silently fall through
//  the other. The mirror is gone; `SilenceMode` is the domain type.
//

import Foundation
import ToneCore

typealias SilenceMode = ToneCore.SilenceMode

enum SilenceDuration {
    private static let modeKey = "ToneZeroSilenceMode"

    /// The user's chosen mode. Stored raw so the key survives enum changes.
    static var mode: SilenceMode {
        get {
            guard let raw = UserDefaults.standard.string(forKey: modeKey),
                  let stored = SilenceMode(rawValue: raw) else {
                return .original
            }
            return stored
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: modeKey)
        }
    }

    /// Longest original on this device, rounded up to the step. Used as a
    /// label and as the ceiling for the backup; never as a generation target.
    static var maximum: Double {
        let dir = TonePaths.backupDirectory
        var durations: [Double] = []
        for name in ToneCore.SilenceDuration.originalNames {
            let url = dir.appendingPathComponent(name)
            guard let duration = ToneSilence.duration(fileURL: url) else { continue }
            durations.append(duration)
        }
        return ToneCore.SilenceDuration.maximum(fromOriginalDurations: durations)
    }

    /// Length label recorded with the cache manifest for the current mode.
    static var seconds: Double {
        ToneCore.SilenceDuration.seconds(mode: mode, maximum: maximum)
    }
}
