import Foundation
import XCTest
@testable import ToneCore

/// Golden tests for the silence algorithms inherited from 2.1.6. These run on
/// a Mac with no device, no tunnel and no network — the whole point of P1 is
/// that the core assets are safe even if both exploits are patched tomorrow.
final class SilenceGoldenTests: XCTestCase {

    private func resource(_ name: String, ext: String) -> Data {
        let url = Bundle.module.url(
            forResource: name, withExtension: ext, subdirectory: "Resources"
        )!
        return try! Data(contentsOf: url)
    }

    // MARK: - Duration rules (three modes, no slider)

    func testOriginalPassesTheTonesOwnLength() {
        XCTAssertEqual(
            SilenceDuration.generationTarget(mode: .original, originalDuration: 1.46),
            1.46
        )
        XCTAssertEqual(
            SilenceDuration.generationTarget(mode: .original, originalDuration: 1.78),
            1.78
        )
    }

    func testOriginalWithoutAKnownLengthRefusesToGuess() {
        XCTAssertNil(SilenceDuration.generationTarget(mode: .original, originalDuration: nil))
        XCTAssertNil(SilenceDuration.generationTarget(mode: .original, originalDuration: 0))
    }

    func testGeneratedUsesEncoderFloorAndBundledUsesNil() {
        XCTAssertEqual(
            SilenceDuration.generationTarget(mode: .generated, originalDuration: 1.8),
            SilenceDuration.minimum
        )
        XCTAssertNil(SilenceDuration.generationTarget(mode: .bundled, originalDuration: 1.8))
    }

    func testMaximumRoundsUpToStepAndFallsBack() {
        XCTAssertEqual(
            SilenceDuration.maximum(fromOriginalDurations: [1.46, 1.78, 1.8]),
            1.8
        )
        XCTAssertEqual(
            SilenceDuration.maximum(fromOriginalDurations: [1.801]),
            1.82
        )
        XCTAssertEqual(
            SilenceDuration.maximum(fromOriginalDurations: []),
            SilenceDuration.fallbackMaximum
        )
    }

    func testExperimentalFlagAndManifestSeconds() {
        XCTAssertFalse(SilenceDuration.isExperimental(.original))
        XCTAssertTrue(SilenceDuration.isExperimental(.generated))
        XCTAssertTrue(SilenceDuration.isExperimental(.bundled))
        XCTAssertEqual(SilenceDuration.seconds(mode: .generated, maximum: 1.8), 0.02)
        XCTAssertEqual(SilenceDuration.seconds(mode: .bundled, maximum: 1.8), 0.01)
        XCTAssertEqual(SilenceDuration.seconds(mode: .original, maximum: 1.8), 1.8)
    }

    // MARK: - Probe

    func testProbeReadsBundledSamples() {
        let caf = resource("ToneZeroStartSilence", ext: "caf")
        guard case .success(let spec) = SilenceGenerator.probe(caf, pathExtension: "caf") else {
            return XCTFail("bundled CAF should probe")
        }
        XCTAssertGreaterThan(spec.sampleRate, 0)
        XCTAssertGreaterThan(spec.duration, 0)
        // The bundled CAF carries Opus; the exact codec is a device decision,
        // but probing must identify it rather than fall back to unknown.
        XCTAssertFalse(spec.formatName.isEmpty)
        XCTAssertNotEqual(spec.formatName, "0x00000000")

        let m4a = resource("ToneZeroStartSilence", ext: "m4a")
        guard case .success(let m4spec) = SilenceGenerator.probe(m4a, pathExtension: "m4a") else {
            return XCTFail("bundled M4A should probe")
        }
        XCTAssertGreaterThan(m4spec.sampleRate, 0)
        XCTAssertGreaterThan(m4spec.duration, 0)
    }

    func testSha256IsStable() {
        let data = resource("ToneZeroStartSilence", ext: "caf")
        XCTAssertEqual(SilenceGenerator.sha256(data), SilenceGenerator.sha256(data))
        XCTAssertEqual(SilenceGenerator.sha256(data).count, 64)
    }

    // MARK: - Generation: equal length + silence

    func testOriginalLengthGenerationMatchesInputDuration() throws {
        let original = resource("ToneZeroStartSilence", ext: "caf")
        guard case .success(let spec) = SilenceGenerator.probe(original, pathExtension: "caf") else {
            return XCTFail("original should probe")
        }
        let result = try SilenceGenerator.generateSilenceDetailed(
            matching: original,
            pathExtension: "caf",
            targetDuration: spec.duration
        )
        guard case .success(let produced) = SilenceGenerator.probe(result.data, pathExtension: "caf") else {
            return XCTFail("generated tone should probe")
        }
        XCTAssertEqual(produced.sampleRate, spec.sampleRate)
        XCTAssertEqual(produced.channels, spec.channels)
        // Equal-length mode must not add the priming packet: within one packet.
        XCTAssertLessThan(abs(produced.duration - spec.duration), 0.025)
    }

    func testGeneratedToneIsSilent() {
        let original = resource("ToneZeroStartSilence", ext: "caf")
        let data = try! SilenceGenerator.generateSilence(
            matching: original, pathExtension: "caf", targetDuration: SilenceDuration.minimum
        )
        guard let loudness = ToneLoudnessMeter.measure(data, pathExtension: "caf") else {
            return XCTFail("generated tone should be measurable")
        }
        XCTAssertTrue(loudness.isSilent, "peak was \(loudness.peakDBFS) dBFS")
    }

    // MARK: - Compactor

    func testCompactorShrinksGeneratedCAFWithoutBreakingDecode() throws {
        let original = resource("ToneZeroStartSilence", ext: "caf")
        let generated = try SilenceGenerator.generateSilence(
            matching: original, pathExtension: "caf", targetDuration: SilenceDuration.minimum
        )
        if let compacted = SilenceCompactor.compact(generated, pathExtension: "caf") {
            // When the writer left a padding chunk, removing it must shrink the
            // file and leave decodable silence.
            XCTAssertLessThan(compacted.count, generated.count)
            guard let loudness = ToneLoudnessMeter.measure(compacted, pathExtension: "caf") else {
                return XCTFail("compacted CAF should still decode")
            }
            XCTAssertTrue(loudness.isSilent)
        } else {
            // No padding is a valid outcome: compact() returns nil when the
            // file needs no compaction, and the caller keeps the original.
            guard let loudness = ToneLoudnessMeter.measure(generated, pathExtension: "caf") else {
                return XCTFail("uncompacted CAF should still decode")
            }
            XCTAssertTrue(loudness.isSilent)
        }
    }

    // MARK: - Loudness

    func testSilenceSampleMeasuresBelowCeiling() {
        let silent = resource("ToneZeroStartSilence", ext: "caf")
        guard let measured = ToneLoudnessMeter.measure(silent, pathExtension: "caf") else {
            return XCTFail("silent sample should measure")
        }
        XCTAssertTrue(measured.isSilent)
        XCTAssertLessThanOrEqual(measured.peakDBFS, ToneLoudness.silenceCeilingDBFS)
        XCTAssertGreaterThan(measured.sampleRate, 0)
        XCTAssertGreaterThan(measured.frameCount, 0)
    }
}
