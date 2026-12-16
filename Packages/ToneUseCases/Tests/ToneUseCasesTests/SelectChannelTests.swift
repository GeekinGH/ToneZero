import XCTest
import ToneCore
import ToneAccess
@testable import ToneUseCases

final class SelectChannelTests: XCTestCase {
    /// A coordinator with one adapter whose probe/read can be configured.
    private func coordinator(
        route: AccessRoute = .hotd0g,
        probe: AccessProbe = .ready,
        read: [String: Data]? = nil,
        readError: Error? = nil
    ) throws -> (ChannelCoordinator, MockAccess) {
        let access = MockAccess(kind: route == .airlift ? .airlift : .hotd0g, stored: read ?? [:])
        access.probeResult = probe
        access.readError = readError
        let other = MockAccess(kind: route == .airlift ? .hotd0g : .airlift)
        let adapters: [AccessKind: MockAccess] = route == .airlift
            ? [.airlift: access, .hotd0g: other]
            : [.hotd0g: access, .airlift: other]
        return (ChannelCoordinator(adapters: adapters), access)
    }

    func testReadyChannelWithReadableTonesIsRemembered() async throws {
        let store = InMemoryRouteStore()
        let (coordinator, _) = try coordinator(read: [
            TestCatalog.start.name: TestCatalog.audible,
            TestCatalog.stop.name: TestCatalog.audible2,
        ])
        let result = await SelectChannel().run(
            route: .hotd0g, coordinator: coordinator, files: TestCatalog.files,
            routeStore: store, diagnostics: DiagMock()
        )
        XCTAssertEqual(result.outcome, .selected)
        XCTAssertEqual(result.filesRead, 2)
        XCTAssertEqual(store.load().route, .hotd0g)
        XCTAssertEqual(store.load().lastProbe, .ready)
    }

    func testProbeFailureLeavesRouteUnchanged() async throws {
        let store = InMemoryRouteStore(initial: .init(route: .hotd0g, lastProbe: .ready))
        let (coordinator, _) = try coordinator(route: .airlift, probe: .needsPairing)
        let result = await SelectChannel().run(
            route: .airlift, coordinator: coordinator, files: TestCatalog.files,
            routeStore: store, diagnostics: DiagMock()
        )
        XCTAssertEqual(result.outcome, .probeFailed)
        XCTAssertEqual(result.failureCode, "needsPairing")
        // The previously working route is not disturbed by a failed test.
        XCTAssertEqual(store.load().route, .hotd0g)
    }

    func testCanonicalDirectFailureKeepsExistingRoute() async throws {
        let store = InMemoryRouteStore(initial: .init(route: .hotd0g, lastProbe: .ready))
        let (coordinator, _) = try coordinator(
            probe: .unavailable(reason: "libraryRefused")
        )
        let result = await SelectChannel().run(
            route: .hotd0g, coordinator: coordinator, files: TestCatalog.files,
            routeStore: store, diagnostics: DiagMock()
        )
        XCTAssertEqual(result.outcome, .probeFailed)
        XCTAssertEqual(result.failureCode, "libraryRefused")
        XCTAssertEqual(store.load().route, .hotd0g)
    }

    func testReadFailureDoesNotSelectChannel() async throws {
        let store = InMemoryRouteStore()
        let (coordinator, _) = try coordinator(readError: MockAccess.MockError.injected)
        let result = await SelectChannel().run(
            route: .hotd0g, coordinator: coordinator, files: TestCatalog.files,
            routeStore: store, diagnostics: DiagMock()
        )
        XCTAssertEqual(result.outcome, .readFailed)
        XCTAssertEqual(result.failureCode, "readFailed")
        XCTAssertEqual(store.load().route, .none)
    }

    func testReadFailureKeepsConcreteCause() async throws {
        // A tunnel failure during the read is reported as tunnelDown, not a
        // generic readFailed, so the switch UI can point at loopback settings.
        let store = InMemoryRouteStore(initial: .init(route: .hotd0g, lastProbe: .ready))
        let (coordinator, _) = try coordinator(
            route: .airlift, readError: ToneError.transport(.tunnelDown)
        )
        let result = await SelectChannel().run(
            route: .airlift, coordinator: coordinator, files: TestCatalog.files,
            routeStore: store, diagnostics: DiagMock()
        )
        XCTAssertEqual(result.outcome, .readFailed)
        XCTAssertEqual(result.failureCode, "tunnelDown")
        XCTAssertEqual(store.load().route, .hotd0g)
    }

    func testMissingRequiredToneDoesNotSelectChannel() async throws {
        let store = InMemoryRouteStore()
        let (coordinator, _) = try coordinator(read: [
            TestCatalog.start.name: TestCatalog.audible,
        ])
        let result = await SelectChannel().run(
            route: .hotd0g, coordinator: coordinator, files: TestCatalog.files,
            routeStore: store, diagnostics: DiagMock()
        )
        XCTAssertEqual(result.outcome, .unreadable)
        XCTAssertEqual(result.filesRead, 1)
        XCTAssertEqual(store.load().route, .none)
    }

    func testNoneRouteIsRejected() async throws {
        let store = InMemoryRouteStore()
        let (coordinator, _) = try coordinator()
        let result = await SelectChannel().run(
            route: .none, coordinator: coordinator, files: TestCatalog.files,
            routeStore: store, diagnostics: DiagMock()
        )
        XCTAssertEqual(result.outcome, .probeFailed)
        XCTAssertEqual(result.failureCode, "invalidRoute")
    }
}
