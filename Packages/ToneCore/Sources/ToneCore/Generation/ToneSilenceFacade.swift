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

/// Display-ready measurement of one tone, without leaking AudioToolbox types.
public struct ToneSilenceMeasurement: Sendable, Equatable {
    public let peakDBFS: Double
    public let duration: Double
    public let isSilent: Bool
    /// Already formatted, locale-independent text (`−3.5 dB`, `−∞ dB`).
    public let peakLabel: String
    /// Already formatted length (`0.04 s`).
    public let durationLabel: String
}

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

    /// Human-readable peak of a decoded tone, e.g. "−3.5 dB" or "−∞ dB".
    /// `nil` when the bytes cannot be decoded. The label is already locale
    /// independent (a number plus dB), so the application layer may carry it
    /// through a result without composing a localized sentence in the domain.
    public static func peakLabel(_ data: Data, pathExtension: String) -> String? {
        ToneLoudnessMeter.measure(data, pathExtension: pathExtension)?.peakLabel
    }

    /// Numeric peak in dBFS, for ordering measurements by loudness.
    public static func peakDBFS(_ data: Data, pathExtension: String) -> Double? {
        ToneLoudnessMeter.measure(data, pathExtension: pathExtension)?.peakDBFS
    }

    /// Full measurement for UI rows: peak, length and silence verdict in one decode.
    public static func measure(_ data: Data, pathExtension: String) -> ToneSilenceMeasurement? {
        guard let measured = ToneLoudnessMeter.measure(data, pathExtension: pathExtension) else {
            return nil
        }
        return ToneSilenceMeasurement(
            peakDBFS: measured.peakDBFS,
            duration: measured.duration,
            isSilent: measured.isSilent,
            peakLabel: measured.peakLabel,
            durationLabel: measured.durationLabel
        )
    }

    /// Length of a tone file probed from disk without retaining its bytes.
    public static func duration(fileURL: URL) -> Double? {
        guard case .success(let spec) = SilenceGenerator.probe(url: fileURL),
              spec.duration > 0 else { return nil }
        return spec.duration
    }
}
