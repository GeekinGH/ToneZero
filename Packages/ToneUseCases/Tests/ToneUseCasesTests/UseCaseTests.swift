import Foundation
import XCTest
import ToneCore
@testable import ToneUseCases

final class UseCaseTests: XCTestCase {

    // MARK: - 1. No backup → back up before writing

    func testApplyBacksUpFirstWhenNoUsableBackup() async {
        let device: [String: Data] = [
            TestCatalog.start.name: TestCatalog.audible,
            TestCatalog.stop.name: TestCatalog.audible2
        ]
        let access = MockAccess(stored: device)
        // Start with no backup; usability is derived from what `save` writes.
        let backup = BackupMock(usable: nil)
        let cache = CacheMock()
        let provider = Provider(snapshotValue: usableProbe(), access: access)

        let result = await ApplySilence().run(
            files: TestCatalog.files,
            access: access,
            services: SilenceService(),
            backup: backup,
            cache: cache,
            settings: Settings(),
            status: StatusMock(),
            probe: provider.snapshot(),
            diagnostics: DiagMock()
        )

        XCTAssertEqual(result.state, .performed)
        XCTAssertEqual(Set(backup.savedNames), Set(TestCatalog.files.map(\.name)),
                       "both originals must be captured before the first write")
        // Backup saves happen before the write event in the access log.
        XCTAssertEqual(access.events.first, "write")
        XCTAssertEqual(access.stored[TestCatalog.start.name], TestCatalog.silence,
                       "silence was written after backup")
    }

    // MARK: - 2. Verification failure → no manifest write

    func testApplyDoesNotWriteManifestWhenVerificationFails() async {
        let device: [String: Data] = [
            TestCatalog.start.name: TestCatalog.audible,
            TestCatalog.stop.name: TestCatalog.audible2
        ]
        // The write channel reports success, but the read-back still returns
        // the old audible bytes — verification cannot confirm the write.
        let access = MockAccess(stored: device)
        access.readOverride = device

        let cache = CacheMock()
        let provider = Provider(snapshotValue: usableProbe(), access: access)

        let result = await ApplySilence().run(
            files: TestCatalog.files,
            access: access,
            services: SilenceService(),
            backup: BackupMock(usable: true),
            cache: cache,
            settings: Settings(),
            status: StatusMock(),
            probe: provider.snapshot(),
            diagnostics: DiagMock()
        )

        XCTAssertEqual(result.state, .performed)
        XCTAssertEqual(cache.saveCount, 0, "no manifest on an unconfirmed write")
        XCTAssertEqual(cache.clearCount, 1, "stale manifest is cleared instead")
    }

    // MARK: - 3. Locked on device → unlocked automatically before write

    func testWriteUnlocksBeforeWriting() async {
        let access = MockAccess(
            stored: [TestCatalog.start.name: TestCatalog.audible],
            lockedPaths: [TestCatalog.start.systemPath]
        )
        var settings = Settings()
        settings.snapshot.lockEnabled = true
        let report = try! await LockAwareWrite().run(
            writePayload([TestCatalog.silence], for: [TestCatalog.start]),
            purpose: .apply,
            settings: settings.current(),
            access: access,
            verify: { true }
        )

        XCTAssertTrue(report.didUnlock)
        let unlockIndex = access.events.firstIndex { $0.hasPrefix("unlock:") }
        let writeIndex = access.events.firstIndex { $0 == "write" }
        guard let unlockIndex, let writeIndex else {
            return XCTFail("expected an unlock and a write event, got \(access.events)")
        }
        XCTAssertLessThan(unlockIndex, writeIndex, "unlock must precede the write")
    }

    // MARK: - 4. Restore never re-locks

    func testRestoreDoesNotRelockWhenLockingEnabled() async {
        let access = MockAccess(
            stored: [TestCatalog.start.name: TestCatalog.silence],
            lockedPaths: [TestCatalog.start.systemPath]
        )
        var settings = Settings()
        settings.snapshot.lockEnabled = true
        let backup = BackupMock(
            storage: [TestCatalog.start.name: TestCatalog.audible],
            usable: true
        )

        _ = await RestoreOriginal().run(
            files: [TestCatalog.start],
            access: access,
            services: SilenceService(),
            backup: backup,
            settings: settings,
            status: StatusMock(),
            probe: usableProbe(),
            diagnostics: DiagMock()
        )

        XCTAssertFalse(access.events.contains { $0.hasPrefix("lock:") },
                       "restore must leave files unlocked even when locking is on")
    }

    // MARK: - 5. Write failure → original lock state restored (补锁)

    func testFailedWriteRestoresOriginalLockState() async {
        let path = TestCatalog.start.systemPath
        let access = MockAccess(
            stored: [TestCatalog.start.name: TestCatalog.audible],
            lockedPaths: [path]
        )
        access.writeError = MockAccess.MockError.injected
        // Lock operations succeed; only the write fails, so the catch block can
        // put the original lock state back.
        access.lockError = nil

        var settings = Settings()
        settings.snapshot.lockEnabled = true

        do {
            _ = try await LockAwareWrite().run(
                writePayload([TestCatalog.silence], for: [TestCatalog.start]),
                purpose: .apply,
                settings: settings.current(),
                access: access,
                verify: { true }
            )
            XCTFail("write should throw")
        } catch {
            XCTAssertTrue(access.events.contains("lock:\(path)"),
                          "the original locked state must be restored on failure")
            XCTAssertTrue(access.locked(path), "file is locked again after a failed write")
        }
    }

    // MARK: - 6. Unusable probe → abort and report

    func testUnusableProbeStopsApplyAndReports() async {
        let access = MockAccess(stored: [
            TestCatalog.start.name: TestCatalog.audible,
            TestCatalog.stop.name: TestCatalog.audible2
        ])
        let diag = DiagMock()
        let backup = BackupMock(usable: false)
        let cache = CacheMock()

        let result = await ApplySilence().run(
            files: TestCatalog.files,
            access: access,
            services: SilenceService(),
            backup: backup,
            cache: cache,
            settings: Settings(),
            status: StatusMock(),
            probe: unusableProbe(),
            diagnostics: diag
        )

        XCTAssertEqual(result.state, .failed)
        XCTAssertEqual(result.code, "probeUnavailable")
        XCTAssertTrue(access.events.isEmpty, "no device write when the route is unavailable")
        XCTAssertEqual(cache.saveCount, 0)
        XCTAssertFalse(diag.records.isEmpty, "the abort must be reported")
    }

    // MARK: - Supporting scenarios

    func testApplyLocksOnSuccessWhenEnabled() async {
        let access = MockAccess(stored: [TestCatalog.start.name: TestCatalog.audible])
        var settings = Settings()
        settings.snapshot.lockEnabled = true
        let report = try! await LockAwareWrite().run(
            writePayload([TestCatalog.silence], for: [TestCatalog.start]),
            purpose: .apply,
            settings: settings.current(),
            access: access,
            verify: { true }
        )
        XCTAssertTrue(report.didRelock)
        XCTAssertTrue(access.events.contains("lock:\(TestCatalog.start.systemPath)"))
    }

    func testVerifyReportsAudibleThenSilenced() async {
        let service = SilenceService()
        let access = MockAccess(stored: [TestCatalog.start.name: TestCatalog.audible])
        let audible = await VerifyToneStatus().run(
            files: [TestCatalog.start], access: access, services: service,
            status: StatusMock(), probe: usableProbe(), diagnostics: DiagMock()
        )
        XCTAssertEqual(audible.kind, .audible)

        let silentAccess = MockAccess(stored: [TestCatalog.start.name: TestCatalog.silence])
        let silent = await VerifyToneStatus().run(
            files: [TestCatalog.start], access: silentAccess, services: service,
            status: StatusMock(), probe: usableProbe(), diagnostics: DiagMock()
        )
        XCTAssertEqual(silent.kind, .silenced)
    }

    func testVerifyRefusesPartialEvidence() async {
        // Required Stop tone missing → must not claim verified silence.
        let access = MockAccess(stored: [TestCatalog.start.name: TestCatalog.silence])
        let verdict = await VerifyToneStatus().run(
            files: TestCatalog.files, access: access, services: SilenceService(),
            status: StatusMock(), probe: usableProbe(), diagnostics: DiagMock()
        )
        XCTAssertEqual(verdict.kind, .partial)
        XCTAssertEqual(verdict.unmeasuredFiles, [TestCatalog.stop.name])
    }

    func testRepairUsesBackupBytesWithoutRead() async {
        let access = MockAccess(stored: [:])
        let outcome = await RepairTone().run(
            file: TestCatalog.start,
            backedUpData: TestCatalog.audible,
            settings: Settings(),
            access: access,
            probe: usableProbe(),
            diagnostics: DiagMock()
        )
        XCTAssertEqual(outcome, .restoredFromBackup)
        XCTAssertEqual(access.stored[TestCatalog.start.name], TestCatalog.audible)
        XCTAssertFalse(access.events.contains { $0.hasPrefix("unlock:") },
                       "repair write is lock-aware but restore policy leaves locks alone")
    }

    func testLockIsNoOpOnAirlift() async {
        let access = MockAccess(kind: .airlift, supportsLocking: false)
        var settings = Settings()
        settings.snapshot.lockEnabled = true
        let report = await LockTones().lock(
            paths: [TestCatalog.start.systemPath],
            access: access, settings: settings,
            probe: usableProbe(), diagnostics: DiagMock()
        )
        XCTAssertFalse(report.supported)
        XCTAssertTrue(access.events.isEmpty)
    }
}
