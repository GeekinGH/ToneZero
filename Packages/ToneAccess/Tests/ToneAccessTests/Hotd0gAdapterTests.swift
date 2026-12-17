//
//  Hotd0gAdapterTests.swift
//  ToneAccess
//
//  macOS-runnable coverage for everything around the C shim: reply parsing,
//  error classification, signature gating, probe branches, lock policy and
//  serial execution. The shim's actual XPC behaviour is a P8 on-device item.
//

import Foundation
import XCTest
import Darwin
import ToneCore
@testable import ToneAccess

final class Hotd0gAdapterTests: XCTestCase {

    // MARK: - Reply parsing

    func testCallResultProjectsSuccessWithPayload() {
        let result = Hotd0gCallResult([
            "ok": true, "stage": "done", "detail": "",
            "data": Data([1, 2, 3]), "locked": true
        ])
        XCTAssertTrue(result.ok)
        XCTAssertEqual(result.data, Data([1, 2, 3]))
        XCTAssertEqual(result.locked, true)
    }

    func testCallResultToleratesMalformedDictionary() {
        let result = Hotd0gCallResult(["unexpected": 1])
        XCTAssertFalse(result.ok)
        XCTAssertEqual(result.stage, "")
        XCTAssertNil(result.data)
    }

    // MARK: - Error classification (three-way model)

    func testConnectFailureMapsToTransport() {
        for stage in ["connect", "interrupted", "timeout", "proxy"] {
            let r = Hotd0gCallResult(ok: false, stage: stage, detail: "x")
            XCTAssertEqual(r.error, .transport(.xpcInterrupted), "stage \(stage)")
        }
    }

    func testWriteEPERMIsFileLocked() {
        let r = Hotd0gCallResult(
            ok: false, stage: "write", detail: "operation not permitted",
            errnoValue: EPERM
        )
        XCTAssertEqual(r.error, .domain(.fileLocked))
    }

    func testWriteOtherErrorIsGenerationFailed() {
        let r = Hotd0gCallResult(ok: false, stage: "write", detail: "io", errnoValue: EIO)
        XCTAssertEqual(r.error, .domain(.generationFailed))
    }

    func testReadENOENTIsOriginalMissing() {
        let r = Hotd0gCallResult(ok: false, stage: "open", detail: "missing", errnoValue: ENOENT)
        XCTAssertEqual(r.error, .domain(.originalMissing))
    }

    func testGrantFailureIsEnvironment() {
        let r = Hotd0gCallResult(ok: false, stage: "grant", detail: "denied")
        XCTAssertEqual(r.error, .environment(.channelPatched))
    }

    // MARK: - Signature attribution (4097)

    func testBundleMismatchParsed() {
        let info = Hotd0gSigningInfo([
            "applicationIdentifier": "TEAM.com.other.app",
            "bundleMismatch": true, "summary": "siri=absent ... bundleMatch=NO"
        ])
        XCTAssertTrue(info.bundleMismatch)
        XCTAssertEqual(info.applicationIdentifier, "TEAM.com.other.app")
    }

    /// LiveContainer case: the kernel sees the host signature while the guest
    /// app sees its own bundle id, so bundleMismatch is true even though every
    /// real operation succeeds. The identifier must not veto a working channel.
    func testProbeReadyWhenMismatchButRealAttemptsSucceed() async {
        let bridge = FakeBridge(signingMismatch: true)
        let adapter = Hotd0gAdapter(bridge: bridge, probePath: "/probe/file")
        let result = await adapter.probe()
        XCTAssertEqual(result, .ready)
        XCTAssertEqual(bridge.connectCount, 1, "connect is always attempted for real")
        XCTAssertEqual(bridge.readPaths, ["/probe/file"])
    }

    /// A mismatched identity is a signature problem only at the XPC connect
    /// step — that is where 4097 is produced.
    func testProbeConnectFailureWithMismatchIsSignatureMismatch() async {
        let bridge = FakeBridge(
            signingMismatch: true,
            connectResult: .init(ok: false, stage: "connect", detail: "4097")
        )
        let adapter = Hotd0gAdapter(bridge: bridge, probePath: "/probe/file")
        let result = await adapter.probe()
        XCTAssertEqual(result, .signatureMismatch)
        XCTAssertEqual(bridge.resetCount, 1, "the real attempt still runs first")
    }

    /// A file-read failure under a mismatch keeps its own honest reason. In a
    /// guest container a missing carrier is not a signing problem; blaming the
    /// signature would send the user off to re-sign for no gain.
    func testProbeReadCarrierMissingWithMismatchStaysCarrierMissing() async {
        let bridge = FakeBridge(
            signingMismatch: true,
            readResult: .init(ok: false, stage: "grant", detail: "no carrier", reason: "carrierMissing")
        )
        let adapter = Hotd0gAdapter(bridge: bridge, probePath: "/probe/file")
        let result = await adapter.probe()
        XCTAssertEqual(result, .unavailable(reason: "carrierMissing"))
    }

    func testProbeReadOriginalMissingWithMismatchStaysOriginalMissing() async {
        let bridge = FakeBridge(
            signingMismatch: true,
            readResult: .init(ok: false, stage: "open", detail: "missing", reason: "originalMissing")
        )
        let adapter = Hotd0gAdapter(bridge: bridge, probePath: "/probe/file")
        let result = await adapter.probe()
        XCTAssertEqual(result, .unavailable(reason: "originalMissing"))
    }

    // MARK: - Probe branches

    func testProbeConnectFailureIsUnavailable() async {
        let bridge = FakeBridge(connectResult: .init(ok: false, stage: "connect", detail: "down"))
        let adapter = Hotd0gAdapter(bridge: bridge)
        let result = await adapter.probe()
        XCTAssertEqual(result, .unavailable(reason: "serviceUnavailable"))
    }

    func testProbeReadFailureIsUnavailable() async {
        let bridge = FakeBridge(readResult: .init(ok: false, stage: "open", detail: "no"))
        let adapter = Hotd0gAdapter(bridge: bridge, probePath: "/probe/file")
        let result = await adapter.probe()
        guard case .unavailable(let reason) = result else {
            return XCTFail("expected unavailable, got \(result)")
        }
        XCTAssertEqual(reason, "readFailed")
        XCTAssertEqual(bridge.readPaths, ["/probe/file"])
    }

    func testProbeReadyWhenAllStepsPass() async {
        let bridge = FakeBridge()
        let adapter = Hotd0gAdapter(bridge: bridge, probePath: "/probe/file")
        let result = await adapter.probe()
        XCTAssertEqual(result, .ready)
        XCTAssertEqual(bridge.connectCount, 1)
    }

    func testProbeHasNoVersionGate() async {
        // The adapter takes no OS version at all; a ready wire is enough.
        // This test guards against reintroducing a version argument.
        let bridge = FakeBridge()
        let adapter = Hotd0gAdapter(bridge: bridge)
        let result = await adapter.probe()
        XCTAssertEqual(result, .ready)
    }

    func testProbePassesThroughCarrierMissing() async {
        let bridge = FakeBridge(readResult: .init(
            ok: false, stage: "grant", detail: "no carrier", reason: "carrierMissing"
        ))
        let adapter = Hotd0gAdapter(bridge: bridge, probePath: "/probe/file")
        let result = await adapter.probe()
        XCTAssertEqual(result, .unavailable(reason: "carrierMissing"))
    }

    func testProbePassesThroughLibraryRefused() async {
        let bridge = FakeBridge(readResult: .init(
            ok: false, stage: "grant", detail: "denied", reason: "libraryRefused"
        ))
        let adapter = Hotd0gAdapter(bridge: bridge, probePath: "/probe/file")
        let result = await adapter.probe()
        XCTAssertEqual(result, .unavailable(reason: "libraryRefused"))
    }

    func testProbePassesThroughServiceFailureReasons() async {
        for reason in ["serviceUnavailable", "serviceStuck", "originalMissing", "grantDenied"] {
            let bridge = FakeBridge(readResult: .init(
                ok: false, stage: "resolve", detail: "x", reason: reason
            ))
            let adapter = Hotd0gAdapter(bridge: bridge, probePath: "/probe/file")
            let result = await adapter.probe()
            XCTAssertEqual(result, .unavailable(reason: reason), "reason \(reason)")
        }
    }

    func testProbeResetsCarrierBeforeSearchingAgain() async {
        let bridge = FakeBridge()
        let adapter = Hotd0gAdapter(bridge: bridge, probePath: "/probe/file")
        _ = await adapter.probe()
        XCTAssertEqual(bridge.resetCount, 1, "each explicit probe drops a stale carrier")
    }

    func testProbeResetsCarrierBeforeEveryRealAttempt() async {
        // Even under a reported mismatch the channel gets a real attempt, so
        // the stale carrier is dropped first just as on any other probe.
        let bridge = FakeBridge(signingMismatch: true)
        let adapter = Hotd0gAdapter(bridge: bridge, probePath: "/probe/file")
        _ = await adapter.probe()
        XCTAssertEqual(bridge.resetCount, 1, "a real attempt always re-searches the carrier")
    }

    func testFailureReasonFallsBackFromDetailAndErrno() {
        let service = Hotd0gCallResult(
            ok: false, stage: "resolve", detail: "NSCocoaErrorDomain 4097"
        )
        XCTAssertEqual(service.failureReason, "serviceUnavailable")
        let missing = Hotd0gCallResult(
            ok: false, stage: "open", detail: "missing", errnoValue: ENOENT
        )
        XCTAssertEqual(missing.failureReason, "originalMissing")
        let denied = Hotd0gCallResult(
            ok: false, stage: "open", detail: "denied", errnoValue: EPERM
        )
        XCTAssertEqual(denied.failureReason, "libraryRefused")
        let explicit = Hotd0gCallResult(
            ok: false, stage: "grant", detail: "x", reason: "serviceStuck"
        )
        XCTAssertEqual(explicit.failureReason, "serviceStuck")
    }

    func testSigningInfoParsesFullIdentity() {
        let info = Hotd0gSigningInfo([
            "siriEntitlement": "absent",
            "teamIdentifier": "TEAM",
            "applicationIdentifier": "",
            "signingIdentifier": "com.tonezero.app",
            "bundleIdentifier": "com.tonezero.app",
            "identifiesAs": "com.tonezero.app",
            "bundleMismatch": false,
            "summary": "fake"
        ])
        XCTAssertEqual(info.signingIdentifier, "com.tonezero.app")
        XCTAssertEqual(info.bundleIdentifier, "com.tonezero.app")
        XCTAssertEqual(info.identifiesAs, "com.tonezero.app")
        XCTAssertFalse(info.bundleMismatch)
    }

    // MARK: - Read / lock policy

    func testReadSkipsMissingOptionalTone() async throws {
        let bridge = FakeBridge(readResult: .init(
            ok: false, stage: "open", detail: "missing", errnoValue: ENOENT
        ))
        let adapter = Hotd0gAdapter(bridge: bridge)
        let files = [tone(name: "Optional", optional: true)]
        let read = try await adapter.read(files)
        XCTAssertTrue(read.isEmpty)
    }

    func testReadThrowsForMissingRequiredTone() async {
        let bridge = FakeBridge(readResult: .init(
            ok: false, stage: "open", detail: "missing", errnoValue: ENOENT
        ))
        let adapter = Hotd0gAdapter(bridge: bridge)
        do {
            _ = try await adapter.read([tone(name: "Required", optional: false)])
            XCTFail("expected originalMissing")
        } catch let error as ToneError {
            XCTAssertEqual(error, .domain(.originalMissing))
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    func testWriteThrowsOnLock() async {
        let bridge = FakeBridge(writeResult: .init(
            ok: false, stage: "write", detail: "immutable", errnoValue: EPERM
        ))
        let adapter = Hotd0gAdapter(bridge: bridge)
        let write = ToneWrite(name: "t", path: "/t", data: Data([1]), backupBeforeOverwrite: true)
        do {
            try await adapter.write([write])
            XCTFail("expected fileLocked")
        } catch let error as ToneError {
            XCTAssertEqual(error, .domain(.fileLocked))
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    func testSupportsLockingIsTrue() {
        XCTAssertTrue(Hotd0gAdapter(bridge: FakeBridge()).supportsLocking)
    }

    func testLockAndUnlockSucceed() async throws {
        let bridge = FakeBridge()
        let adapter = Hotd0gAdapter(bridge: bridge)
        try await adapter.setLocked("/tone", true)
        try await adapter.setLocked("/tone", false)
        let calls = bridge.lockCalls
        XCTAssertEqual(calls.count, 2)
        XCTAssertEqual(calls[0].0, "/tone")
        XCTAssertTrue(calls[0].1)
        XCTAssertEqual(calls[1].0, "/tone")
        XCTAssertFalse(calls[1].1)
    }

    // MARK: - Helpers

    private func tone(name: String, optional: Bool) -> ToneFile {
        ToneFile(
            name: name,
            systemPath: "/system/\(name)",
            backupName: "\(name).bak",
            resourceName: name,
            resourceExtension: "caf",
            optional: optional
        )
    }
}

/// Scripted fake for the C bridge. Values are fixed per instance; it records
/// calls so orchestration (short-circuit, ordering, lock policy) is assertable.
private struct FakeBridge: Hotd0gBridging, Sendable {
    var signingMismatch: Bool = false
    var connectResult = Hotd0gCallResult(ok: true, stage: "done", detail: "")
    var readResult = Hotd0gCallResult(ok: true, stage: "done", detail: "", data: Data([7]))
    var writeResult = Hotd0gCallResult(ok: true, stage: "done", detail: "")
    var lockResult = Hotd0gCallResult(ok: true, stage: "done", detail: "", locked: true)

    // Call journals live in a (Sendable) box so the struct stays Sendable.
    private let journal = Journal()

    var connectCount: Int { journal.connectCount }
    var readPaths: [String] { journal.readPaths }
    var lockCalls: [(String, Bool)] { journal.lockCalls }
    var resetCount: Int { journal.resetCount }

    func resetCarrier() { journal.bumpReset() }

    func connect() -> Hotd0gCallResult {
        journal.bumpConnect()
        return connectResult
    }

    func readFile(_ path: String) -> Hotd0gCallResult {
        journal.addRead(path)
        return readResult
    }

    func writeFile(_ path: String, _ data: Data) -> Hotd0gCallResult { writeResult }
    func fileFlags(_ path: String) -> Hotd0gCallResult { lockResult }

    func setFileLocked(_ path: String, _ locked: Bool) -> Hotd0gCallResult {
        journal.addLock((path, locked))
        return lockResult
    }

    func signingInfo() -> Hotd0gSigningInfo {
        Hotd0gSigningInfo(
            siriEntitlement: "absent", teamIdentifier: "TEAM",
            applicationIdentifier: signingMismatch ? "TEAM.com.other" : "TEAM.com.tonezero.app",
            bundleMismatch: signingMismatch, profilePresent: false,
            profileHasSiri: false, summary: "fake"
        )
    }
}

private final class Journal: @unchecked Sendable {
    private let lock = NSLock()
    private var _connectCount = 0
    private var _readPaths: [String] = []
    private var _lockCalls: [(String, Bool)] = []
    private var _resetCount = 0

    func bumpReset() { lock.lock(); _resetCount += 1; lock.unlock() }
    func bumpConnect() { lock.lock(); _connectCount += 1; lock.unlock() }
    func addRead(_ path: String) { lock.lock(); _readPaths.append(path); lock.unlock() }
    func addLock(_ call: (String, Bool)) { lock.lock(); _lockCalls.append(call); lock.unlock() }

    var connectCount: Int { lock.lock(); defer { lock.unlock() }; return _connectCount }
    var readPaths: [String] { lock.lock(); defer { lock.unlock() }; return _readPaths }
    var lockCalls: [(String, Bool)] { lock.lock(); defer { lock.unlock() }; return _lockCalls }
    var resetCount: Int { lock.lock(); defer { lock.unlock() }; return _resetCount }
}
