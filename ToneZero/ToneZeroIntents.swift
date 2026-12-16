//
//  ToneZeroIntents.swift
//  ToneZero
//
//  Shortcuts entry points for the three device actions, plus the Siri phrase
//  registration. Phrase design notes live with the provider at the bottom.
//  Adapted from AirliftSilence-iOS (`SilenceIntents.swift`, MIT; full notice in
//  `Vendor/AirliftSilence-iOS/LICENSE`) for ToneZero's dynamic silence
//  generation and serialized service queue.
//

import AppIntents
import Foundation
import ToneUseCases

// MARK: - Shared runner

/// The three device actions Shortcuts and `tonezero://` can invoke.
enum ToneZeroIntentAction: String, Sendable {
    case check, silence, restore
}

/// What one intent run reports back: a single line for Siri and Shortcuts.
struct ToneZeroIntentOutcome: Sendable {
    let ok: Bool
    let summary: String
}

/// Every intent goes through the composition root's use cases. The state
/// layer serializes operations, so a Shortcut and a screen tap share one chain
/// — the device only tolerates one tone session at a time.
private enum IntentRunner {
    static func run(_ action: ToneZeroIntentAction) async -> ToneZeroIntentOutcome {
        let model = ToneScreenModel.shared
        let result: UseCaseResult
        switch action {
        case .check:
            result = await model.verifyStatus()
        case .silence:
            // On screen: the full run can read, back up and verify. In the
            // background: cached bytes in one write, never a read. Mirrors the
            // 2.1.6 split that keeps a locked-screen Shortcut inside its budget.
            if await model.isOnScreen {
                result = await model.applySilence()
            } else {
                result = await model.applyCachedSilence()
            }
        case .restore:
            result = await model.restoreOriginals()
        }
        return ToneZeroIntentOutcome(
            ok: result.state != .failed,
            summary: model.intentSummary(result)
        )
    }

    /// A Shortcut can only read one value out of an action, so the status and
    /// the detail travel in the same string on separate lines: the notification
    /// shows both at once, and `Split Text` by newline hands the Shortcut a
    /// status it can branch on. The dialog carries the detail only — Siri should
    /// not read a status header out loud.
    ///
    /// A failure is reported as a value rather than thrown: the automation that
    /// calls this usually posts a notification afterwards, and a thrown error
    /// would stop the Shortcut before that notification is sent.
    /// `nonisolated` because `AppIntent.perform()` is non-isolated: under the
    /// project's `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` a plain static
    /// would be main-actor bound and every call site would need `await`.
    nonisolated static func report(_ outcome: ToneZeroIntentOutcome) -> (value: String, dialog: String) {
        let status = outcome.ok
            ? String(localized: "Success")
            : String(localized: "Failed")
        return ("\(status)\n\(outcome.summary)", outcome.summary)
    }
}

// MARK: - Intents

/// Check and restore are foreground actions; silence has a background path.
///
/// A read is a move-and-restore: AirTraffic moves the tone out of its folder,
/// the bytes are read in Media, and the file is written back. If iOS suspends
/// the app in the middle of that, the file stays out — so anything that reads
/// must keep the app on screen, and `openAppWhenRun` is how that is expressed
/// on the iOS 18 floor (`supportedModes` replaces it on iOS 26).
///
/// Silence used to need the same treatment because a full run was seven device
/// round trips. With `SilenceCache` it can write the same-spec silence a
/// previous run already produced in a single write, without reading anything,
/// so it no longer needs the foreground — and a locked device, which refuses to
/// bring an app forward, can now run it.
///
/// Each action gets its own intent instead of one intent with an action menu:
/// Shortcuts and Siri list intents by title, and a menu intent can only be
/// titled with a noun, which read as "Recording announcement" and looked like a
/// status item next to the two verb-shaped ones.
struct ToneZeroCheckIntent: AppIntent {

    static var title: LocalizedStringResource { "Check announcement" }

    static var description: IntentDescription? {
        IntentDescription(
            "Reads the call-recording tones back and reports whether they are silent. Needs the loopback tunnel connected and a pairing file imported."
        )
    }

    static var openAppWhenRun: Bool { true }

    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { .foreground }

    func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<String> {
        let report = IntentRunner.report(await IntentRunner.run(.check))
        return .result(value: report.value, dialog: "\(report.dialog)")
    }
}

/// One-tap silencing, with no parameter menu to walk through. This is the
/// action a charging / scheduled automation should call.
///
/// Runs in the background: with a valid cache it is one write and no read, so
/// it completes inside the background budget whether or not the screen is on.
/// Without a cache it refuses and says to open the app once — it never falls
/// back to the reading path behind the user's back.
struct ToneZeroSilenceIntent: AppIntent {

    static var title: LocalizedStringResource { "Silence announcement" }

    static var description: IntentDescription? {
        IntentDescription(
            "Writes the silent copy of each recording tone that a previous run generated for this device, in one write and without reading the originals. Requires one unlocked silence run first, and another after a system update."
        )
    }

    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { .background }

    func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<String> {
        let report = IntentRunner.report(await IntentRunner.run(.silence))
        return .result(value: report.value, dialog: "\(report.dialog)")
    }
}

/// Puts the user's saved originals back. Restore rules still apply: with no
/// backup the app reports that the originals are already in place.
///
/// Stays in the foreground: deciding what to write needs a read of the current
/// tones, and the write itself is not the expensive part.
struct ToneZeroRestoreIntent: AppIntent {

    static var title: LocalizedStringResource { "Restore announcement" }

    static var description: IntentDescription? {
        IntentDescription("Restores the original recording tones from the app's backup.")
    }

    static var openAppWhenRun: Bool { true }

    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { .foreground }

    func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<String> {
        let report = IntentRunner.report(await IntentRunner.run(.restore))
        return .result(value: report.value, dialog: "\(report.dialog)")
    }
}

// MARK: - App Shortcuts

/// Siri phrases for the three actions. The intents themselves are unchanged —
/// existing user-built Shortcuts keep calling them by name.
///
/// The earlier build deliberately had no provider. Two field problems caused
/// that, and both are designed around here rather than left to chance:
///
/// 1. **Distinct core words.** Several phrases ending in the same suffix
///    ("…提示音") made Siri unable to pick one and show a disambiguation list
///    of all three. Choosing from that list brings the app forward, which puts
///    silence on the foreground path — the very path that needs a raised
///    tunnel. The three phrases below share no suffix and lead with different
///    words: active / Silence / Restore (是否 / 立即 / 还原).
///
/// 2. **No live tunnel at phrase time.** A phrase runs one intent and nothing
///    else, so it cannot raise LocalDevVPN first. With the on-device silence
///    cache a silence phrase is a single write with no read and no tunnel, so
///    it completes from the lock screen. Check and restore stay foreground —
///    they need a read — and their `openAppWhenRun` expresses that.
///
/// Every phrase carries `\(.applicationName)`; App Intents rejects a phrase
/// without that token ("unresolved variable(s) found"). Phrases are localized
/// in `AppShortcuts.strings` (en / zh-Hans), which is a separate table from
/// `Localizable.strings`.
struct ToneZeroShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ToneZeroCheckIntent(),
            phrases: ["Is \(.applicationName) active?"],
            shortTitle: "Check announcement",
            systemImageName: "waveform.path.ecg"
        )
        AppShortcut(
            intent: ToneZeroSilenceIntent(),
            phrases: ["Silence with \(.applicationName)"],
            shortTitle: "Silence announcement",
            systemImageName: "speaker.wave.2.fill"
        )
        AppShortcut(
            intent: ToneZeroRestoreIntent(),
            phrases: ["Restore with \(.applicationName)"],
            shortTitle: "Restore announcement",
            systemImageName: "speaker.wave.2"
        )
    }
}

/// Siri and Shortcuts are registered with the system only by an app installed
/// normally (SideStore / AltStore / Feather). Inside LiveContainer the app is a
/// guest and never registers, so none of the three phrases — nor any shortcut
/// built around them — is visible. The About page and both READMEs state this;
/// the LiveContainer section there documents the URL-scheme fallback.
