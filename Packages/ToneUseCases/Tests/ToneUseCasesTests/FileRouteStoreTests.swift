import Foundation
import XCTest
import ToneCore
@testable import ToneUseCases

final class FileRouteStoreTests: XCTestCase {

    private var directory: URL!

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory
            .appending(path: "tonezero-route-\(UUID().uuidString)", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    func testFirstLaunchReturnsUnsetSnapshot() {
        let store = FileRouteStore(directory: directory)
        let snapshot = store.load()
        XCTAssertEqual(snapshot.route, .none)
        XCTAssertFalse(snapshot.isUsable)
    }

    func testSaveThenLoadRoundTripsDirectRoute() {
        let store = FileRouteStore(directory: directory)
        store.save(AccessSnapshot(route: .hotd0g, lastProbe: .ready))
        let loaded = store.load()
        XCTAssertEqual(loaded.route, .hotd0g)
        XCTAssertEqual(loaded.lastProbe, .ready)
        XCTAssertTrue(loaded.isUsable)
    }

    func testSaveThenLoadRoundTripsPairedRoute() {
        let store = FileRouteStore(directory: directory)
        store.save(AccessSnapshot(route: .airlift, lastProbe: .ready))
        let loaded = store.load()
        XCTAssertEqual(loaded.route, .airlift)
        XCTAssertTrue(loaded.isUsable)
    }

    func testUnavailableProbeReasonSurvivesRoundTrip() {
        let store = FileRouteStore(directory: directory)
        store.save(AccessSnapshot(route: .none, lastProbe: .unavailable(reason: "no channel")))
        let loaded = store.load()
        XCTAssertEqual(loaded.lastProbe, .unavailable(reason: "no channel"))
        XCTAssertFalse(loaded.isUsable)
    }

    func testAllProbeKindsRoundTrip() {
        let probes: [AccessProbe] = [
            .ready,
            .unavailable(reason: "timeout"),
            .signatureMismatch,
            .needsPairing,
            .tunnelDown,
        ]
        let store = FileRouteStore(directory: directory)
        for probe in probes {
            store.save(AccessSnapshot(route: .hotd0g, lastProbe: probe))
            XCTAssertEqual(store.load().lastProbe, probe, "probe \(probe) must round-trip")
        }
    }

    func testCorruptFileFallsBackToUnset() {
        let store = FileRouteStore(directory: directory)
        let file = directory.appending(path: "AccessRoute.json")
        try? "not json".write(to: file, atomically: true, encoding: .utf8)
        let loaded = store.load()
        XCTAssertEqual(loaded.route, .none)
        XCTAssertFalse(loaded.isUsable)
    }

    func testOverwriteReplacesOldRoute() {
        let store = FileRouteStore(directory: directory)
        store.save(AccessSnapshot(route: .hotd0g, lastProbe: .ready))
        store.save(AccessSnapshot(route: .airlift, lastProbe: .ready))
        XCTAssertEqual(store.load().route, .airlift)
    }

    func testPersistsAcrossStoreInstances() {
        FileRouteStore(directory: directory)
            .save(AccessSnapshot(route: .hotd0g, lastProbe: .ready))
        // A fresh instance simulates a new app launch reading the same file.
        let afterLaunch = FileRouteStore(directory: directory).load()
        XCTAssertEqual(afterLaunch.route, .hotd0g)
        XCTAssertTrue(afterLaunch.isUsable)
    }
}
