import Foundation
import XCTest
import ToneCore
@testable import ToneUseCases

/// The background path must be a single write from cached bytes: no read, no
/// network probe, no fallback to the foreground algorithm.
final class ApplyCachedSilenceTests: XCTestCase {

    private func cachedTones() -> [String: Data] {
        [
            TestCatalog.start.name: TestCatalog.silence,
            TestCatalog.stop.name: TestCatalog.silence
        ]
    }

    func testCachedRunWritesWithoutReadingAndMarksUnverified() async {
        let access = MockAccess(stored: [
            TestCatalog.start.name: TestCatalog.audible,
            TestCatalog.stop.name: TestCatalog.audible2
        ])
        let cache = CacheMock()
        cache.tones = cachedTones()
        let status = StatusMock()

        let result = await ApplyCachedSilence().run(
            files: TestCatalog.files,
            access: access,
            backup: BackupMock(usable: true),
            cache: cache,
            settings: Settings(),
            status: status,
            probe: usableProbe(),
            diagnostics: DiagMock()
        )

        XCTAssertEqual(result.state, .performed)
        XCTAssertEqual(result.code, "silencedQuick")
        XCTAssertEqual(access.stored[TestCatalog.start.name], TestCatalog.silence)
        XCTAssertEqual(access.stored[TestCatalog.stop.name], TestCatalog.silence)
        XCTAssertFalse(access.events.contains { $0.hasPrefix("read") },
                       "background path must never read the device")
        XCTAssertEqual(status.appliedReadBack, [false],
                       "a cached write has no read-back verification")
        XCTAssertEqual(cache.appliedMode, .original,
                       "the mode whose cached bytes were written is recorded")
    }

    func testUnavailableCacheFailsWithoutWriting() async {
        let access = MockAccess(stored: [
            TestCatalog.start.name: TestCatalog.audible,
            TestCatalog.stop.name: TestCatalog.audible2
        ])
        let cache = CacheMock()
        cache.ready = false
        cache.stateCodeOverride = "silenceSettingChanged"
        let diag = DiagMock()

        let result = await ApplyCachedSilence().run(
            files: TestCatalog.files,
            access: access,
            backup: BackupMock(usable: true),
            cache: cache,
            settings: Settings(),
            status: StatusMock(),
            probe: usableProbe(),
            diagnostics: diag
        )

        XCTAssertEqual(result.state, .failed)
        XCTAssertEqual(result.code, "cacheUnavailable")
        XCTAssertEqual(access.stored[TestCatalog.start.name], TestCatalog.audible,
                       "a missing cache must never fall back to reading the tones")
        XCTAssertTrue(
            diag.records.contains { $0.detail == "cacheUnavailable:silenceSettingChanged" },
            "the log must name why the cache was refused: \(diag.records.map(\.detail))"
        )
    }

    func testOptionalToneMissingFromCacheDoesNotFailQuickWrite() async {
        let access = MockAccess(stored: [
            TestCatalog.start.name: TestCatalog.audible,
            TestCatalog.stop.name: TestCatalog.audible2
        ])
        let cache = CacheMock()
        // Only the two required tones are cached; the optional caf is absent.
        cache.tones = [
            TestCatalog.start.name: TestCatalog.silence,
            TestCatalog.stop.name: TestCatalog.silence
        ]

        let result = await ApplyCachedSilence().run(
            files: TestCatalog.files,
            access: access,
            backup: BackupMock(usable: true),
            cache: cache,
            settings: Settings(),
            status: StatusMock(),
            probe: usableProbe(),
            diagnostics: DiagMock()
        )

        XCTAssertEqual(result.state, .performed)
        XCTAssertEqual(result.code, "silencedQuick")
        XCTAssertEqual(access.stored[TestCatalog.start.name], TestCatalog.silence)
        XCTAssertEqual(access.stored[TestCatalog.stop.name], TestCatalog.silence)
    }
}
