import Foundation
import XCTest
import ToneCore
@testable import ToneUseCases

final class HomePresentationTests: XCTestCase {

    private func snapshot(route: AccessRoute, probe: AccessProbe = .ready) -> AccessSnapshot {
        AccessSnapshot(route: route, lastProbe: probe)
    }

    // MARK: - Route badge comes from the remembered route, never a live probe

    func testDirectRouteShowsDirectBadge() {
        let p = HomePresenter.present(
            snapshot: snapshot(route: .hotd0g),
            toneState: .silencedVerified,
            lastResult: nil,
            routeBlocked: false,
            lockSupported: true
        )
        XCTAssertEqual(p.routeBadge, .direct)
        XCTAssertFalse(p.showsSetupGuide)
        XCTAssertTrue(p.canSilence)
        XCTAssertTrue(p.canCheck)
    }

    func testPairedRouteShowsPairedBadgeAndNoLocking() {
        let p = HomePresenter.present(
            snapshot: snapshot(route: .airlift),
            toneState: .original,
            lastResult: nil,
            routeBlocked: false,
            lockSupported: true // even if advertised, Airlift must not offer locking
        )
        XCTAssertEqual(p.routeBadge, .paired)
        XCTAssertFalse(p.lockingAvailable, "Airlift has no lock capability – difference, not defect")
        XCTAssertTrue(p.canSilence)
    }

    func testNoRouteGuidesToWizardAndDisablesActions() {
        let p = HomePresenter.present(
            snapshot: snapshot(route: .none, probe: .unavailable(reason: "no route")),
            toneState: .untouched,
            lastResult: nil,
            routeBlocked: false,
            lockSupported: true
        )
        XCTAssertEqual(p.routeBadge, .none)
        XCTAssertTrue(p.showsSetupGuide)
        XCTAssertFalse(p.canSilence)
        XCTAssertFalse(p.canRestore)
        XCTAssertFalse(p.canCheck)
        XCTAssertFalse(p.lockingAvailable)
    }

    // MARK: - Failure reasons + re-detect affordance

    func testRouteFailureOffersRedetect() {
        let p = HomePresenter.present(
            snapshot: snapshot(route: .hotd0g),
            toneState: .original,
            lastResult: .failed("routeUnavailable"),
            routeBlocked: false,
            lockSupported: true
        )
        XCTAssertEqual(p.failure?.reasonCode, "routeUnavailable")
        XCTAssertTrue(p.failure?.offersRedetect == true)
    }

    func testProbePrefixedFailureOffersRedetect() {
        let p = HomePresenter.present(
            snapshot: snapshot(route: .airlift),
            toneState: .original,
            lastResult: .failed("probeUnavailable:timeout"),
            routeBlocked: false,
            lockSupported: false
        )
        XCTAssertEqual(p.failure?.reasonCode, "probeUnavailable:timeout")
        XCTAssertTrue(p.failure?.offersRedetect == true)
    }

    func testSignatureAndTunnelFailuresOfferRedetect() {
        for code in ["signatureMismatch", "needsPairing", "tunnelDown"] {
            let p = HomePresenter.present(
                snapshot: snapshot(route: .hotd0g),
                toneState: .original,
                lastResult: .failed(code),
                routeBlocked: false,
                lockSupported: true
            )
            XCTAssertTrue(p.failure?.offersRedetect == true, "\(code) should offer re-detect")
        }
    }

    func testDomainOutcomeDoesNotOfferRedetect() {
        // alreadySilent / noBackup / generationFailed are domain results, not
        // channel faults — no re-detect button for those.
        for code in ["alreadySilent", "noBackup", "generationFailed", "writeFailed"] {
            let p = HomePresenter.present(
                snapshot: snapshot(route: .hotd0g),
                toneState: .original,
                lastResult: .failed(code),
                routeBlocked: false,
                lockSupported: true
            )
            XCTAssertFalse(p.failure?.offersRedetect == true, "\(code) must not offer re-detect")
        }
    }

    func testSuccessfulOrSkippedResultClearsFailure() {
        for result in [UseCaseResult.performed("silenced"), .skipped("alreadySilent")] {
            let p = HomePresenter.present(
                snapshot: snapshot(route: .hotd0g),
                toneState: .silencedVerified,
                lastResult: result,
                routeBlocked: false,
                lockSupported: true
            )
            XCTAssertNil(p.failure, "non-failed result must clear the failure card")
        }
    }

    // MARK: - Tone state passes through unchanged

    func testToneStatePassesThrough() {
        for kind in ToneStateKind.allCases {
            let p = HomePresenter.present(
                snapshot: snapshot(route: .hotd0g),
                toneState: kind,
                lastResult: nil,
                routeBlocked: false,
                lockSupported: true
            )
            XCTAssertEqual(p.toneState, kind)
        }
    }

    // MARK: - A blocked remembered route disables its actions but keeps the badge

    func testRouteBlockedDisablesActionsWithoutChangingBadge() {
        let p = HomePresenter.present(
            snapshot: snapshot(route: .hotd0g),
            toneState: .silencedVerified,
            lastResult: nil,
            routeBlocked: true,
            lockSupported: true
        )
        XCTAssertEqual(p.routeBadge, .direct, "badge reflects remembered route even when blocked")
        XCTAssertFalse(p.canSilence)
        XCTAssertFalse(p.canRestore)
        XCTAssertFalse(p.canCheck)
        XCTAssertFalse(p.lockingAvailable)
    }

    // MARK: - Locking requires both capability and a usable direct route

    func testLockingRequiresDirectRouteAndSupport() {
        let noSupport = HomePresenter.present(
            snapshot: snapshot(route: .hotd0g),
            toneState: .original,
            lastResult: nil,
            routeBlocked: false,
            lockSupported: false
        )
        XCTAssertFalse(noSupport.lockingAvailable)

        let notReady = HomePresenter.present(
            snapshot: snapshot(route: .hotd0g, probe: .signatureMismatch),
            toneState: .original,
            lastResult: nil,
            routeBlocked: false,
            lockSupported: true
        )
        XCTAssertFalse(notReady.lockingAvailable, "a non-ready remembered probe disables actions and lock")
    }
}

// Keep the tone-state pass-through test exhaustive when cases are added.
extension ToneStateKind {
    static var allCases: [ToneStateKind] {
        [.untouched, .silencedVerified, .silencedUnverified,
         .silencedAfterRestart, .silencedLegacy, .original, .lost]
    }
}
