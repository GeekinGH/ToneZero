import XCTest
import ToneCore
@testable import ToneUseCases

/// Switching the silence length must rebuild the quick-mode cache locally, and
/// only a length switch may be followed from the backup. Everything else needs
/// the device.
final class FollowSilenceSettingsTests: XCTestCase {

    private func run(
        cache: CacheMock,
        settings: Settings = Settings(),
        backup: BackupMock = BackupMock(storage: [
            TestCatalog.start.name: TestCatalog.audible,
            TestCatalog.stop.name: TestCatalog.audible2
        ]),
        services: SilenceService = SilenceService(),
        diagnostics: DiagMock = DiagMock()
    ) -> (FollowSettingsResult, CacheMock, SilenceService, DiagMock) {
        let result = FollowSilenceSettings().run(
            files: TestCatalog.files,
            backup: backup,
            cache: cache,
            services: services,
            settings: settings,
            diagnostics: diagnostics
        )
        return (result, cache, services, diagnostics)
    }

    func testReadyCacheIsUnchanged() {
        let cache = CacheMock()
        cache.tones = [
            TestCatalog.start.name: TestCatalog.silence,
            TestCatalog.stop.name: TestCatalog.silence
        ]
        let (result, _, services, _) = run(cache: cache)
        XCTAssertEqual(result.kind, .unchanged)
        XCTAssertEqual(cache.saveCount, 0)
        XCTAssertEqual(services.generateCallCount, 0)
    }

    /// The build 62 failure: after a length switch the manifest is stamped
    /// with the old mode, so the new configuration reports
    /// `silenceSettingChanged`. That must trigger a local rebuild, not be
    /// skipped as if the cache were missing.
    func testModeMismatchRebuildsFromBackup() {
        let cache = CacheMock()
        cache.ready = false
        cache.stateCodeOverride = "silenceSettingChanged"
        var settings = Settings()
        settings.snapshot.mode = .generated
        let services = SilenceService()

        let (result, _, _, diag) = run(cache: cache, settings: settings, services: services)

        XCTAssertEqual(result.kind, .rebuilt)
        XCTAssertEqual(cache.saveCount, 1)
        XCTAssertEqual(
            cache.savedTones.map { $0.0 },
            TestCatalog.files.map(\.name)
        )
        XCTAssertEqual(services.generateCallCount, 2)
        XCTAssertTrue(diag.records.contains { $0.detail == "rebuilt:generated" })
    }

    func testBundledModeRebuildsFromBundledBytes() {
        let cache = CacheMock()
        cache.ready = false
        cache.stateCodeOverride = "silenceSettingChanged"
        var settings = Settings()
        settings.snapshot.mode = .bundled
        let services = SilenceService()

        let (result, _, _, _) = run(cache: cache, settings: settings, services: services)

        XCTAssertEqual(result.kind, .rebuilt)
        XCTAssertEqual(cache.saveCount, 1)
        XCTAssertEqual(services.generateCallCount, 0)
    }

    func testMissingCacheIsNotInvented() {
        let cache = CacheMock()
        cache.ready = false
        cache.stateCodeOverride = "notGenerated"
        let (result, _, services, _) = run(cache: cache)

        XCTAssertEqual(result.kind, .skipped)
        XCTAssertEqual(result.reason, "cacheNotReady")
        XCTAssertEqual(cache.saveCount, 0)
        XCTAssertEqual(cache.clearCount, 0)
        XCTAssertEqual(services.generateCallCount, 0)
    }

    func testSystemUpdateIsLeftForTheNextDeviceRun() {
        let cache = CacheMock()
        cache.ready = false
        cache.stateCodeOverride = "systemUpdated"
        let (result, _, services, _) = run(cache: cache)

        XCTAssertEqual(result.kind, .skipped)
        XCTAssertEqual(result.reason, "systemUpdated")
        XCTAssertEqual(cache.saveCount, 0)
        XCTAssertEqual(cache.clearCount, 0)
        XCTAssertEqual(services.generateCallCount, 0)
    }

    func testModeChangeWithoutBackupClearsTheStaleCache() {
        let cache = CacheMock()
        cache.ready = false
        cache.stateCodeOverride = "silenceSettingChanged"
        let backup = BackupMock(storage: [:], usable: false)
        let (result, _, _, _) = run(cache: cache, backup: backup)

        XCTAssertEqual(result.kind, .cleared)
        XCTAssertEqual(result.reason, "noUsableBackup")
        XCTAssertEqual(cache.clearCount, 1)
        XCTAssertEqual(cache.saveCount, 0)
    }

    func testModeChangeGenerationFailureClearsTheStaleCache() {
        let cache = CacheMock()
        cache.ready = false
        cache.stateCodeOverride = "silenceSettingChanged"
        let services = SilenceService()
        services.generateError = true
        let (result, _, _, _) = run(cache: cache, services: services)

        XCTAssertEqual(result.kind, .cleared)
        XCTAssertEqual(result.reason, "generationFailed")
        XCTAssertEqual(cache.clearCount, 1)
    }
}
