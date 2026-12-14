//
//  ToneSilenceFacade.swift
//  ToneCore
//
//  The small public surface the application layer needs from the silence
//  algorithms. The generators, ToneSpec and loudness type stay internal; this
//  facade returns only bytes and Bools, so opening the domain to the app does
//  not leak AudioToolbox types or generation strategies.
//

import Foundation

public enum ToneSilence {
    /// Whether the decoded audio is quiet (peak at or below −60 dBFS).
    /// Bytes are measured, not compared — a re-encode that is still silent
    /// counts as silent.
    public static func isSilent(_ data: Data, pathExtension: String) -> Bool {
        ToneLoudnessMeter.measure(data, pathExtension: pathExtension)?.isSilent == true
    }

    /// Generates silence matching the original's format/rate/channels and,
    /// by default, its exact length. `nil` when no original was supplied for
    /// an optional slot; throws when a supplied original cannot be matched.
    public static func generate(
        matching original: Data?,
        pathExtension: String,
        targetDuration: Double? = nil
    ) throws -> Data? {
        guard let original else { return nil }
        return try SilenceGenerator.generateSilence(
            matching: original,
            pathExtension: pathExtension,
            targetDuration: targetDuration
        )
    }

    /// Duration of a tone, used by the "original length" mode to pass the
    /// per-file target. Returns nil when the bytes cannot be probed.
    public static func duration(_ data: Data, pathExtension: String) -> Double? {
        guard case .success(let spec) = SilenceGenerator.probe(data, pathExtension: pathExtension)
        else { return nil }
        return spec.duration
    }
}
