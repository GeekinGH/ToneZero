import Foundation
import XCTest
@testable import ToneCore

final class ToneCoreTests: XCTestCase {

    // MARK: - Probes

    func testProbeStatesAreEquatable() {
        XCTAssertEqual(AccessProbe.ready, .ready)
        XCTAssertEqual(AccessProbe.unavailable(reason: "x"), .unavailable(reason: "x"))
        XCTAssertNotEqual(AccessProbe.signatureMismatch, .needsPairing)
        XCTAssertNotEqual(AccessProbe.tunnelDown, .needsPairing)
    }

    // MARK: - Errors

    func testErrorCarriesStructuredCause() {
        let error = ToneError.environment(.signatureMismatch)
        guard case .environment(let reason) = error else {
            return XCTFail("wrong category")
        }
        XCTAssertEqual(reason, .signatureMismatch)
    }

    func testErrorsInDifferentCategoriesAreNotEqual() {
        XCTAssertNotEqual(
            ToneError.domain(.verificationMismatch),
            ToneError.environment(.channelPatched)
        )
    }

    // MARK: - Tone files

    func testOriginalExtensionComesFromFileName() {
        let file = ToneFile(
            name: "StartDisclosureWithTone.m4a",
            systemPath: "/var/mobile/Library/CallServices/Greetings/default/StartDisclosureWithTone.m4a",
            backupName: "StartDisclosureWithTone.m4a",
            resourceName: "ToneZeroStartSilence",
            resourceExtension: "m4a",
            optional: false
        )
        XCTAssertEqual(file.originalExtension, "m4a")
    }

    // MARK: - Port conformance

    func testMockAdapterSatisfiesPort() async {
        let adapter = MockToneAccess()
        let probe = await adapter.probe()
        XCTAssertEqual(adapter.kind, .hotd0g)
        XCTAssertTrue(adapter.supportsLocking)
        XCTAssertEqual(probe, .ready)
    }

    func testAirliftAdapterCannotLock() async {
        let adapter = MockToneAccess(kind: .airlift, supportsLocking: false)
        XCTAssertFalse(adapter.supportsLocking)
        do {
            try await adapter.setLocked("/x", true)
            XCTFail("expected lockingUnsupported")
        } catch CapabilityError.lockingUnsupported {
            // expected
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }
}

// MARK: - Mock

struct MockToneAccess: ToneAccess {
    let kind: AccessKind
    let supportsLocking: Bool

    init(kind: AccessKind = .hotd0g, supportsLocking: Bool = true) {
        self.kind = kind
        self.supportsLocking = supportsLocking
    }

    func probe() async -> AccessProbe { .ready }

    func read(_ files: [ToneFile]) async throws -> [String: Data] {
        Dictionary(uniqueKeysWithValues: files.map { ($0.name, Data([0x00])) })
    }

    func write(_ payload: [ToneWrite]) async throws {}

    func setLocked(_ path: String, _ locked: Bool) async throws {
        guard supportsLocking else { throw CapabilityError.lockingUnsupported }
    }

    func isLocked(_ path: String) async -> Bool { false }
}
