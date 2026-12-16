import XCTest
import ToneCore
@testable import ToneUseCases

/// The already-silent path must not silently leave derived state broken.
final class ApplySilenceCacheTests: XCTestCase {
    func testAlreadySilentRebuildsMissingCacheFromDeviceBytes() async {
        let access = MockAccess(stored: [
            TestCatalog.start.name: TestCatalog.silence,
            TestCatalog.stop.name: TestCatalog.silence,
        ])
        let backup = BackupMock(storage: [
            TestCatalog.start.name: TestCatalog.audible,
            TestCatalog.stop.name: TestCatalog.audible2,
        ])
        let cache = CacheMock()
        cache.ready = false
        cache.appliedMode = .original  // device already silenced at the selected mode

        let result = await ApplySilence().run(
            files: TestCatalog.files, access: access, services: SilenceService(),
            backup: backup, cache: cache, settings: Settings(),
            status: StatusMock(), probe: usableProbe(), diagnostics: DiagMock()
        )

        XCTAssertEqual(result.code, "alreadySilentCacheRebuilt")
        XCTAssertEqual(cache.saveCount, 1)
        XCTAssertEqual(
            cache.savedTones.map { $0.0 },
            TestCatalog.files.map(\.name)
        )
        // No device write: the tones were already silent.
        XCTAssertFalse(access.events.contains("write"))
    }

    func testAlreadySilentWithMissingBackupReportsAndFlags() async {
        let access = MockAccess(stored: [
            TestCatalog.start.name: TestCatalog.silence,
            TestCatalog.stop.name: TestCatalog.silence,
        ])
        let backup = BackupMock(storage: [:])
        let cache = CacheMock()

        let result = await ApplySilence().run(
            files: TestCatalog.files, access: access, services: SilenceService(),
            backup: backup, cache: cache, settings: Settings(),
            status: StatusMock(), probe: usableProbe(), diagnostics: DiagMock()
        )

        XCTAssertEqual(result.code, "alreadySilentBackupMissing")
        XCTAssertTrue(backup.silencedWithout)
    }

    func testAlreadySilentWithReadyCacheAndBackupIsNoOp() async {
        let access = MockAccess(stored: [
            TestCatalog.start.name: TestCatalog.silence,
            TestCatalog.stop.name: TestCatalog.silence,
        ])
        let backup = BackupMock(storage: [
            TestCatalog.start.name: TestCatalog.audible,
            TestCatalog.stop.name: TestCatalog.audible2,
        ])
        let cache = CacheMock()
        cache.appliedMode = .original

        let result = await ApplySilence().run(
            files: TestCatalog.files, access: access, services: SilenceService(),
            backup: backup, cache: cache, settings: Settings(),
            status: StatusMock(), probe: usableProbe(), diagnostics: DiagMock()
        )

        XCTAssertEqual(result.code, "alreadySilent")
        XCTAssertEqual(cache.saveCount, 0)
        // Idempotent: no device write when mode is unchanged.
        XCTAssertFalse(access.events.contains("write"))
    }

    func testUnknownAppliedModeDoesNotRewriteOnAlreadySilent() async {
        // A device silenced by an older build has no recorded mode. Treat it as
        // the selected mode — NEVER rewrite just because the record is missing.
        let access = MockAccess(stored: [
            TestCatalog.start.name: TestCatalog.silence,
            TestCatalog.stop.name: TestCatalog.silence,
        ])
        let backup = BackupMock(storage: [
            TestCatalog.start.name: TestCatalog.audible,
            TestCatalog.stop.name: TestCatalog.audible2,
        ])
        let cache = CacheMock()
        cache.appliedMode = nil

        let result = await ApplySilence().run(
            files: TestCatalog.files, access: access, services: SilenceService(),
            backup: backup, cache: cache, settings: Settings(),
            status: StatusMock(), probe: usableProbe(), diagnostics: DiagMock()
        )

        XCTAssertEqual(result.code, "alreadySilent")
        XCTAssertFalse(access.events.contains("write"))
        // The run records the mode so later runs stay idempotent.
        XCTAssertEqual(cache.appliedMode, .original)
    }

    func testModeChangeOnAlreadySilentRewritesAndRecords() async {
        let access = MockAccess(stored: [
            TestCatalog.start.name: TestCatalog.silence,
            TestCatalog.stop.name: TestCatalog.silence,
        ])
        let backup = BackupMock(storage: [
            TestCatalog.start.name: TestCatalog.audible,
            TestCatalog.stop.name: TestCatalog.audible2,
        ])
        let cache = CacheMock()
        cache.appliedMode = .original
        var settings = Settings()
        settings.snapshot.mode = .generated

        let result = await ApplySilence().run(
            files: TestCatalog.files, access: access, services: SilenceService(),
            backup: backup, cache: cache, settings: settings,
            status: StatusMock(), probe: usableProbe(), diagnostics: DiagMock()
        )

        XCTAssertEqual(result.code, "rebuiltAtNewLength")
        XCTAssertTrue(access.events.contains("write"), "a real mode change must rewrite the device")
        XCTAssertEqual(cache.appliedMode, .generated, "the new mode is recorded after the write")
    }
}
