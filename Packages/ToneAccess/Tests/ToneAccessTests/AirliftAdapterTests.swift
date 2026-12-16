//
//  AirliftAdapterTests.swift
//  ToneAccess
//
//  Mac-runnable coverage of the Airlift channel: probe branches, batch-read
//  fallback, error classification, capability difference (no locking).
//

import Foundation
import XCTest
import ToneCore
@testable import ToneAccess

final class AirliftAdapterTests: XCTestCase {

    // MARK: - FFI mapping

    func testFFICodeZeroIsSuccess() {
        let result = AirliftCallResult.from(code: 0, reason: nil)
        if case .success = result {} else { XCTFail("code 0 must be success") }
    }

    func testFFIErrorClassifiesPairingAndTunnel() {
        XCTAssertEqual(
            AirliftCallResult.classify(reason: "no pairing file found"),
            .environment(.needsPairing)
        )
        XCTAssertEqual(
            AirliftCallResult.classify(reason: "RSD tunnel timeout"),
            .transport(.tunnelDown)
        )
        XCTAssertEqual(
            AirliftCallResult.classify(reason: "connection refused"),
            .transport(.tunnelDown)
        )
        XCTAssertEqual(
            AirliftCallResult.classify(reason: "some native detail"),
            .environment(.unrecognizedResponse)
        )
    }

    func testBatchJSONDecodeAndPartialFailure() {
        let json = """
        [{"ok":"\(Data("abc".utf8).base64EncodedString())"},{"error":"not found"}]
        """
        let entries = AirliftBatchReply.decode(json, expectedCount: 2)
        XCTAssertEqual(entries?.count, 2)
        guard let entries else { return }
        if case .data(let data) = entries[0] {
            XCTAssertEqual(data, Data("abc".utf8))
        } else {
            XCTFail("first entry should decode")
        }
        if case .failure(let reason) = entries[1] {
            XCTAssertEqual(reason, "not found")
        } else {
            XCTFail("second entry should be a failure")
        }
    }

    func testBatchJSONWithWrongCountIsRejected() {
        let json = #"[{"ok":"YQ=="}]"#
        XCTAssertNil(AirliftBatchReply.decode(json, expectedCount: 2))
    }

    // MARK: - Live environment

    func testPrepareRunsBeforeEverySession() async throws {
        // The native transport must be re-seeded with the current host
        // candidates before each paired read/write; 3.0 briefly dropped the
        // 2.1.6 sync call and the core kept stale dial targets.
        final class Counter: @unchecked Sendable { var value = 0 }
        let counter = Counter()
        let bridge = FakeAirliftBridge(
            batch: [.success(Data("abc".utf8))],
            writeResult: .success(Data())
        )
        let adapter = AirliftAdapter(
            bridge: bridge,
            environment: .init(pairingPath: "/docs/aircard_pairing.plist", tunnelActive: true),
            prepare: { counter.value += 1 }
        )
        _ = try await adapter.read([toneFile(name: "A.caf", path: "/tones/A.caf")])
        try await adapter.write([
            ToneWrite(name: "A.caf", path: "/tones/A.caf", data: Data("x".utf8), backupBeforeOverwrite: false)
        ])
        XCTAssertEqual(counter.value, 2)
    }

    func testProbeSeesPairingImportWithoutRebuild() async {
        // The adapter must read the current environment on every probe, so
        // importing a pairing file takes effect at once. The app-layer tunnel
        // flag is only a UI hint — the native transport opens its own tunnel —
        // so probe goes ready as soon as a pairing file exists.
        let state = LiveEnvState()
        let environment = AirliftEnvironment(
            pairingPath: { state.pairing },
            tunnelActive: { state.tunnel }
        )
        let adapter = makeAdapter(environment: environment)

        var probe = await adapter.probe()
        XCTAssertEqual(probe, .needsPairing)

        state.pairing = "/docs/aircard_pairing.plist"
        probe = await adapter.probe()
        XCTAssertEqual(probe, .ready, "pairing present is enough; tunnel flag is not a gate")
    }

    // MARK: - Probe branches

    func testProbeNeedsPairingWhenNoPairingPath() async {
        let adapter = makeAdapter(environment: .init(pairingPath: nil, tunnelActive: true))
        let probe = await adapter.probe()
        XCTAssertEqual(probe, .needsPairing)
    }

    func testProbeReadyWhenPairingExistsRegardlessOfTunnelFlag() async {
        // The app-layer tunnel flag is a wizard UI hint, not an availability
        // gate: a device log showed airlift reading/writing successfully while
        // this flag was false. Reachability is proven by read(), not probe().
        let adapter = makeAdapter(environment: .init(pairingPath: "/docs/aircard_pairing.plist", tunnelActive: false))
        let probe = await adapter.probe()
        XCTAssertEqual(probe, .ready)
    }

    func testProbeReadyWhenBothPresent() async {
        let adapter = makeAdapter(environment: .init(pairingPath: "/docs/aircard_pairing.plist", tunnelActive: true))
        let probe = await adapter.probe()
        XCTAssertEqual(probe, .ready)
    }

    // MARK: - Capability difference: no locking

    func testSupportsLockingIsFalse() {
        let adapter = makeAdapter()
        XCTAssertFalse(adapter.supportsLocking)
        XCTAssertEqual(adapter.kind, .airlift)
    }

    func testSetLockedThrowsLockingUnsupported() async {
        let adapter = makeAdapter()
        do {
            try await adapter.setLocked("/tone", true)
            XCTFail("Airlift must not support locking")
        } catch let error as CapabilityError {
            XCTAssertEqual(error, .lockingUnsupported)
        } catch {
            XCTFail("unexpected error type: \(error)")
        }
        let locked = await adapter.isLocked("/tone")
        XCTAssertFalse(locked)
    }

    // MARK: - Read: batch with per-entry fallback

    func testReadUsesBatchThenFallsBackForFailedEntry() async throws {
        let fileA = toneFile(name: "start.m4a", path: "/tone/start.m4a")
        let fileB = toneFile(name: "stop.caf", path: "/tone/stop.caf")
        let bridge = FakeAirliftBridge(
            batch: [.success(Data("A".utf8)), .entryFailure(reason: "not found")],
            singles: ["/tone/stop.caf": .success(Data("B".utf8))]
        )
        let adapter = makeAdapter(bridge: bridge)

        let result = try await adapter.read([fileA, fileB])
        XCTAssertEqual(result["start.m4a"], Data("A".utf8))
        XCTAssertEqual(result["stop.caf"], Data("B".utf8))
        XCTAssertEqual(bridge.batchCalls, 1)
        XCTAssertEqual(bridge.singlePaths, ["/tone/stop.caf"])
    }

    func testReadFallsBackToSingleWhenBatchUnavailable() async throws {
        let file = toneFile(name: "start.m4a", path: "/tone/start.m4a")
        let bridge = FakeAirliftBridge(batch: nil, singles: ["/tone/start.m4a": .success(Data("X".utf8))])
        let adapter = makeAdapter(bridge: bridge)

        let result = try await adapter.read([file])
        XCTAssertEqual(result["start.m4a"], Data("X".utf8))
        XCTAssertEqual(bridge.batchCalls, 1)
        XCTAssertEqual(bridge.singlePaths, ["/tone/start.m4a"])
    }

    func testReadOptionalMissingIsSkipped() async throws {
        let file = toneFile(name: "optional.caf", path: "/tone/optional.caf", optional: true)
        let bridge = FakeAirliftBridge(
            batch: nil,
            singles: ["/tone/optional.caf": .failure(.domain(.originalMissing))]
        )
        let adapter = makeAdapter(bridge: bridge)

        let result = try await adapter.read([file])
        XCTAssertTrue(result.isEmpty)
    }

    func testReadRequiredMissingThrows() async {
        let file = toneFile(name: "required.caf", path: "/tone/required.caf")
        let bridge = FakeAirliftBridge(
            batch: nil,
            singles: ["/tone/required.caf": .failure(.domain(.originalMissing))]
        )
        let adapter = makeAdapter(bridge: bridge)
        do {
            _ = try await adapter.read([file])
            XCTFail("required tone must not be silently skipped")
        } catch let error as ToneError {
            XCTAssertEqual(error, .domain(.originalMissing))
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    // MARK: - Write

    func testWritePassesNameAndDataToBridge() async throws {
        let bridge = FakeAirliftBridge()
        let adapter = makeAdapter(bridge: bridge)
        let payload = ToneWrite(
            name: "start.m4a", path: "/tone/start.m4a",
            data: Data("silence".utf8), backupBeforeOverwrite: true
        )
        try await adapter.write([payload])
        XCTAssertEqual(bridge.writeCalls.count, 1)
        XCTAssertEqual(bridge.writeCalls.first?.name, "start.m4a")
        XCTAssertEqual(bridge.writeCalls.first?.data, Data("silence".utf8))
    }

    func testWriteFailureMapsToDomainError() async {
        let bridge = FakeAirliftBridge(writeResult: .failure(.domain(.verificationMismatch)))
        let adapter = makeAdapter(bridge: bridge)
        let payload = ToneWrite(
            name: "start.m4a", path: "/tone/start.m4a",
            data: Data("x".utf8), backupBeforeOverwrite: false
        )
        do {
            try await adapter.write([payload])
            XCTFail("write failure must propagate")
        } catch let error as ToneError {
            XCTAssertEqual(error, .domain(.verificationMismatch))
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    // MARK: - Helpers

    private func toneFile(name: String, path: String, optional: Bool = false) -> ToneFile {
        ToneFile(
            name: name, systemPath: path, backupName: name,
            resourceName: name, resourceExtension: (name as NSString).pathExtension,
            optional: optional
        )
    }

    private func makeAdapter(
        bridge: FakeAirliftBridge = FakeAirliftBridge(),
        environment: AirliftEnvironment = .init(
            pairingPath: "/docs/aircard_pairing.plist", tunnelActive: true
        )
    ) -> AirliftAdapter {
        AirliftAdapter(bridge: bridge, environment: environment)
    }
}

/// Mutable, sendable holder so the live readers can be flipped mid-test.
private final class LiveEnvState: @unchecked Sendable {
    var pairing: String? = nil
    var tunnel = false
}

// MARK: - Fake bridge

private final class FakeAirliftBridge: AirliftBridging, @unchecked Sendable {
    var batch: [AirliftCallResult]?
    var singles: [String: AirliftCallResult] = [:]
    var writeResult: AirliftCallResult = .success(Data())
    private(set) var batchCalls = 0
    private(set) var singlePaths: [String] = []
    private(set) var writeCalls: [(name: String, data: Data)] = []

    init(
        batch: [AirliftCallResult]? = [],
        singles: [String: AirliftCallResult] = [:],
        writeResult: AirliftCallResult = .success(Data())
    ) {
        self.batch = batch
        self.singles = singles
        self.writeResult = writeResult
    }

    func read(path: String, pairingPath: String) async -> AirliftCallResult {
        singlePaths.append(path)
        return singles[path] ?? .failure(.domain(.originalMissing))
    }

    func readBatch(paths: [String], pairingPath: String) async -> [AirliftCallResult]? {
        batchCalls += 1
        return batch
    }

    func write(files: [(name: String, data: Data)], pairingPath: String) async -> AirliftCallResult {
        writeCalls = files
        return writeResult
    }
}
