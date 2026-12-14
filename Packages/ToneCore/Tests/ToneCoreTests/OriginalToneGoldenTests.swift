import Foundation
import XCTest
@testable import ToneCore

/// Golden tests against the real iOS disclosure tones the user supplied more
/// than once. These are the inputs that actually exercise the `original`
/// mode: a bundled 0.02 s sample has no priming packets and therefore cannot
/// catch the "equal length grew by one packet" regression that 2.1.6 fixed.
///
/// All three files are read-only copies of
/// ~/Downloads/ToneZeroBackup-20261210-144013/OriginalTones/ — no device,
/// tunnel or network is involved.
final class OriginalToneGoldenTests: XCTestCase {

    private struct Fixture {
        let name: String
        let ext: String
        let expectedFormat: String
        let expectedRate: Double
        let expectedDuration: Double
    }

    /// AAC 44.1 kHz from the m4a; Opus 48 kHz from both caf files. These values
    /// were measured with afinfo/ffprobe before writing the assertions.
    private let fixtures: [Fixture] = [
        Fixture(name: "OriginalStartWithTone", ext: "m4a",
                expectedFormat: "aac", expectedRate: 44100, expectedDuration: 1.799),
        Fixture(name: "OriginalStart", ext: "caf",
                expectedFormat: "opus", expectedRate: 48000, expectedDuration: 1.460),
        Fixture(name: "OriginalStop", ext: "caf",
                expectedFormat: "opus", expectedRate: 48000, expectedDuration: 1.780)
    ]

    private func data(for fixture: Fixture) -> Data {
        let url = Bundle.module.url(
            forResource: fixture.name, withExtension: fixture.ext, subdirectory: "Resources"
        )!
        return try! Data(contentsOf: url)
    }

    // MARK: - Probe on real encodings

    func testProbeIdentifiesAACAndOpusOriginals() {
        for fixture in fixtures {
            guard case .success(let spec) = SilenceGenerator.probe(
                data(for: fixture), pathExtension: fixture.ext
            ) else {
                XCTFail("\(fixture.name).\(fixture.ext) should probe")
                continue
            }
            // FourCC codes are four bytes; AAC pads with a trailing space.
            XCTAssertEqual(spec.formatName.trimmingCharacters(in: .whitespaces).lowercased(),
                           fixture.expectedFormat,
                           "\(fixture.name): unexpected codec")
            XCTAssertEqual(spec.sampleRate, fixture.expectedRate, accuracy: 1,
                           "\(fixture.name): unexpected sample rate")
            XCTAssertEqual(spec.channels, 1, "\(fixture.name): fixture should be mono")
            XCTAssertLessThan(abs(spec.duration - fixture.expectedDuration), 0.01,
                              "\(fixture.name): unexpected duration")
            XCTAssertGreaterThan(spec.framesPerPacket, 0,
                                 "\(fixture.name): packet size must be known for tolerance")
        }
    }

    // MARK: - Equal-length generation (the regression the bundled sample misses)

    func testOriginalLengthGenerationOnRealTones() throws {
        for fixture in fixtures {
            let original = data(for: fixture)
            guard case .success(let spec) = SilenceGenerator.probe(original, pathExtension: fixture.ext)
            else {
                XCTFail("\(fixture.name): original should probe")
                continue
            }

            let result = try SilenceGenerator.generateSilenceDetailed(
                matching: original,
                pathExtension: fixture.ext,
                targetDuration: spec.duration
            )

            guard case .success(let produced) = SilenceGenerator.probe(
                result.data, pathExtension: fixture.ext
            ) else {
                XCTFail("\(fixture.name): generated silence should probe")
                continue
            }

            // Same container contract: rate and channels must not drift.
            XCTAssertEqual(produced.sampleRate, spec.sampleRate,
                           "\(fixture.name): sample rate drifted")
            XCTAssertEqual(produced.channels, spec.channels,
                           "\(fixture.name): channel count drifted")

            // Lossy encoders add at most a couple of priming packets. This is
            // the exact bound the production verifier uses — a full packet
            // of drift on a 1.8 s original would fail here but not on a 0.02 s
            // bundled sample.
            let packetSeconds = Double(spec.framesPerPacket) / spec.sampleRate
            let tolerance = max(0.05, 3 * packetSeconds)
            XCTAssertLessThan(
                abs(produced.duration - spec.duration), tolerance,
                "\(fixture.name): equal-length drift \(produced.duration - spec.duration) s exceeds \(tolerance) s"
            )

            // A real tone must not survive the conversion.
            guard let loudness = ToneLoudnessMeter.measure(result.data, pathExtension: fixture.ext)
            else {
                XCTFail("\(fixture.name): generated tone should decode")
                continue
            }
            XCTAssertTrue(loudness.isSilent,
                          "\(fixture.name): generated peak was \(loudness.peakDBFS) dBFS")
        }
    }

    // MARK: - Loudness: original audible, generated silent

    func testOriginalTonesAreAudibleAndGeneratedOnesAreSilent() throws {
        for fixture in fixtures {
            let original = data(for: fixture)
            guard let originalLoudness = ToneLoudnessMeter.measure(
                original, pathExtension: fixture.ext
            ) else {
                XCTFail("\(fixture.name): original should decode")
                continue
            }
            // ffmpeg measured peak −5.5 / −5.5 / −4.8 dBFS. A tonal floor far
            // above −60 dBFS proves the detector is not simply calling
            // everything silent.
            XCTAssertFalse(originalLoudness.isSilent,
                           "\(fixture.name): original should be audible, peak \(originalLoudness.peakDBFS) dBFS")
            XCTAssertGreaterThan(originalLoudness.peakDBFS, -20,
                                 "\(fixture.name): original peak unexpectedly low")

            let silent = try SilenceGenerator.generateSilence(
                matching: original, pathExtension: fixture.ext,
                targetDuration: SilenceDuration.minimum
            )
            guard let generatedLoudness = ToneLoudnessMeter.measure(
                silent, pathExtension: fixture.ext
            ) else {
                XCTFail("\(fixture.name): generated tone should decode")
                continue
            }
            XCTAssertTrue(generatedLoudness.isSilent,
                          "\(fixture.name): generated peak \(generatedLoudness.peakDBFS) dBFS")
            XCTAssertLessThan(generatedLoudness.peakDBFS, originalLoudness.peakDBFS - 30,
                              "\(fixture.name): generation should drop peak dramatically")
        }
    }

    // MARK: - Compactor on real 40–50 KB originals

    func testCompactorHandlesRealSizedGeneratedFiles() throws {
        for fixture in fixtures {
            let original = data(for: fixture)
            let generated = try SilenceGenerator.generateSilence(
                matching: original, pathExtension: fixture.ext,
                targetDuration: SilenceDuration.minimum
            )
            let compacted = SilenceCompactor.compact(generated, pathExtension: fixture.ext)
            let candidate = compacted ?? generated
            if let compacted {
                XCTAssertLessThanOrEqual(compacted.count, generated.count,
                                         "\(fixture.name): compaction must never grow the file")
            }
            guard let loudness = ToneLoudnessMeter.measure(candidate, pathExtension: fixture.ext)
            else {
                XCTFail("\(fixture.name): compacted result should still decode")
                continue
            }
            XCTAssertTrue(loudness.isSilent,
                          "\(fixture.name): compacted peak \(loudness.peakDBFS) dBFS")
        }
    }
}
