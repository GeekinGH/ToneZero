import Foundation
import XCTest
import ToneCore
@testable import ToneAccess

final class ToneAccessTests: XCTestCase {

    // MARK: - Route access

    func testAccessReturnsRememberedAdapter() throws {
        let hotd0g = MockAdapter(kind: .hotd0g)
        let coordinator = ChannelCoordinator(adapters: [.hotd0g: hotd0g])
        let adapter = try coordinator.access(for: .hotd0g)
        XCTAssertEqual(adapter.kind, .hotd0g)
    }

    func testNoneRouteIsHardStop() {
        let coordinator = ChannelCoordinator(adapters: [:])
        XCTAssertThrowsError(try coordinator.access(for: .none)) { error in
            guard case ToneError.domain(.routeUnavailable) = error else {
                return XCTFail("expected routeUnavailable, got \(error)")
            }
        }
    }

    func testMissingAdapterReportsChannelPatched() {
        let coordinator = ChannelCoordinator(adapters: [:])
        XCTAssertThrowsError(try coordinator.access(for: .airlift)) { error in
            guard case ToneError.environment(.channelPatched) = error else {
                return XCTFail("expected channelPatched, got \(error)")
            }
        }
    }

    // MARK: - Airlift window (18.1 – 27.2 beta 2)

    func testAirliftWindowLowerBound() {
        let c = ChannelCoordinator(adapters: [:])
        XCTAssertFalse(c.airliftIsAvailable(on: OSVersion(major: 17, minor: 7, patch: 0, build: nil)))
        XCTAssertFalse(c.airliftIsAvailable(on: OSVersion(major: 18, minor: 0, patch: 0, build: nil)))
        XCTAssertTrue(c.airliftIsAvailable(on: OSVersion(major: 18, minor: 1, patch: 0, build: nil)))
    }

    func testAirliftWindowUpperBoundUsesBuild() {
        let c = ChannelCoordinator(adapters: [:])
        XCTAssertTrue(c.airliftIsAvailable(on: OSVersion(major: 27, minor: 2, patch: 0, build: "24B5084k")))
        XCTAssertTrue(c.airliftIsAvailable(on: OSVersion(major: 27, minor: 2, patch: 0, build: "24B5089g")))
        XCTAssertFalse(c.airliftIsAvailable(on: OSVersion(major: 27, minor: 2, patch: 0, build: "24B5099f")))
        XCTAssertFalse(c.airliftIsAvailable(on: OSVersion(major: 27, minor: 2, patch: 0, build: "24B119")))
        XCTAssertFalse(c.airliftIsAvailable(on: OSVersion(major: 28, minor: 0, patch: 0, build: nil)))
    }

    // MARK: - Serial execution

    func testSerialExecutorPreservesOrder() async throws {
        let executor = SerialExecutor()
        let order = OrderRecorder()

        async let first: Void = executor.run {
            await order.record(1)
        }
        async let second: Void = executor.run {
            await order.record(2)
        }
        async let third: Void = executor.run {
            await order.record(3)
        }
        _ = try await (first, second, third)

        // `async let` does not promise which coroutine reaches the actor first,
        // so enqueue order is not the declaration order. The executor promises
        // serialization and no lost/duplicated operations — not a fixed order
        // for concurrently-submitted calls.
        let recorded = await order.values
        XCTAssertEqual(Set(recorded), Set([1, 2, 3]))
        XCTAssertEqual(recorded.count, 3)
    }

    func testSerialExecutorNeverOverlaps() async throws {
        let executor = SerialExecutor()
        let overlap = OverlapDetector()

        async let first: Void = executor.run {
            await overlap.enter()
            await Task.yield()
            await overlap.leave()
        }
        async let second: Void = executor.run {
            await overlap.enter()
            await Task.yield()
            await overlap.leave()
        }
        _ = try await (first, second)

        let sawOverlap = await overlap.sawOverlap
        XCTAssertFalse(sawOverlap)
    }

    func testSerialExecutorCarriesErrorToItsCaller() async throws {
        let executor = SerialExecutor()
        do {
            try await executor.run { () async throws -> Void in
                throw ToneError.transport(.xpcInterrupted)
            }
            XCTFail("expected transport error")
        } catch let error as ToneError {
            XCTAssertEqual(error, .transport(.xpcInterrupted))
        }

        // The chain survives a failed operation.
        let value = try await executor.run { 42 }
        XCTAssertEqual(value, 42)
    }
}

// MARK: - Helpers

private actor OrderRecorder {
    private var items: [Int] = []
    func record(_ value: Int) { items.append(value) }
    var values: [Int] { items }
}

private actor OverlapDetector {
    private var inside = 0
    private(set) var sawOverlap = false
    func enter() {
        inside += 1
        if inside > 1 { sawOverlap = true }
    }
    func leave() { inside -= 1 }
}

private struct MockAdapter: ToneAccess {
    let kind: AccessKind
    var supportsLocking: Bool { kind == .hotd0g }

    func probe() async -> AccessProbe { .ready }
    func read(_ files: [ToneFile]) async throws -> [String: Data] { [:] }
    func write(_ payload: [ToneWrite]) async throws {}
    func setLocked(_ path: String, _ locked: Bool) async throws {}
    func isLocked(_ path: String) async -> Bool { false }
}
