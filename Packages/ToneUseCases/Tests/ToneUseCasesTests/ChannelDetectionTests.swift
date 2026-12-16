//
//  ChannelDetectionTests.swift
//  ToneUseCases
//
//  Wizard-probe scenarios: read-only reachability check before remembering a
//  route, no device writes, Airlift gating by OS, and a zero-probe daily path.
//

import Foundation
import XCTest
import ToneCore
import ToneAccess
@testable import ToneUseCases

final class ChannelDetectionTests: XCTestCase {

    // MARK: - Hotd0g probe

    func testReadableTonesRememberHotd0gWithoutWriting() async {
        let access = MockAccess(stored: [
            TestCatalog.start.name: TestCatalog.audible,
            TestCatalog.stop.name: TestCatalog.audible2
        ])
        let store = InMemoryRouteStore()
        let diagnostics = DiagMock()

        let result = await ChannelDetection().detectHotd0g(
            files: [TestCatalog.start, TestCatalog.stop],
            hotd0g: access,
            os: ios27,
            availability: fixedAvailability(true),
            routeStore: store,
            diagnostics: diagnostics
        )

        XCTAssertEqual(result.route, AccessRoute.hotd0g)
        XCTAssertFalse(result.needsAirliftSetup)
        XCTAssertEqual(store.load().route, AccessRoute.hotd0g)
        XCTAssertEqual(store.load().lastProbe, .ready)
        // Detection is read-only: not a single tone file is written.
        XCTAssertEqual(access.events.filter { $0 == "write" }.count, 0)
    }

    func testDetectionDoesNotMutateLockedTone() async {
        let path = TestCatalog.start.systemPath
        let access = MockAccess(
            stored: [TestCatalog.start.name: TestCatalog.audible],
            lockedPaths: [path]
        )
        let result = await ChannelDetection().detectHotd0g(
            files: [TestCatalog.start],
            hotd0g: access,
            os: ios27,
            availability: fixedAvailability(true),
            routeStore: InMemoryRouteStore(),
            diagnostics: DiagMock()
        )

        XCTAssertEqual(result.route, .hotd0g, "a locked file must not fail a read-only probe")
        XCTAssertTrue(access.locked(path), "detection never touches the lock flag")
        XCTAssertFalse(access.events.contains("unlock:\(path)"))
        XCTAssertFalse(access.events.contains("lock:\(path)"))
    }

    func testProbeSignatureMismatchSuggestsAirliftWhenOSAllows() async {
        let access = MockAccess(stored: [:])
        access.probeResult = .signatureMismatch
        let store = InMemoryRouteStore()
        let result = await ChannelDetection().detectHotd0g(
            files: [TestCatalog.start],
            hotd0g: access,
            os: ios27,
            availability: fixedAvailability(true),
            routeStore: store,
            diagnostics: DiagMock()
        )

        XCTAssertEqual(result.route, AccessRoute.none)
        XCTAssertTrue(result.needsAirliftSetup)
        XCTAssertEqual(result.failureCode, "signatureMismatch")
        XCTAssertEqual(store.load().route, AccessRoute.none)
    }

    func testProbeFailureOnPatchedOSDoesNotSuggestAirlift() async {
        let access = MockAccess(stored: [:])
        access.probeResult = .signatureMismatch
        let result = await ChannelDetection().detectHotd0g(
            files: [TestCatalog.start],
            hotd0g: access,
            os: ios27,
            availability: fixedAvailability(false),
            routeStore: InMemoryRouteStore(),
            diagnostics: DiagMock()
        )

        XCTAssertEqual(result.route, AccessRoute.none)
        XCTAssertFalse(result.needsAirliftSetup)
    }

    func testUnreadableToneFailsDetection() async {
        // A required tone with no bytes means the extension does not cover the
        // files — the channel must not be remembered.
        let access = MockAccess(stored: [:])
        let store = InMemoryRouteStore()

        let result = await ChannelDetection().detectHotd0g(
            files: [TestCatalog.start],
            hotd0g: access,
            os: ios27,
            availability: fixedAvailability(true),
            routeStore: store,
            diagnostics: DiagMock()
        )

        XCTAssertEqual(result.route, AccessRoute.none)
        XCTAssertEqual(result.failureCode, "originalMissing")
        XCTAssertEqual(store.load().route, AccessRoute.none)
    }

    func testReadFailureFailsDetection() async {
        let access = MockAccess(stored: [TestCatalog.start.name: TestCatalog.audible])
        access.readError = NSError(domain: "test", code: 1)
        let result = await ChannelDetection().detectHotd0g(
            files: [TestCatalog.start],
            hotd0g: access,
            os: ios27,
            availability: fixedAvailability(true),
            routeStore: InMemoryRouteStore(),
            diagnostics: DiagMock()
        )

        XCTAssertEqual(result.route, AccessRoute.none)
        XCTAssertEqual(result.failureCode, "readFailed")
    }

    func testCanonicalProbeFailureCodesPassThrough() async {
        for (reason, expected) in [
            ("carrierMissing", "carrierMissing"),
            ("libraryRefused", "libraryRefused"),
            ("serviceUnavailable", "serviceUnavailable"),
            ("serviceStuck", "serviceStuck"),
        ] {
            let access = MockAccess(stored: [:])
            access.probeResult = .unavailable(reason: reason)
            let store = InMemoryRouteStore()
            let result = await ChannelDetection().detectHotd0g(
                files: [TestCatalog.start],
                hotd0g: access,
                os: ios27,
                availability: fixedAvailability(true),
                routeStore: store,
                diagnostics: DiagMock()
            )
            XCTAssertEqual(result.route, AccessRoute.none)
            XCTAssertEqual(result.failureCode, expected)
            XCTAssertTrue(result.needsAirliftSetup)
            XCTAssertEqual(store.load().route, AccessRoute.none)
        }
    }

    func testUnknownProbeReasonStaysNamespaced() async {
        let access = MockAccess(stored: [:])
        access.probeResult = .unavailable(reason: "timeout")
        let result = await ChannelDetection().detectHotd0g(
            files: [TestCatalog.start],
            hotd0g: access,
            os: ios27,
            availability: fixedAvailability(true),
            routeStore: InMemoryRouteStore(),
            diagnostics: DiagMock()
        )
        XCTAssertEqual(result.failureCode, "probeUnavailable:timeout")
    }

    func testFailureClassificationIsIndependentOfOSVersion() async {
        let access = MockAccess(stored: [:])
        access.probeResult = .unavailable(reason: "carrierMissing")
        let oldOS = OSVersionSnapshot(major: 18, minor: 7, patch: 8, build: "22H730")
        let result = await ChannelDetection().detectHotd0g(
            files: [TestCatalog.start],
            hotd0g: access,
            os: oldOS,
            availability: fixedAvailability(true),
            routeStore: InMemoryRouteStore(),
            diagnostics: DiagMock()
        )
        XCTAssertEqual(result.failureCode, "carrierMissing",
                       "the probe result, not the version number, names the failure")
        XCTAssertEqual(result.route, .none)
    }

    // MARK: - Confirm / reset

    func testConfirmAirliftPersistsRoute() {
        let store = InMemoryRouteStore()
        let result = ChannelDetection().confirmAirlift(
            routeStore: store, diagnostics: DiagMock()
        )
        XCTAssertEqual(result.route, AccessRoute.airlift)
        XCTAssertEqual(store.load().route, AccessRoute.airlift)
        XCTAssertEqual(store.load().lastProbe, .ready)
    }

    func testResetForgetsRoute() {
        let store = InMemoryRouteStore(
            initial: .init(route: .hotd0g, lastProbe: .ready)
        )
        ChannelDetection().reset(routeStore: store)
        XCTAssertEqual(store.load().route, AccessRoute.none)
    }

    // MARK: - Daily path: zero probe

    func testDailyProviderUsesRememberedRouteWithoutProbing() async throws {
        let access = MockAccess(stored: [:])
        let store = InMemoryRouteStore(
            initial: .init(route: .hotd0g, lastProbe: .ready)
        )
        let coordinator = ChannelCoordinator(adapters: [.hotd0g: access])
        let provider = RouteAccessProvider(routes: store, coordinator: coordinator)

        XCTAssertEqual(provider.snapshot().route, .hotd0g)
        let resolved = try provider.access(for: .hotd0g)
        XCTAssertEqual(resolved.kind, .hotd0g)
        // No probe call happened: MockAccess records probes in events.
        XCTAssertFalse(access.events.contains { $0.hasPrefix("probe") })
    }

    func testDailyProviderRejectsNoneAndMismatch() {
        let access = MockAccess(stored: [:])
        let coordinator = ChannelCoordinator(adapters: [.hotd0g: access])

        let noneStore = InMemoryRouteStore(
            initial: .init(route: .none, lastProbe: .unavailable(reason: "x"))
        )
        XCTAssertThrowsError(
            try RouteAccessProvider(routes: noneStore, coordinator: coordinator).access(for: .none)
        ) { error in
            XCTAssertEqual(error as? ToneError, .domain(.routeUnavailable))
        }

        let hotd0gStore = InMemoryRouteStore(
            initial: .init(route: .hotd0g, lastProbe: .ready)
        )
        XCTAssertThrowsError(
            try RouteAccessProvider(routes: hotd0gStore, coordinator: coordinator).access(for: .airlift)
        )
    }

    // MARK: - Helpers

    private var ios27: OSVersionSnapshot {
        .init(major: 27, minor: 0, patch: 1, build: "24B5089g")
    }

    private func fixedAvailability(_ value: Bool) -> FixedAvailability {
        FixedAvailability(value: value)
    }
}

private struct FixedAvailability: AirliftAvailabilityChecking {
    let value: Bool
    func isAirliftAvailable(major: Int, minor: Int, patch: Int, build: String?) -> Bool { value }
}
