//
//  ChannelDetectionTests.swift
//  ToneUseCases
//
//  Wizard-probe scenarios: full business verification before remembering a
//  route, rollback on failure, Airlift gating by OS, and a zero-probe daily
//  path. Mirrors the acceptance演练 in the implementation plan.
//

import Foundation
import XCTest
import ToneCore
import ToneAccess
@testable import ToneUseCases

final class ChannelDetectionTests: XCTestCase {

    // MARK: - Hotd0g probe

    func testFullBusinessPassRemembersHotd0g() async {
        let access = MockAccess(stored: [
            TestCatalog.start.name: TestCatalog.audible,
            TestCatalog.stop.name: TestCatalog.audible2
        ])
        let services = successfulServices()
        let store = InMemoryRouteStore()
        let diagnostics = DiagMock()

        let result = await ChannelDetection().detectHotd0g(
            files: [TestCatalog.start, TestCatalog.stop],
            hotd0g: access,
            services: services,
            settings: plainSettings(),
            os: ios27,
            availability: fixedAvailability(true),
            routeStore: store,
            diagnostics: diagnostics
        )

        XCTAssertEqual(result.route, AccessRoute.hotd0g)
        XCTAssertFalse(result.needsAirliftSetup)
        XCTAssertEqual(store.load().route, AccessRoute.hotd0g)
        XCTAssertEqual(store.load().lastProbe, .ready)
        XCTAssertEqual(access.events.filter { $0 == "write" }.count, 1)
    }

    func testProbeSignatureMismatchSuggestsAirliftWhenOSAllows() async {
        let access = MockAccess(stored: [:])
        access.probeResult = .signatureMismatch
        let store = InMemoryRouteStore()
        let result = await ChannelDetection().detectHotd0g(
            files: [TestCatalog.start],
            hotd0g: access,
            services: successfulServices(),
            settings: plainSettings(),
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
            services: successfulServices(),
            settings: plainSettings(),
            os: ios27,
            availability: fixedAvailability(false),
            routeStore: InMemoryRouteStore(),
            diagnostics: DiagMock()
        )

        XCTAssertEqual(result.route, AccessRoute.none)
        XCTAssertFalse(result.needsAirliftSetup)
    }

    func testWriteFailureRollsBackOriginals() async {
        let original = TestCatalog.audible
        let access = MockAccess(stored: [TestCatalog.start.name: original])
        access.failWritesOnce = true
        let store = InMemoryRouteStore()

        let result = await ChannelDetection().detectHotd0g(
            files: [TestCatalog.start],
            hotd0g: access,
            services: successfulServices(),
            settings: plainSettings(),
            os: ios27,
            availability: fixedAvailability(true),
            routeStore: store,
            diagnostics: DiagMock()
        )

        XCTAssertEqual(result.route, AccessRoute.none)
        XCTAssertEqual(result.failureCode, "writeFailed")
        // The rollback write restored the audible original.
        XCTAssertEqual(access.stored[TestCatalog.start.name], original)
    }

    func testVerifyFailureRestoresOriginals() async {
        let original = TestCatalog.audible
        let access = MockAccess(stored: [TestCatalog.start.name: original])
        // Read-back returns the audible original after the write: verification
        // cannot confirm silence, so the probe must fail and restore.
        let services = SilenceService()
        // The write succeeds but the read-back returns the original bytes —
        // different from what was written and not silent — so verification
        // fails and the probe must roll back.
        access.readOverride = [TestCatalog.start.name: original]

        let result = await ChannelDetection().detectHotd0g(
            files: [TestCatalog.start],
            hotd0g: access,
            services: services,
            settings: plainSettings(),
            os: ios27,
            availability: fixedAvailability(true),
            routeStore: InMemoryRouteStore(),
            diagnostics: DiagMock()
        )

        XCTAssertEqual(result.route, AccessRoute.none)
        XCTAssertEqual(result.failureCode, "verifyFailed")
        XCTAssertEqual(access.stored[TestCatalog.start.name], original)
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

    private func plainSettings() -> SettingsSnapshot {
        .init(mode: .original, maximumSeconds: 0, lockEnabled: false, osBuild: "", language: "en")
    }

    private func successfulServices() -> SilenceService {
        let service = SilenceService()
        return service
    }
}

private struct FixedAvailability: AirliftAvailabilityChecking {
    let value: Bool
    func isAirliftAvailable(major: Int, minor: Int, patch: Int, build: String?) -> Bool { value }
}
