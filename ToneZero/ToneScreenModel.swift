//
//  ToneScreenModel.swift
//  ToneZero
//
//  The L3 state layer: translates use-case results into UI-bindable state.
//  Views read from here; they never call the old service or the use cases
//  directly. Business decisions stay in the use-case layer.
//

import Combine
import Foundation
import UIKit
import ToneCore
import ToneUseCases

// MARK: - Network state (L1 only: interface table, no probe)

enum ToneNetworkState: Equatable {
    case unknown
    case noWiFi
    case noTunnel
    case tunnelUnreachable

    var blocksOperations: Bool { self != .unknown }
}

// MARK: - Notice

/// One user-facing message from the last operation. The state layer maps a
/// `UseCaseResult` code to this; the view never inspects raw codes.
struct ToneNotice: Identifiable, Equatable {
    enum Kind: Equatable {
        case success
        case failure
        case verification
    }

    let id = UUID()
    let kind: Kind
    let message: String

    /// Success and verification results are short-lived confirmations; only a
    /// failure stays on screen until dismissed.
    var isTransient: Bool { kind != .failure }
}

// MARK: - Motion cue

/// A one-shot scene cue fired when a meaningful action actually succeeds:
/// silence written, files locked, files unlocked. The view plays the matching
/// decorative scene once and ignores everything else.
struct ToneMotionCue: Equatable {
    enum Kind: Equatable {
        case silence
        case lock
        case unlock
    }

    let kind: Kind
    let id = UUID()
}

// MARK: - Screen model

@MainActor
final class ToneScreenModel: ObservableObject {
    static let shared = ToneScreenModel()

    private var composition: AppComposition { .shared }
    private let statusStore = ToneZeroStatusStore.shared

    // MARK: - Published state

    @Published private(set) var isBusy = false
    @Published private(set) var busyMessage: String?
    @Published private(set) var notice: ToneNotice?
    @Published private(set) var motionCue: ToneMotionCue?
    @Published private(set) var backupReady = false
    /// The chosen silence length, shared by every screen. Published so
    /// Settings (which stays alive behind the wizard sheet) updates the
    /// selected radio the moment the wizard changes the mode, instead of
    /// keeping a stale local copy until its next onAppear.
    @Published private(set) var silenceMode: SilenceMode = SilenceDuration.mode
    @Published private(set) var cacheSummary: ToneCore.SilenceCacheSummary = .missing
    @Published private(set) var network: ToneNetworkState = .unknown
    @Published private(set) var wifiUp = false
    @Published private(set) var tunnelUp = false
    @Published private(set) var systemWarningAcknowledged = false
    @Published private(set) var lockedTones: [String] = []

    private var lastWiFi: Bool?
    private var lastTunnel: Bool?
    private var noticeDismissTask: Task<Void, Never>?

    private init() {}

    // MARK: - Derived

    var displayState: ToneZeroDisplayState {
        statusStore.displayState(backupReady: backupReady)
    }

    var homePresentation: HomePresentation {
        composition.homePresentation(toneState: displayState.presentationKind)
    }

    var route: AccessRoute { composition.snapshot.route }
    var accessSnapshot: AccessSnapshot { composition.snapshot }
    var supportsLocking: Bool { composition.supportsLocking }

    /// The paired route needs Wi-Fi and the loopback tunnel before it can
    /// reach the device. A direct route never needs either, so this is only
    /// true for a remembered paired route whose network state is blocked
    /// (the same state that shows the amber Home banner).
    var pairedTransportBlocked: Bool {
        route == .airlift && network.blocksOperations
    }

    /// False while a paired route is missing Wi-Fi or the loopback tunnel.
    /// Home and the wizard disable their actions on this instead of letting
    /// the native dial run its ~18 s timeout. The operation façade repeats
    /// the check against the live interface state, so a stale view cannot
    /// start a doomed session either.
    var pairedTransportReady: Bool { !pairedTransportBlocked }

    /// The sentence explaining what is missing, shared with the Home banner.
    var pairedTransportMessage: String? {
        guard pairedTransportBlocked else { return nil }
        switch network {
        case .noWiFi:
            return String(localized: "ToneZero reaches the system tone files through the LocalDevVPN tunnel, and that tunnel does not work over cellular. Connect to Wi-Fi and try again.")
        case .noTunnel:
            return String(localized: "Wi-Fi is connected, but the loopback tunnel is not. Open LocalDevVPN, tap Connect, then return to ToneZero.")
        case .tunnelUnreachable:
            return String(localized: "The tunnel appears connected but ToneZero cannot reach the device through it. Disconnect and reconnect LocalDevVPN, or restart the iPhone, then try again. This is not a pairing problem.")
        case .unknown:
            return nil
        }
    }
    /// "ready", a failure code, or nil when the direct channel has not been
    /// tested since the last route reset.
    var lastDirectProbeCode: String? { composition.lastDirectProbeCode }

    /// A usable route is already remembered from a previous run. Combined with
    /// the onboarding flag this keeps a chosen channel across app updates: an
    /// update that loses the small UserDefaults flag still cannot force a
    /// re-detection while the persisted route is intact.
    var hasUsableRoute: Bool { composition.snapshot.isUsable }

    /// Reflects whether the tone files are ACTUALLY locked on the device —
    /// read back from the file flags, never a memory toggle. On an upgrade,
    /// files left locked by an older build show as on; unlocking them clears
    /// it. The value cannot drift from the "Current state" line because both
    /// come from the same `lockedTones` read-back.
    var lockEnabled: Bool { !lockedTones.isEmpty }

    /// The paired channel is only usable inside its version window. A
    /// remembered paired route on iOS 27.2 beta 3+ is blocked; the direct
    /// route is never blocked by a system version.
    var pairedChannelBlocked: Bool {
        route == .airlift && !SystemCompatibility.airliftAvailable
    }

    /// The full silence run reads tones by moving files out of their folder;
    /// that is only safe while the process is guaranteed to stay alive.
    var isOnScreen: Bool {
        let state = UIApplication.shared.applicationState
        return state == .active || state == .inactive
    }

    /// Only the paired channel carries an advisory version warning. The
    /// direct channel is decided by its own probe, never by an OS version.
    var showsSystemWarning: Bool {
        guard route == .airlift, !systemWarningAcknowledged else { return false }
        switch SystemCompatibility.support {
        case .unverified, .knownUnsupported: return true
        default: return false
        }
    }

    // MARK: - Refresh

    func refresh() {
        silenceMode = SilenceDuration.mode
        guard !isBusy else { return }
        updateNetwork()
        backupReady = AppBackupStore().isUsable()
        cacheSummary = SilenceCache.summary()
        statusStore.sync(backupReady: backupReady)
        // A notice is a pending user-facing result (e.g. the outcome of a
        // channel switch). It is cleared only when the user dismisses it via
        // `dismissNotice()`. Clearing it here made results vanish as soon as a
        // sheet closed and HomeView re-appeared — the "flash then back to home"
        // report. Do not clear it on refresh.
    }

    func refreshNetwork() {
        updateNetwork()
    }

    func acknowledgeSystemWarning() {
        systemWarningAcknowledged = true
        ToneZeroLog.shared.append(
            "system: warning acknowledged on \(SystemCompatibility.currentVersionDescription)"
        )
    }

    func dismissNotice() {
        noticeDismissTask?.cancel()
        noticeDismissTask = nil
        notice = nil
    }

    /// Success and verification confirmations disappear on their own; only a
    /// failure stays put until the user dismisses or starts another action.
    private func showNotice(_ newNotice: ToneNotice) {
        noticeDismissTask?.cancel()
        noticeDismissTask = nil
        notice = newNotice
        guard newNotice.isTransient else { return }
        noticeDismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, let self, self.notice?.id == newNotice.id else { return }
            self.notice = nil
        }
    }

    /// Persist the chosen silence length, publish it immediately and bring
    /// the derived cache in line. Settings and the wizard both call this, so
    /// no screen keeps its own stale copy of the selection.
    func selectSilenceMode(_ mode: SilenceMode) {
        guard silenceMode != mode || SilenceDuration.mode != mode else { return }
        silenceMode = mode
        SilenceDuration.mode = mode
        Task { await followSettings() }
    }

    /// Bring the derived silence cache in line with the current settings and
    /// refresh the summary. Local work only — no device session.
    func followSettings() async {
        _ = await composition.followSettings()
        cacheSummary = SilenceCache.summary()
    }

    func forgetSilenceCache() {
        SilenceCache.clear()
        cacheSummary = SilenceCache.summary()
    }

    /// Reads the tones currently installed on the device, for the backup
    /// preview. One nil per slot that could not be read.
    func readSystemTones() async -> [Data?] {
        await composition.operations.readTones()
    }

    private func updateNetwork() {
        let wifi = NetworkStatus.wifiActive
        let tunnel = NetworkStatus.loopbackTunnelActive
        wifiUp = wifi
        tunnelUp = tunnel
        let changed = lastWiFi != wifi || lastTunnel != tunnel
        lastWiFi = wifi
        lastTunnel = tunnel
        if changed, network == .tunnelUnreachable {
            network = .unknown
        }
        if !wifi {
            network = .noWiFi
        } else if !tunnel {
            network = .noTunnel
        } else if network != .tunnelUnreachable {
            network = .unknown
        }
    }

    // MARK: - Operations

    @discardableResult
    func applySilence() async -> UseCaseResult {
        await perform(String(localized: "Applying silence to call recording tones")) {
            await self.composition.applySilence()
        }
    }

    @discardableResult
    func restoreOriginals() async -> UseCaseResult {
        await perform(String(localized: "Restoring the original recording tones")) {
            await self.composition.restoreOriginals()
        }
    }

    @discardableResult
    func verifyStatus() async -> UseCaseResult {
        await perform(String(localized: "Checking the recording tone status")) {
            await self.composition.verifyStatus()
        }
    }

    @discardableResult
    func backupOriginals() async -> UseCaseResult {
        await perform(String(localized: "Backing up original call recording tones")) {
            await self.composition.backupOriginals()
        }
    }

    @discardableResult
    func repair(_ file: ToneFile) async -> UseCaseResult {
        await perform(String(localized: "Putting the tone file back")) {
            await self.composition.repairTone(file)
        }
    }

    @discardableResult
    func detectChannel() async -> DetectionResult {
        let result = await composition.detectChannel()
        return result
    }

    @discardableResult
    func confirmAirlift() -> DetectionResult {
        composition.confirmAirlift()
    }

    func resetRoute() {
        composition.resetRoute()
        dismissNotice()
    }

    /// Manual channel switch. The result is returned to the caller (Settings)
    /// to show inside the channel section, so it never leaks into Home as a
    /// stale banner. `lastResult` and the lock mirror follow the new route.
    @discardableResult
    func selectChannel(_ route: AccessRoute) async -> ChannelSelectionResult {
        let result = await composition.selectChannel(route)
        if result.outcome == .selected {
            // A successful manual choice is as valid as the wizard's: mark it
            // done so an app update cannot push the user back through setup.
            ToneZeroOnboarding.markDone()
            await refreshLockedTones()
        }
        dismissNotice()
        return result
    }

    static func channelSelectionText(_ result: ChannelSelectionResult) -> String {
        switch result.outcome {
        case .selected:
            let name = result.route == .hotd0g
                ? String(localized: "Direct channel")
                : String(localized: "Paired channel")
            return String(
                format: String(localized: "%@ selected · tone files read to confirm: %d."),
                name, result.filesRead
            )
        case .probeFailed:
            if let guidance = ToneChannelFailure.message(for: result.failureCode) {
                return guidance
            }
            return String(localized: "The channel did not respond. Run setup to detect a channel again.")
        case .readFailed:
            if let code = result.failureCode, code != "readFailed",
               let guidance = ToneChannelFailure.message(for: code) {
                return guidance
            }
            return String(localized: "The tone files could not be read through this channel, so it was not selected.")
        case .unreadable:
            return String(localized: "Not all tone files could be read through this channel, so it was not selected.")
        }
    }

    // MARK: - Locking

    func refreshLockedTones() async {
        lockedTones = await composition.lockedPaths()
    }

    @discardableResult
    func unlockTones() async -> LockReport {
        let report = await composition.unlockTones()
        await refreshLockedTones()
        return report
    }

    @discardableResult
    func lockTones() async -> LockReport {
        let report = await composition.lockTones()
        await refreshLockedTones()
        return report
    }

    /// Home-screen lock toggle: runs under the same busy state and transient
    /// confirmation as the write actions, so a fast direct-channel flip still
    /// shows progress and its outcome.
    func setToneLock(_ locked: Bool) async {
        guard supportsLocking, !isBusy else { return }
        let started = ContinuousClock.now
        isBusy = true
        busyMessage = locked
            ? String(localized: "Locking the tone files")
            : String(localized: "Unlocking the tone files")
        defer {
            isBusy = false
            busyMessage = nil
        }
        let report = locked ? await lockTones() : await unlockTones()
        let elapsed = ContinuousClock.now - started
        let remaining = Self.minimumBusyDuration - elapsed
        if remaining > .zero {
            try? await Task.sleep(for: remaining)
        }
        if report.supported && report.unsupportedPaths.isEmpty {
            motionCue = ToneMotionCue(kind: locked ? .lock : .unlock)
            showNotice(ToneNotice(
                kind: .success,
                message: locked
                    ? String(localized: "Tone files locked.")
                    : String(localized: "Tone files unlocked.")
            ))
        } else if report.supported {
            showNotice(ToneNotice(
                kind: .failure,
                message: String(localized: "Some tone files could not be changed.")
            ))
        } else {
            showNotice(ToneNotice(
                kind: .failure,
                message: String(localized: "Locking is not available on this channel.")
            ))
        }
    }

    // MARK: - Perform

    /// Fast channels (the direct one writes three tones in well under a
    /// second) used to make the progress hint flash for a single frame. The
    /// busy state is now held for a beat so its fade-in and the hand-over to
    /// the result are actually readable.
    private static let minimumBusyDuration = Duration.milliseconds(550)

    private func perform(
        _ message: String,
        _ operation: @escaping @MainActor () async -> UseCaseResult
    ) async -> UseCaseResult {
        guard !isBusy else { return .failed("busy") }
        // Refresh the interface state first: the tunnel can be disconnected
        // while ToneZero stays in the foreground, and a stale "unknown" must
        // not let a paired action start a session that cannot connect.
        updateNetwork()
        guard pairedTransportReady else {
            let message = pairedTransportMessage
                ?? ToneChannelFailure.message(for: "tunnelDown")
                ?? String(localized: "The operation could not be completed.")
            ToneZeroLog.shared.append("guard: paired transport blocked (\(network))")
            showNotice(ToneNotice(kind: .failure, message: message))
            return .failed("tunnelDown")
        }
        let started = ContinuousClock.now
        isBusy = true
        busyMessage = message
        defer {
            isBusy = false
            busyMessage = nil
        }
        let result = await operation()
        if supportsLocking {
            // Restore leaves files unlocked; a write restores the original
            // lock. Refresh the home lock indicator from the device either way.
            await refreshLockedTones()
        }
        // Backup availability and the quick-mode cache can change during an
        // operation; keep the published summaries in step without waiting for
        // the next screen appearance.
        backupReady = AppBackupStore().isUsable()
        cacheSummary = SilenceCache.summary()
        let elapsed = ContinuousClock.now - started
        let remaining = Self.minimumBusyDuration - elapsed
        if remaining > .zero {
            try? await Task.sleep(for: remaining)
        }
        publish(result)
        logPeaks(result)
        return result
    }

    /// Result codes that mean silence was really written on this run — the
    /// cue for the home-screen ripple scene. "Already silent" results are
    /// skipped deliberately: nothing was written, so nothing is celebrated.
    private static let silenceWrittenCodes: Set<String> = [
        "silenced", "silencedQuick", "rebuiltAtNewLength"
    ]

    private func publish(_ result: UseCaseResult) {
        switch result.state {
        case .failed:
            showNotice(ToneNotice(kind: .failure, message: Self.errorText(result.code)))
        case .performed, .skipped:
            if result.state == .performed, Self.silenceWrittenCodes.contains(result.code) {
                motionCue = ToneMotionCue(kind: .silence)
            }
            if let verification = Self.verificationText(result) {
                showNotice(ToneNotice(kind: .verification, message: verification))
            } else {
                showNotice(ToneNotice(kind: .success, message: Self.successText(result.code)))
            }
        }
    }

    /// Logs the measured peaks so the diagnostic record keeps the waveform
    /// evidence even when the on-screen notice is concise.
    private func logPeaks(_ result: UseCaseResult) {
        guard !result.metrics.isEmpty else { return }
        let detail = result.metrics
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value.peakLabel ?? "?")" }
            .joined(separator: ", ")
        ToneZeroLog.shared.append("verify: peaks \(detail)")
    }

    // MARK: - Result code translation

    private static func successText(_ code: String) -> String {
        switch code {
        case "silenced":
            return String(localized: "The recording tones were silenced.")
        case "silencedQuick":
            return String(localized: "The recording tones were silenced (quick mode).")
        case "rebuiltAtNewLength":
            return String(localized: "The recording tones were silenced at the new length.")
        case "alreadySilent":
            return String(localized: "The recording tones are already silent.")
        case "alreadySilentCacheRebuilt":
            return String(localized: "The tones were already silent. The lock-screen silence copy was rebuilt.")
        case "alreadySilentBackupMissing":
            return String(localized: "The tones are already silent, but the original-tone backup is missing. Change the system language once to let iOS rebuild the originals, then back them up.")
        case "backupComplete":
            return String(localized: "The original recording tones were backed up.")
        case "backupPartial":
            return String(localized: "Some tones could not be read, so the backup is incomplete.")
        case "deviceAlreadySilent":
            return String(localized: "The tones on this device are already silent.")
        case "restored":
            return String(localized: "The original recording tones were restored.")
        case "originalsRegenerated":
            return String(localized: "The original tones were regenerated.")
        case "alreadyOriginal":
            return String(localized: "The original tones are already in place.")
        case "repaired":
            return String(localized: "The tone file was put back from the local backup.")
        default:
            return String(localized: "The action completed.")
        }
    }

    /// One-line summary for a Shortcut result / Siri dialog. Uses the same
    /// mapping as the on-screen notice so the two never disagree.
    func intentSummary(_ result: UseCaseResult) -> String {
        switch result.state {
        case .failed:
            return Self.errorText(result.code)
        case .performed, .skipped:
            if let verification = Self.verificationText(result) {
                return verification
            }
            return Self.successText(result.code)
        }
    }

    @discardableResult
    func applyCachedSilence() async -> UseCaseResult {
        await perform(String(localized: "Writing the cached silence…")) {
            await self.composition.applyCachedSilence()
        }
    }

    private static func errorText(_ code: String) -> String {
        switch code {
        case "probeUnavailable", "routeUnavailable":
            return String(localized: "The remembered channel is unavailable. Re-detect the channel.")
        case "toneReadFailed":
            return String(localized: "The tone files could not be read.")
        case "backupIncomplete":
            return String(localized: "The original tones could not be backed up.")
        case "originalMissing":
            return String(localized: "A required original tone is missing.")
        case "generationFailed":
            return String(localized: "Silence could not be generated for this device.")
        case "cacheUnavailable", "cacheIncomplete":
            return String(localized: "The cached silence is not usable. Open ToneZero and silence once to rebuild it.")
        case "writeFailed":
            return String(localized: "The silence could not be written.")
        case "writeUnverified":
            return String(localized: "The tone files were written, but the change could not be confirmed. Open ToneZero and check the status.")
        case "lockRestoreFailed":
            return String(localized: "The tone files were written, but the file lock could not be restored. Check the lock state in Settings.")
        case "noReadableTone":
            return String(localized: "No tone file could be read.")
        case "languageRestoreRequired":
            return String(localized: "The original tones are not on this device. Change the system language once to regenerate them.")
        case "noBackup":
            return String(localized: "There is no local backup to restore from.")
        case "pairedChannelClosed":
            return String(localized: "The paired channel is not available on this iOS release. Re-detect the channel and use the direct channel.")
        case "tunnelDown", "needsPairing", "fileLocked", "unrecognizedResponse", "channelPatched":
            return ToneChannelFailure.message(for: code) ?? String(localized: "The operation could not be completed.")
        default:
            return String(localized: "The operation could not be completed.")
        }
    }

    /// Returns nil when the code is not a verification verdict.
    private static func verificationText(_ result: UseCaseResult) -> String? {
        switch result.code {
        case "verifiedSilent":
            guard let peak = result.loudestPeak else {
                return String(localized: "The recording tones are silent.")
            }
            return String(
                format: String(localized: "The recording tones are silent on this device: peak %2$@ across %1$d checked."),
                result.checkedCount, peak
            )
        case "foundAudible":
            let detail = result.affected
                .map { name in
                    guard let label = result.metrics[name]?.peakLabel else { return name }
                    return "\(name) \(label)"
                }
                .joined(separator: String(localized: "List separator"))
            guard result.checkedCount > 0, !detail.isEmpty else {
                return String(
                    format: String(localized: "The tones still have sound: %@"),
                    result.affected.joined(separator: ", ")
                )
            }
            return String(
                format: String(localized: "The tones still have sound: %3$@ — %1$d audible of %2$d files checked, so the silence has not taken effect."),
                result.affected.count, result.checkedCount, detail
            )
        case "partialEvidence":
            return String(localized: "Only part of the tones could be read.")
        default:
            return nil
        }
    }
}


extension ToneScreenModel {
    /// True only when the quick path can actually write: the validated cache
    /// is ready and an original backup exists. `ApplyCachedSilence` refuses
    /// without either, so a green light must require both.
    var quickModeReady: Bool { cacheSummary.isReady && backupReady }

    /// One line describing whether a locked-screen Shortcut can silence right
    /// now. Shared by Home and Settings so both screens always agree.
    var quickModeSummary: String {
        if cacheSummary.isReady && !backupReady {
            return String(localized: "Locked-screen silence not ready · no usable original backup")
        }
        switch cacheSummary {
        case .ready(let files, let createdAt):
            return String(
                format: String(localized: "Locked-screen silence ready · cached %1$@ · files: %2$d"),
                ToneZeroStamp.short(createdAt), files
            )
        case .missing:
            return String(localized: "Locked-screen silence not ready · tap Silence once with the screen unlocked")
        case .stale(let reason):
            return String(
                format: String(localized: "Locked-screen silence not ready · %@"),
                Self.cacheStaleReasonText(reason)
            )
        }
    }

    /// Translates the cache's stable reason codes (including per-file causes
    /// from the validated summary) into the localized sentence fragment.
    static func cacheStaleReasonText(_ reason: String) -> String {
        if reason.hasPrefix("missing:") {
            return String(
                format: String(localized: "missing %@"),
                String(reason.dropFirst("missing:".count))
            )
        }
        if reason.hasPrefix("damaged:") {
            return String(
                format: String(localized: "damaged: %@"),
                String(reason.dropFirst("damaged:".count))
            )
        }
        switch reason {
        case "unreadable":
            return String(localized: "unreadable")
        case "generatorChanged":
            return String(localized: "the app's silence generator changed")
        case "systemUpdated":
            return String(localized: "the system was updated")
        case "languageChanged":
            return String(localized: "the system language changed")
        case "silenceSettingChanged":
            return String(localized: "the silence setting changed")
        default:
            return reason
        }
    }
}

/// One localized explanation per direct-channel probe failure code. The wizard,
/// the manual channel switch and the home banner all read from here so a
/// failed test always gives the same concrete next step. The paired-channel
/// suggestion is appended only when this iOS release still has the paired
/// channel's version window open.
enum ToneChannelFailure {
    static func message(for code: String?) -> String? {
        guard let code else { return nil }
        if code == "pairedChannelClosed" {
            return String(localized: "The paired channel is not available on this iOS release. Re-detect the channel and use the direct channel.")
        }
        let base: String?
        let offersPairingFallback: Bool
        switch code {
        case "signatureMismatch":
            base = String(localized: "The app signature does not match what the direct channel needs. Re-sign with a profile whose App ID matches this Bundle ID (Signulous: turn on Match provisioning identifier). Re-signing installs a new app, so export your backup first.")
            offersPairingFallback = true
        case "carrierMissing":
            base = String(localized: "The direct channel could not find a usable carrier. Open Files once so ToneZero appears under On My iPhone (its folder only holds tone backups), or turn on iCloud Drive for Files, then test again.")
            offersPairingFallback = true
        case "libraryRefused":
            base = String(localized: "The system refused access to the tone folder on this device.")
            offersPairingFallback = true
        case "serviceUnavailable":
            base = String(localized: "The system service the direct channel uses is not responding. Restart the iPhone and test again.")
            offersPairingFallback = true
        case "serviceStuck":
            base = String(localized: "The system service the direct channel uses is stuck. Restart the iPhone and test again.")
            offersPairingFallback = true
        case "originalMissing":
            base = String(localized: "A required system tone file is missing on this device, so the direct channel cannot be verified.")
            offersPairingFallback = true
        case "readFailed", "grantDenied":
            base = String(localized: "The direct channel could not read the system tones on this device.")
            offersPairingFallback = true
        case "needsPairing":
            base = String(localized: "The paired channel needs a pairing file. Run setup to import one.")
            offersPairingFallback = false
        case "tunnelDown":
            base = String(localized: "The paired channel could not reach the loopback tunnel. Connect to Wi-Fi, open LocalDevVPN and connect, then try again.")
            offersPairingFallback = false
        case "fileLocked":
            base = String(localized: "The paired channel cannot read the tone files while they are locked. Unlock them on the direct channel first.")
            offersPairingFallback = false
        case "unrecognizedResponse", "channelPatched":
            base = String(localized: "The paired channel did not respond as expected. Check Pairing setup, then try again.")
            offersPairingFallback = false
        default:
            if code.hasPrefix("probeUnavailable") || code == "routeUnavailable" {
                base = String(localized: "The remembered channel is unavailable. Re-detect to choose a channel again.")
                offersPairingFallback = true
            } else {
                base = nil
                offersPairingFallback = false
            }
        }
        guard let base else { return nil }
        if offersPairingFallback, SystemCompatibility.airliftAvailable {
            return base + " " + String(localized: "You can also try the paired channel.")
        }
        return base
    }
}

// MARK: - Paths

nonisolated enum TonePaths {
    /// Documents/ToneZeroBackups — visible in Files and usable as the direct
    /// channel's LocalStorage carrier (see ToneStorage).
    static var backupDirectory: URL {
        ToneStorage.backupDirectory
    }

    static var cacheDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "ToneZeroSilenceCache", directoryHint: .isDirectory)
    }
}
