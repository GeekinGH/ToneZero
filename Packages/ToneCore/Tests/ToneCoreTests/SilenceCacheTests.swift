import Foundation
import XCTest
@testable import ToneCore

/// Tests for the cache's pure data and decision rules. The file IO itself is
/// covered indirectly by the load/save round trip in a temporary directory.
final class SilenceCacheTests: XCTestCase {

    private func config(
        dir: URL,
        mode: SilenceMode = .original,
        build: String = "24B119",
        language: String = "en"
    ) -> SilenceCacheConfiguration {
        SilenceCacheConfiguration(
            directory: dir,
            environment: SilenceCacheEnvironment(build: build, language: language),
            mode: mode,
            modeSeconds: SilenceDuration.seconds(mode: mode, maximum: 1.8)
        )
    }

    private func tempDir(_ name: String) -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("tonezero-cache-\(name)-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func testSaveThenLoadRoundTrip() throws {
        let dir = tempDir("roundtrip")
        defer { try? FileManager.default.removeItem(at: dir) }
        let bytes = Data([0x00, 0x01, 0x02, 0x03])
        let cache = SilenceCache(configuration: config(dir: dir))
        try cache.save(tones: [(
            name: "StartDisclosure.caf",
            silence: bytes,
            sourceHash: "abc",
            originalSeconds: 1.46
        )])

        let state = cache.load(
            requiredNames: ["StartDisclosure.caf"],
            allowedNames: ["StartDisclosure.caf"]
        )
        guard case .ready(let snapshot) = state else {
            return XCTFail("expected ready cache")
        }
        XCTAssertEqual(snapshot.tones.count, 1)
        XCTAssertEqual(snapshot.tones.first?.data, bytes)
        XCTAssertEqual(snapshot.tones.first?.name, "StartDisclosure.caf")
    }

    func testLoadRejectsDamagedTone() throws {
        let dir = tempDir("damaged")
        defer { try? FileManager.default.removeItem(at: dir) }
        let cache = SilenceCache(configuration: config(dir: dir))
        try cache.save(tones: [(
            name: "StartDisclosure.caf",
            silence: Data([1, 2, 3]),
            sourceHash: nil,
            originalSeconds: 1.46
        )])
        // Corrupt the cached bytes without touching the manifest hash.
        try Data([9, 9, 9]).write(to: dir.appendingPathComponent("StartDisclosure.caf"))

        let state = cache.load(
            requiredNames: ["StartDisclosure.caf"],
            allowedNames: ["StartDisclosure.caf"]
        )
        guard case .unusable(.damaged(let name)) = state else {
            return XCTFail("expected damaged, got \(state)")
        }
        XCTAssertEqual(name, "StartDisclosure.caf")
    }

    func testModeChangeInvalidatesCache() throws {
        let dir = tempDir("modechange")
        defer { try? FileManager.default.removeItem(at: dir) }
        let original = SilenceCache(configuration: config(dir: dir, mode: .original))
        try original.save(tones: [(
            name: "StartDisclosure.caf",
            silence: Data([1, 2, 3]),
            sourceHash: nil,
            originalSeconds: 1.46
        )])

        let generated = SilenceCache(configuration: config(dir: dir, mode: .generated))
        let state = generated.load(
            requiredNames: ["StartDisclosure.caf"],
            allowedNames: ["StartDisclosure.caf"]
        )
        guard case .unusable(.environmentChanged(let reason)) = state else {
            return XCTFail("expected environmentChanged, got \(state)")
        }
        XCTAssertEqual(reason, "silenceSettingChanged")
    }

    func testSystemUpdateInvalidatesCache() throws {
        let dir = tempDir("sysupdate")
        defer { try? FileManager.default.removeItem(at: dir) }
        let before = SilenceCache(configuration: config(dir: dir, build: "24B119"))
        try before.save(tones: [(
            name: "StartDisclosure.caf",
            silence: Data([1]),
            sourceHash: nil,
            originalSeconds: 1.46
        )])

        let after = SilenceCache(configuration: config(dir: dir, build: "24B156"))
        let state = after.load(
            requiredNames: ["StartDisclosure.caf"],
            allowedNames: ["StartDisclosure.caf"]
        )
        guard case .unusable(.environmentChanged(let reason)) = state else {
            return XCTFail("expected environmentChanged, got \(state)")
        }
        XCTAssertEqual(reason, "systemUpdated")
    }

    func testValidatedSummaryReportsDamagedFile() throws {
        let dir = tempDir("validated-damaged")
        defer { try? FileManager.default.removeItem(at: dir) }
        let cache = SilenceCache(configuration: config(dir: dir))
        try cache.save(tones: [(
            name: "StartDisclosure.caf",
            silence: Data([1, 2, 3]),
            sourceHash: nil,
            originalSeconds: 1.46
        )])
        try Data([9, 9, 9]).write(to: dir.appendingPathComponent("StartDisclosure.caf"))

        let summary = cache.validatedSummary(
            requiredNames: ["StartDisclosure.caf"],
            allowedNames: ["StartDisclosure.caf"]
        )
        guard case .stale(let reason) = summary else {
            return XCTFail("expected stale, got \(summary)")
        }
        XCTAssertEqual(reason, "damaged:StartDisclosure.caf")
    }

    func testDescribeNamesSelectedModeAndMismatch() throws {
        let dir = tempDir("describe")
        defer { try? FileManager.default.removeItem(at: dir) }
        let original = SilenceCache(configuration: config(dir: dir, mode: .original))
        try original.save(tones: [(
            name: "StartDisclosure.caf",
            silence: Data([1, 2, 3]),
            sourceHash: nil,
            originalSeconds: 1.46
        )])

        let generated = SilenceCache(configuration: config(dir: dir, mode: .generated))
        let line = generated.describe()
        XCTAssertTrue(line.contains("mode=original"), line)
        XCTAssertTrue(line.contains("selected=generated"), line)
        XCTAssertTrue(line.contains("key=silenceSettingChanged"), line)
    }

    func testMissingCacheReportsMissing() {
        let dir = tempDir("missing")
        defer { try? FileManager.default.removeItem(at: dir) }
        let cache = SilenceCache(configuration: config(dir: dir))
        guard case .unusable(.missing) = cache.load(requiredNames: ["any"], allowedNames: ["any"]) else {
            return XCTFail("expected missing")
        }
    }
}
