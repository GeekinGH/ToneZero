import Foundation
import XCTest
import ToneCore
@testable import ToneUseCases

/// The three silence modes were migrated from 2.1.6 unchanged; these tests
/// lock in that the mode actually reaches the generator / bundled bytes.
final class ApplySilenceModeTests: XCTestCase {

    private func device() -> [String: Data] {
        [
            TestCatalog.start.name: TestCatalog.audible,
            TestCatalog.stop.name: TestCatalog.audible2
        ]
    }

    private func settings(mode: SilenceMode) -> Settings {
        var s = Settings()
        s.snapshot = SettingsSnapshot(
            mode: mode, maximumSeconds: 1.8,
            lockEnabled: false, osBuild: "24B5089g", language: "zh-Hans-US"
        )
        return s
    }

    // MARK: - Bundled mode writes the shipped bytes, never generates

    func testBundledModeWritesBundledBytesWithoutGenerating() async {
        let bundled = Data("BUNDLED-ASSET".utf8)
        let access = MockAccess(stored: device())
        let services = SilenceService()
        services.bundledBytes = bundled
        let backup = BackupMock(usable: true)

        let result = await ApplySilence().run(
            files: TestCatalog.files,
            access: access,
            services: services,
            backup: backup,
            cache: CacheMock(),
            settings: settings(mode: .bundled),
            status: StatusMock(),
            probe: usableProbe(),
            diagnostics: DiagMock()
        )

        XCTAssertEqual(result.state, .performed)
        XCTAssertEqual(services.generateCallCount, 0, "bundled mode must not call the generator")
        XCTAssertEqual(access.stored[TestCatalog.start.name], bundled)
        XCTAssertEqual(access.stored[TestCatalog.stop.name], bundled)
    }

    // MARK: - Generated mode targets the encoder floor

    func testGeneratedModePassesEncoderFloor() async {
        let access = MockAccess(stored: device())
        let services = SilenceService()

        let result = await ApplySilence().run(
            files: TestCatalog.files,
            access: access,
            services: services,
            backup: BackupMock(usable: true),
            cache: CacheMock(),
            settings: settings(mode: .generated),
            status: StatusMock(),
            probe: usableProbe(),
            diagnostics: DiagMock()
        )

        XCTAssertEqual(result.state, .performed)
        XCTAssertEqual(services.generateCallCount, TestCatalog.files.count)
        XCTAssertEqual(services.lastTargetDuration, SilenceDuration.minimum,
                       "generated mode must pass the encoder floor, not nil")
    }

    // MARK: - Original mode passes the tone's own length (nil when unprobeable)

    func testOriginalModeCallsGeneratorWithOriginalTemplate() async {
        let access = MockAccess(stored: device())
        let services = SilenceService()

        let result = await ApplySilence().run(
            files: TestCatalog.files,
            access: access,
            services: services,
            backup: BackupMock(usable: true),
            cache: CacheMock(),
            settings: settings(mode: .original),
            status: StatusMock(),
            probe: usableProbe(),
            diagnostics: DiagMock()
        )

        XCTAssertEqual(result.state, .performed)
        XCTAssertEqual(services.generateCallCount, TestCatalog.files.count)
        // The test bytes are not decodable audio, so the original length is
        // unknown and the target falls back to nil (generator keeps its own
        // input frames). The key is that the generator path is taken at all.
        XCTAssertNil(services.lastTargetDuration)
    }

    // MARK: - Already-silent device rebuilds when the mode changed

    func testAlreadySilentDeviceRebuildsWhenModeChanged() async {
        // Device is already silent (the fake silence marker), but the settings
        // ask for bundled mode whose bytes differ → must rebuild and write.
        let bundled = Data("BUNDLED-ASSET".utf8)
        let access = MockAccess(stored: [
            TestCatalog.start.name: TestCatalog.silence,
            TestCatalog.stop.name: TestCatalog.silence
        ])
        let services = SilenceService()
        services.bundledBytes = bundled
        let backup = BackupMock(usable: true)

        let cache = CacheMock()
        cache.appliedMode = .original  // device was last silenced at original mode

        let result = await ApplySilence().run(
            files: TestCatalog.files,
            access: access,
            services: services,
            backup: backup,
            cache: cache,
            settings: settings(mode: .bundled),
            status: StatusMock(),
            probe: usableProbe(),
            diagnostics: DiagMock()
        )

        XCTAssertEqual(result.state, .performed)
        XCTAssertEqual(access.stored[TestCatalog.start.name], bundled,
                       "mode change on an already-silent device must rebuild")
    }
}
