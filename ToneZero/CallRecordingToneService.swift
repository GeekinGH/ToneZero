import Combine
import Foundation
import UIKit

/// What became of a tone that a failed read left outside its system folder.
///
/// Reading is a move-and-restore: AirTraffic moves the real file into Media,
/// the bytes are read there, and the file is written back into its folder. A
/// failure after the move leaves the system folder without that tone, so the
/// result of the repair attempt decides what the user has to do next.
enum ToneRepairOutcome: Equatable {
    /// The local backup was written back. The file holds the original audio
    /// again, which also means silence no longer covers it.
    case restoredFromBackup
    /// No local copy exists, so there was nothing to put back.
    case noBackup
    /// A local copy exists but the write channel failed as well.
    case writeBackFailed
}

/// One tone that a failed read may have left outside its system folder.
///
/// Reported through `repairNotice` so the home screen can show it: a missing
/// disclosure tone is not something to leave in a log line.
struct ToneRepairNotice: Identifiable, Equatable {
    let id = UUID()
    let toneName: String
    let outcome: ToneRepairOutcome
}

enum CallRecordingToneError: LocalizedError {
    case pairingRequired
    case airliftUnavailable
    case airliftFailed(String)
    case toneReadFailed(String, String)
    case missingTone(String)
    case invalidToneBundle
    case verificationFailed(String)
    case languageRestoreRequired
    case unsupportedTone(String, String)
    /// A read moved the tone out of its system folder and did not put it back.
    case toneLeftInMedia(String, ToneRepairOutcome)
    /// A write failed and putting the tones we had just read back failed too.
    /// Different from `toneLeftInMedia`: that repair card describes a read
    /// problem and offers a backup write-back, which would be misleading here.
    case rollbackFailed(String)

    var errorDescription: String? {
        switch self {
        case .pairingRequired:
            String(localized: "Pair this iPhone and connect LocalDevVPN before changing recording tones.")
        case .airliftUnavailable:
            String(localized: "This build is missing AirLift file access support.")
        case .airliftFailed(let reason):
            String(format: String(localized: "AirLift operation failed: %@"), reason)
        case .toneReadFailed(let name, let reason):
            String(format: String(localized: "Could not read %@: %@"), name, reason)
        case .missingTone(let name):
            String(format: String(localized: "Missing system tone: %@"), name)
        case .invalidToneBundle:
            String(localized: "The bundled silent tones are missing.")
        case .verificationFailed(let name):
            String(format: String(localized: "Could not verify %@ after writing."), name)
        case .languageRestoreRequired:
            String(localized: "The original tones are not on this device. Change the system language once (Settings › General › Language & Region) to force iOS to regenerate them, then reopen ToneZero.")
        case .unsupportedTone(let name, let format):
            String(format: String(localized: "Cannot silence %1$@: ToneZero could not generate silence with the same spec. Nothing was written, and backup and restore still work. Please report this issue with the log and these details: %2$@"), name, format)
        case .toneLeftInMedia(let name, let outcome):
            switch outcome {
            case .restoredFromBackup:
                String(format: String(localized: "Reading %@ left it outside its system folder, and ToneZero put the local backup copy back. That file holds the original audio again, so the silence no longer covers it. Run Check, then apply silence again if you want it silent."), name)
            case .noBackup:
                String(format: String(localized: "Reading %@ left it outside its system folder, and there is no local backup to put back. Change the system language once (Settings › General › Language & Region) so iOS regenerates the tones."), name)
            case .writeBackFailed:
                String(format: String(localized: "Reading %@ left it outside its system folder, and putting the backup copy back failed as well. Connect LocalDevVPN and try the repair again, or change the system language once to have iOS regenerate the tones."), name)
            }
        case .rollbackFailed(let reason):
            String(format: String(localized: "The change failed, and ToneZero could not put the tones it had just read back: %@. Check tone status; if a tone is missing, change the system language once so iOS regenerates the originals."), reason)
        }
    }
}

/// Preconditions for every operation that reaches the device. L1 reads the
/// interface table (offline, instant); L2 does a real tunnel round trip and is
/// only run just before an operation, never on launch.
///
/// `.unknown` means L1 passed and L2 has not failed — operations are allowed.
/// `.tunnelUnreachable` is sticky until the interface set changes or the user
/// leaves and re-enters, so the home card keeps explaining a failed probe
/// instead of silently clearing one second later.
enum ToneZeroNetworkReadiness: Equatable {
    case unknown
    case noWiFi
    case noTunnel
    case tunnelUnreachable

    var blocksOperations: Bool { self != .unknown }

    /// Shown immediately when an operation is refused, so the user knows why
    /// nothing ran instead of waiting through the read retries.
    var blockedMessage: String {
        switch self {
        case .unknown:
            return ""
        case .noWiFi:
            return String(localized: "Wi-Fi is off. ToneZero reaches the tone files through the LocalDevVPN tunnel, which does not work over cellular. Connect to Wi-Fi and try again.")
        case .noTunnel:
            return String(localized: "The loopback tunnel is not connected. Open LocalDevVPN, tap Connect, then come back and try again.")
        case .tunnelUnreachable:
            return String(localized: "The loopback tunnel looks connected but ToneZero cannot reach the device through it. Disconnect and reconnect LocalDevVPN, or restart the iPhone, then try again.")
        }
    }
}

/// Records whether the current silent tones were applied without a complete
/// original backup. The system regenerates the original disclosure tones when
/// the system language changes, so that remains the documented recovery path;
/// this flag only makes the restore flow explain it instead of pretending a
/// backup exists.
private enum ToneBackupStateCache {
    private static let key = "CallRecordingToneSilencedWithoutBackup"

    static func load() -> Bool {
        UserDefaults.standard.bool(forKey: key)
    }

    static func save(_ value: Bool) {
        UserDefaults.standard.set(value, forKey: key)
    }
}

/// Hashes of the silence files that ToneZero has generated on this device.
/// Because silence is generated per device (format + duration vary), a fixed
/// bundled file cannot be used for comparison. We record each generated
/// silence hash instead and use it to recognize "already silent" state.
private enum SilenceFingerprintCache {
    private static let key = "ToneZeroGeneratedSilenceHashes"

    static func load() -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
    }

    static func contains(_ hash: String) -> Bool {
        load().contains(hash)
    }

    static func insert(_ hash: String) {
        var set = load()
        set.insert(hash)
        UserDefaults.standard.set(Array(set), forKey: key)
    }

    static func reset() {
        UserDefaults.standard.removeObject(forKey: key)
    }
}

/// The three device actions that Shortcuts and `tonezero://` can invoke.
/// Kept framework-free so the service does not import AppIntents; each intent
/// in `ToneZeroIntents.swift` maps to exactly one of these cases.
enum ToneZeroIntentAction: String, Sendable {
    case check, silence, restore
}

/// What one intent run reports back to the caller. `summary` is a single line
/// suitable for Siri's spoken dialog and a Shortcut's text result.
struct ToneZeroIntentOutcome: Sendable {
    let ok: Bool
    let summary: String
}

@MainActor
final class CallRecordingToneService: ObservableObject {
    static let shared = CallRecordingToneService()

    /// Every device operation goes through this queue. A UI tap and a future
    /// AppIntent can arrive together; each one moves the three tone files out
    /// of their system folder and back, so two at once could move the same
    /// file twice. Serializing them here keeps the single-writer invariant
    /// without changing what any operation does once it starts.
    private let operations = ToneOperationQueue()

    /// One tone read off the device for the preview screen. The bytes are kept
    /// so the caller can both measure and play the same copy — re-reading for
    /// playback would move the file out of place a second time.
    struct ToneSample: Identifiable {
        let name: String
        let data: Data?
        let note: String?

        var id: String { name }
        var pathExtension: String { (name as NSString).pathExtension }
    }

    /// What one preview read produced: whatever could be read, plus the reason
    /// nothing could be, when that is the case.
    struct ToneReadout {
        let samples: [ToneSample]
        let error: String?
    }

    /// Whether a complete original-tone backup exists on disk. The home screen
    /// reads this to offer "Back Up Original Tones" when false and "Restore
    /// Original Tones" when true. Refreshing it only reads the Documents folder
    /// — no airlift call — so it is cheap enough to do on every appearance.
    @Published private(set) var backupReady = false
    /// Whether a background (locked-screen) run can work right now.
    ///
    /// Rebuilt from the cache manifest on every refresh: it answers the one
    /// question the home screen could not previously answer without running
    /// the action and reading a log the phone cannot show.
    @Published private(set) var silenceCacheSummary: SilenceCacheSummary = .missing
    @Published private(set) var isBusy = false
    /// Set while the setup wizard is on screen. The wizard shows each result
    /// inline, so the home screen's global alerts must not steal its sheet.
    @Published private(set) var alertsSuppressed = false
    @Published private(set) var lastError: String?
    /// Set when an operation finished successfully; the view shows it as an
    /// alert. The current tone state is deliberately not displayed: detecting it
    /// needs a device read, which is unreliable on some iOS releases.
    @Published private(set) var successMessage: String?
    /// Set by the manual tone-status check; the view shows it as an alert.
    /// Reading the tones is only ever done on explicit request because the
    /// read channel is unreliable on some iOS releases.
    @Published private(set) var verificationMessage: String?
    @Published private(set) var needsAirliftSetup = false
    /// Progress line shown while an operation runs. Updated as it moves
    /// through stages so the app visibly works instead of looking frozen.
    @Published private(set) var busyMessage: String?
    /// Combined transport readiness. Replaces the old Wi-Fi-only flag: the
    /// LocalDevVPN tunnel is just as required as Wi-Fi, and a failed L2 probe
    /// is reported here rather than as a bogus pairing failure.
    @Published private(set) var readiness: ToneZeroNetworkReadiness = .unknown
    /// Independent L1 signals, published so the setup step can show each row
    /// truthfully. Deriving both rows from `readiness` made the tunnel row go
    /// red whenever Wi-Fi was off, even though the tunnel was up.
    @Published private(set) var wifiUp = false
    @Published private(set) var tunnelUp = false
    /// Session-only acknowledgement of the "system not verified" warning. It
    /// is deliberately not persisted: a new launch asks again, and nothing is
    /// ever permanently unlocked by a tap.
    @Published private(set) var systemWarningAcknowledged = false
    /// Set when a failed read may have left a tone outside its system folder.
    /// A missing disclosure tone changes how calls behave, so it is surfaced as
    /// a card with a repair action instead of only being written to the log.
    @Published private(set) var repairNotice: ToneRepairNotice?
    /// L2 probe result cache. A successful probe is trusted for 5 s, a failed
    /// one for 2 s (so a just-connected VPN can be retried promptly). Any L1
    /// change invalidates it immediately.
    private struct ProbeCache {
        private(set) var ok: Bool = false
        private(set) var at: Date = .distantPast

        var isValid: Bool {
            let ttl: TimeInterval = ok ? 5 : 2
            return Date().timeIntervalSince(at) < ttl
        }

        mutating func store(_ value: Bool) {
            ok = value
            at = Date()
        }

        mutating func invalidate() {
            at = .distantPast
        }
    }

    private var probeCache = ProbeCache()
    private var lastWiFi: Bool?
    private var lastTunnel: Bool?

    /// The last complete read of all three tones, reused for a few minutes.
    ///
    /// Every read is three move-and-restore round trips, so two taps in a row
    /// used to move the files twice for the same answer. The cache is only ever
    /// filled from a read where every required tone came back (a partial read
    /// would let a later step think a file is unreadable when it is fine), and
    /// it is dropped by every write: a cached value always means "what was on
    /// the device after the last write", never "before it".
    private struct ToneReadCache {
        let tones: [Data?]
        let at: Date

        static let lifetime: TimeInterval = 600

        var isValid: Bool {
            Date().timeIntervalSince(at) < Self.lifetime
        }
    }

    private var readCache: ToneReadCache?

    private enum AccessBackend {
        case airlift(pairingPath: String)
    }

    private struct ToneFile {
        let name: String
        let systemPath: String
        let backupName: String
        let resourceName: String
        let resourceExtension: String
        /// Not shipped on every iOS release; a missing or unreadable optional
        /// tone never blocks an operation.
        let optional: Bool
        /// Other places this tone has been seen. Only tried after `systemPath`
        /// fails, never before it: reading a tone is a move-and-restore through
        /// AirTraffic, so each extra path is another chance to leave a file in
        /// Media. Probing every candidate on every check would trade a wrong
        /// answer for a broken device.
        var fallbackPaths: [String] = []
        /// The original file's own extension — used as a container hint when
        /// probing the on-device original to generate a matching silent tone.
        var originalExtension: String {
            (name as NSString).pathExtension
        }
    }

    private let files = [
        ToneFile(
            name: "StartDisclosureWithTone.m4a",
            systemPath: "/var/mobile/Library/CallServices/Greetings/default/StartDisclosureWithTone.m4a",
            backupName: "StartDisclosureWithTone.m4a",
            resourceName: "ToneZeroStartSilence",
            resourceExtension: "m4a",
            optional: false
        ),
        ToneFile(
            name: "StartDisclosure.caf",
            systemPath: "/var/mobile/Library/CallServices/Greetings/default/StartDisclosure.caf",
            backupName: "StartDisclosure.caf",
            resourceName: "ToneZeroStartSilence",
            resourceExtension: "caf",
            optional: true
        ),
        ToneFile(
            name: "StopDisclosure.caf",
            systemPath: "/var/mobile/Library/CallServices/Greetings/default/StopDisclosure.caf",
            backupName: "StopDisclosure.caf",
            resourceName: "ToneZeroStopSilence",
            resourceExtension: "caf",
            optional: false
        )
    ]

    /// Backup location. Old installs stored originals in `AirBeepBackups`;
    /// the first access migrates that folder to `ToneZeroBackups` and fills any
    /// gaps if both folders already exist.
    private static let documentsDirectory = FileManager.default.urls(
        for: .documentDirectory, in: .userDomainMask
    )[0]

    /// Kept only so pre-rename backups stay readable if a migration is blocked.
    private static let legacyBackupDirectoryURL = documentsDirectory
        .appending(path: "AirBeepBackups", directoryHint: .isDirectory)

    private static let backupMigration: Void = {
        let fm = FileManager.default
        let legacy = legacyBackupDirectoryURL
        let current = documentsDirectory
            .appending(path: "ToneZeroBackups", directoryHint: .isDirectory)

        guard fm.fileExists(atPath: legacy.path) else { return }

        if !fm.fileExists(atPath: current.path) {
            do {
                try fm.moveItem(at: legacy, to: current)
                ToneZeroLog.shared.append("backup: migrated legacy backup folder to ToneZeroBackups")
            } catch {
                ToneZeroLog.shared.append(
                    "backup: legacy folder migration failed — \(error.localizedDescription)"
                )
            }
            return
        }

        // Both folders exist: fill only missing names, never overwrite a
        // newer backup that ToneZero already wrote.
        do {
            try fm.createDirectory(at: current, withIntermediateDirectories: true)
        } catch {
            ToneZeroLog.shared.append(
                "backup: could not open backup folder — \(error.localizedDescription)"
            )
            return
        }
        for name in ["StartDisclosureWithTone.m4a", "StartDisclosure.caf", "StopDisclosure.caf"] {
            let from = legacy.appending(path: name)
            let to = current.appending(path: name)
            guard fm.fileExists(atPath: from.path), !fm.fileExists(atPath: to.path) else { continue }
            do {
                try fm.copyItem(at: from, to: to)
                ToneZeroLog.shared.append("backup: migrated legacy \(name)")
            } catch {
                ToneZeroLog.shared.append(
                    "backup: could not migrate legacy \(name) — \(error.localizedDescription)"
                )
            }
        }
    }()

    static var backupDirectoryURL: URL {
        _ = backupMigration
        return documentsDirectory
            .appending(path: "ToneZeroBackups", directoryHint: .isDirectory)
    }

    private var backupDirectory: URL { Self.backupDirectoryURL }

    private init() {
        // Log the OS build once per launch. The version number alone cannot
        // tell 27.2 beta 2 (works) from 27.2 beta 3 (closed), so a report
        // without the build is not diagnosable afterwards.
        ToneZeroLog.shared.append(
            "system: \(SystemCompatibility.currentVersionDescription) "
                + "build=\(SystemCompatibility.currentBuild ?? "unknown") "
                + "support=\(String(describing: SystemCompatibility.support))"
        )
    }

    /// Refreshes what can be known without touching the device.
    ///
    /// The current tone is deliberately *not* detected here: that needs an
    /// airlift read, which is unreliable on some iOS releases and would surface
    /// a spurious error on every launch. Only the backup state is refreshed,
    /// which is a plain Documents folder check.
    func refresh() {
        guard !isBusy else { return }
        // Entering the app (or dismissing Setup after toggling the VPN) is the
        // moment to forget an old L2 verdict: re-probe on the next operation.
        probeCache.invalidate()
        // Same for the cached read: a language change or a reboot rewrites the
        // tones while ToneZero is not looking, and a stale answer here would be
        // reported as the current state.
        readCache = nil
        if readiness == .tunnelUnreachable { readiness = .unknown }
        updateNetworkState()
        refreshBackupState()
        // Cheap: reads one small JSON file, no hashing, no device call. If the
        // silence settings moved while this screen was away, the cached bytes
        // are re-lengthened first so the line below reports the truth.
        syncSilenceCacheWithSettings()
        silenceCacheSummary = SilenceCache.summary()
        // Records a restart or a system-environment change if either happened
        // since the last visit, then republishes the state line.
        ToneZeroStatusStore.shared.sync(backupReady: backupReady)
        needsAirliftSetup = false
        lastError = nil
        successMessage = nil
        ToneZeroLog.shared.append("refresh: backupReady = \(backupReady)")
    }

    /// Re-reads only the transport state, for the scene becoming active again.
    /// Deliberately narrower than `refresh()`: that one clears the alert
    /// messages, and returning from the background must not eat a result the
    /// user has not read yet. Returning is also how the VPN gets toggled, so a
    /// stale "tunnel unreachable" is cleared to allow a fresh probe.
    func refreshNetworkState() {
        probeCache.invalidate()
        if readiness == .tunnelUnreachable { readiness = .unknown }
        updateNetworkState()
    }

    /// Forgets the cached tone read.
    ///
    /// Called when the app returns to the foreground: a language change or a
    /// reboot rewrites the tones while ToneZero is not looking, so the previous
    /// answer must not survive the trip through another app.
    func invalidateToneReadCache() {
        readCache = nil
    }

    /// L1 only: both Wi-Fi and a tunnel interface are needed for any device
    /// operation. Reads the interface table — no probe, no delay. An L1 change
    /// invalidates the cached L2 result and clears a sticky failure, because
    /// the user may just have connected or disconnected the VPN.
    private func updateNetworkState() {
        let wifi = NetworkStatus.wifiActive
        let tunnel = NetworkStatus.loopbackTunnelActive
        wifiUp = wifi
        tunnelUp = tunnel
        let changed = lastWiFi != wifi || lastTunnel != tunnel
        lastWiFi = wifi
        lastTunnel = tunnel
        if changed {
            probeCache.invalidate()
            if readiness == .tunnelUnreachable { readiness = .unknown }
        }

        let next: ToneZeroNetworkReadiness
        if !wifi {
            next = .noWiFi
        } else if !tunnel {
            next = .noTunnel
        } else if readiness == .tunnelUnreachable {
            // Only a failed L2 probe keeps L1-passing state blocked. It is
            // cleared above when the interface set changes and by every
            // manual re-check.
            next = .tunnelUnreachable
        } else {
            // L1 is satisfied and no probe has failed — back to the neutral
            // state. Keeping the previous value here used to strand the app in
            // `.noWiFi` / `.noTunnel` forever, so turning Wi-Fi or the VPN back
            // on was never reflected and operations stayed refused.
            next = .unknown
        }
        if readiness != next {
            readiness = next
        }
        ToneZeroLog.shared.append(
            "network: wifi=\(wifi) tunnel=\(tunnel) readiness=\(next)"
        )
    }

    /// Whether the home screen should show the system-version warning. A
    /// supported release, or one the user has already acknowledged this
    /// session, shows nothing. A patched release never shows it: that one gets
    /// its own card, because there is nothing to acknowledge your way past.
    var showsSystemWarning: Bool {
        let support = SystemCompatibility.support
        return support != .supported && support != .patched && !systemWarningAcknowledged
    }

    /// Apple closed the escape, so no device operation can work.
    var isSystemPatched: Bool {
        SystemCompatibility.blocksOperations
    }

    func acknowledgeSystemWarning() {
        systemWarningAcknowledged = true
        ToneZeroLog.shared.append(
            "system: warning acknowledged on \(SystemCompatibility.currentVersionDescription)"
        )
    }

    private var systemWarningMessage: String {
        switch SystemCompatibility.support {
        case .supported:
            return ""
        case .unverified:
            return String(
                format: String(localized: "%@ has not been verified with ToneZero. Tap \"Continue Anyway\" on the home screen to try it — whether the tone files can be read is decided by the actual operation, not by this list."),
                SystemCompatibility.currentVersionDescription
            )
        case .knownUnsupported:
            return String(
                format: String(localized: "%@ is outside ToneZero's supported range, so the tone files are unlikely to be reachable. You can still tap \"Continue Anyway\" on the home screen and try."),
                SystemCompatibility.currentVersionDescription
            )
        case .patched:
            return String(
                format: String(localized: "%@ is past the release where Apple closed the AirTraffic file channel, so nothing can be read or written here. Change the system language once (Settings › General › Language & Region) and iOS rebuilds the original tones itself."),
                SystemCompatibility.currentVersionDescription
            )
        }
    }

    // MARK: - Operation preflight

    /// Runs before any device operation. L1 (`readiness`) fails instantly;
    /// only when it passes do we spend a bounded L2 probe. Returns false and
    /// sets a user-facing error when the transport is not usable, so the caller
    /// never enters the Rust retry chain that made failures take tens of
    /// seconds and look like a broken pairing.
    private func prepareForOperation() async -> Bool {
        // Hard gate, not a warning. From iOS 27.2 the escape cannot put a file
        // back, and reading is a move-and-restore: the tone is moved into Media,
        // read there, and written back through the exact channel Apple closed.
        // A read would therefore take a tone out and leave it out — and the
        // write-back that used to be the safety net is the same closed channel.
        // So nothing runs here, on purpose, not even a read.
        if SystemCompatibility.blocksOperations {
            needsAirliftSetup = false
            lastError = systemWarningMessage
            successMessage = nil
            verificationMessage = nil
            busyMessage = nil
            repairNotice = nil
            ToneZeroLog.shared.append(
                "system: every operation refused — AirTraffic channel closed on \(SystemCompatibility.currentVersionDescription)"
            )
            ToneZeroLog.shared.flushToDisk()
            return false
        }

        // Advisory version gate: one tap on the home card is enough for this
        // session. Never persisted, never a permanent lockout — an untested
        // release may still have the tone files and must be allowed to try.
        if showsSystemWarning {
            needsAirliftSetup = false
            lastError = systemWarningMessage
            successMessage = nil
            verificationMessage = nil
            busyMessage = nil
            ToneZeroLog.shared.append("system: operation refused before warning acknowledgement")
            ToneZeroLog.shared.flushToDisk()
            return false
        }

        updateNetworkState()
        guard !readiness.blocksOperations else {
            refuseForNetwork(readiness)
            return false
        }

        // With no pairing file the probe cannot run, and failing it here would
        // mislabel a missing pairing as a dead tunnel. Let accessBackend()
        // report `.pairingRequired` so the correct setup card is shown.
        let pairingPath = PairingController.pairingFilePath()
        let attributes = try? FileManager.default.attributesOfItem(atPath: pairingPath)
        let size = attributes?[.size] as? Int ?? 0
        guard size > 0 else { return true }

        // L1 passed — tell the user we are checking the tunnel before the
        // probe, so the app looks alive during the (cached or up-to-3s) check.
        setStage(String(localized: "Checking the loopback connection…"))
        let reachable = await probeTunnelIfNeeded()
        guard reachable else {
            readiness = .tunnelUnreachable
            refuseForNetwork(.tunnelUnreachable)
            return false
        }
        return true
    }

    /// L2: a real container read through the tunnel, capped at 3 s by the
    /// engine. Results are cached briefly so consecutive operations do not
    /// each pay the round trip.
    private func probeTunnelIfNeeded() async -> Bool {
        if probeCache.isValid { return probeCache.ok }
        let ok = await TendiesEngine.shared.probeReachable(
            pairingPath: PairingController.pairingFilePath()
        )
        probeCache.store(ok)
        ToneZeroLog.shared.append("network: tunnel probe ok=\(ok) (cached)")
        return ok
    }

    private func refuseForNetwork(_ state: ToneZeroNetworkReadiness) {
        needsAirliftSetup = false
        lastError = state.blockedMessage
        successMessage = nil
        verificationMessage = nil
        busyMessage = nil
        ToneZeroLog.shared.append("network: operation refused, readiness=\(state)")
        ToneZeroLog.shared.flushToDisk()
    }

    /// Updates the single progress line shown on the home card. Called at each
    /// stage so a long operation visibly advances instead of looking frozen.
    private func setStage(_ message: String) {
        busyMessage = message
    }

    func setAlertsSuppressed(_ value: Bool) {
        alertsSuppressed = value
    }

    func clearError() {
        lastError = nil
    }

    func clearSuccess() {
        successMessage = nil
    }

    func clearVerification() {
        verificationMessage = nil
    }

    /// Called when the setup wizard closes. The wizard keeps its own copy of
    /// each result, so no stale success/error message should follow
    /// the user back to the home screen.
    func clearTransientFeedback() {
        lastError = nil
        successMessage = nil
        verificationMessage = nil
    }

    /// Saves whatever originals can be read as a convenience copy.
    ///
    /// A backup is no longer a gate: iOS regenerates the originals when the
    /// system language changes, so a partial or missing copy is recoverable.
    /// Keeping this action simply means the user can restore with one tap
    /// instead of going through Settings.
    func backupOriginalTones() async {
        await operations.enqueue { await self.backupOriginalTonesBody() }
    }

    private func backupOriginalTonesBody() async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        guard await prepareForOperation() else { return }
        ToneZeroLog.shared.append("backupOriginalTones: start")

        await withBusyScreen(String(localized: "Backing up original call recording tones")) { [self] in
            do {
                NetworkStatus.syncTargetHostsToAirlift()

                let backend = try accessBackend()
                setStage(String(localized: "Reading the original tones…"))
                let current = await readTonesTolerant(using: backend)
                let readable = zip(files, current).filter { $0.1 != nil }
                guard !readable.isEmpty else {
                    throw CallRecordingToneError.toneReadFailed(files[0].name, "no data")
                }
                // Decide from the waveform, not from a generated comparison
                // file: an English LPCM CAF may not be reproducible by the
                // generator but is still a valid original to keep.
                if readable.allSatisfy({ toneIsSilent($0.1, file: $0.0) }) {
                    refreshBackupState()
                    finishSuccess(
                        String(localized: "The tones on this device are already silent. Change the system language once to regenerate the originals, then back them up.")
                    )
                    ToneZeroLog.shared.append("backupOriginalTones: device already silent")
                    return
                }

                try ensureBackup(current)
                refreshBackupState()
                finishSuccess(
                    backupReady
                        ? String(localized: "The original recording tones were backed up. You can silence them now.")
                        : String(localized: "Some tones could not be read, so the backup is incomplete. Change the system language once to regenerate them, then back up again.")
                )
                ToneZeroLog.shared.append("backupOriginalTones: backupReady=\(backupReady)")
            } catch {
                reportOperationError(error)
            }
        }
    }

    func applySilentTone() async {
        await operations.enqueue { await self.applySilentToneBody() }
    }

    /// Single entry point for AppIntents and `tonezero://`.
    ///
    /// The public operations are fire-and-forget: they write their result into
    /// `@Published` state for the UI. An intent instead needs one line back to
    /// speak, so this clears the sticky feedback, runs the same body, and reads
    /// the result — all inside one queue slot. It deliberately calls the
    /// `*Body` methods directly rather than the public wrappers: nesting
    /// `enqueue` inside `enqueue` would deadlock the chain. The body's own
    /// `isBusy` guard, preflight and rollback are untouched.
    func runIntentAction(_ action: ToneZeroIntentAction) async -> ToneZeroIntentOutcome {
        await operations.enqueue {
            self.lastError = nil
            self.successMessage = nil
            self.verificationMessage = nil
            // Which caller this was, and where the app was at that moment.
            // Without it a run cannot be told apart from a screen tap: both
            // end up in the same `applySilentTone: start` line, and "the app
            // silenced itself after a reboot" is exactly the kind of report
            // this line settles. Read once, so the branch below cannot see a
            // different answer than the one logged.
            let onScreen = self.isOnScreen
            ToneZeroLog.shared.append(
                "intent: \(action.rawValue), onScreen=\(onScreen) at \(ToneZeroLog.stamp())"
            )
            switch action {
            case .check:
                await self.verifyToneStatusBody()
            case .silence:
                // Two paths, chosen by where the app is, not by what the caller
                // wanted. On screen the full run can read the tones and verify
                // the result — reads move a file out of its folder and back, so
                // they are only safe while the process is guaranteed to stay
                // alive. Behind a Shortcut (locked screen, automation) the app
                // has a short background budget, so it writes the cached
                // silence in one round trip and never reads.
                if onScreen {
                    await self.applySilentToneBody()
                } else {
                    await self.applyCachedSilenceBody()
                }
            case .restore:
                await self.restoreSystemToneBody()
            }
            if let error = self.lastError {
                return ToneZeroIntentOutcome(ok: false, summary: error)
            }
            let message = self.successMessage ?? self.verificationMessage
                ?? String(localized: "The action completed.")
            return ToneZeroIntentOutcome(ok: true, summary: message)
        }
    }

    /// Whether the app is actually on screen.
    ///
    /// A background intent reports `.background` (and briefly `.inactive`
    /// while the scene settles), so anything other than `.active` is treated as
    /// "cannot afford to read". Guessing wrong in that direction costs one
    /// foreground run; guessing wrong the other way can leave a tone outside
    /// its folder with no process left to put it back.
    private var isOnScreen: Bool {
        UIApplication.shared.applicationState == .active
    }

    /// The read-free silence path, used when the app cannot be brought forward.
    ///
    /// It writes the bytes a previous full run already produced for this exact
    /// device, in one round trip, and skips the read-back check. Three gates
    /// come before the write, all local:
    ///
    /// - a usable backup must exist, so restore stays possible;
    /// - the cache must match this OS build, system language and generator;
    /// - the cached bytes must still hash to what the manifest recorded.
    ///
    /// Any miss is a refusal, never a fallback to the full run: falling back
    /// would perform reads in exactly the situation reads are unsafe in.
    private func applyCachedSilenceBody() async {
        guard !isBusy else { return }
        isBusy = true
        defer {
            isBusy = false
            busyMessage = nil
        }

        let timer = OperationTimer("silence-fast")
        ToneZeroLog.shared.append("applyCachedSilence: start (background)")
        setStage(String(localized: "Writing the cached silence…"))
        // Deliberately no `KeepAlive` here: that keeps the app alive with an
        // audio session, and this target has no audio background mode, so the
        // session would be cut the moment the app leaves the screen. The intent
        // itself holds a runtime assertion for the duration of `perform()`,
        // which is what a single write needs.

        if SystemCompatibility.blocksOperations {
            lastError = systemWarningMessage
            ToneZeroLog.shared.append("applyCachedSilence: refused — blocked on \(SystemCompatibility.currentVersionDescription)")
            timer.mark("blocked")
            return
        }
        if showsSystemWarning {
            lastError = systemWarningMessage
            ToneZeroLog.shared.append("applyCachedSilence: refused — system warning not acknowledged")
            timer.mark("blocked")
            return
        }

        // No tunnel probe here: the write is its own reachability test, and a
        // probe would double the round trips this path exists to avoid. The
        // write's error is mapped the same way a probe failure would be.
        updateNetworkState()
        guard !readiness.blocksOperations else {
            refuseForNetwork(readiness)
            timer.mark("blocked")
            return
        }

        refreshBackupState()
        guard backupReady else {
            lastError = String(localized: "No usable original backup, so quick silence was skipped. Open ToneZero and silence once.")
            ToneZeroLog.shared.append("applyCachedSilence: refused — no usable backup")
            timer.mark("refused")
            return
        }

        switch loadSilenceCache() {
        case .unusable(let failure):
            lastError = String(
                format: String(localized: "The cached silence is not usable: %@. Open ToneZero and silence once to rebuild it."),
                failure.message
            )
            ToneZeroLog.shared.append("applyCachedSilence: refused — cache \(failure)")
            timer.mark("refused")
        case .ready(let snapshot):
            timer.mark("cache")
            do {
                NetworkStatus.syncTargetHostsToAirlift()
                let backend = try accessBackend()
                try await sendTones(snapshot.tones, using: backend)
                timer.mark("write")
                // No read-back: the write channel's return code is the source
                // of truth, and a re-read here would defeat the whole point.
                ToneZeroStatusStore.shared.noteApplied(readBack: false)
                finishSuccess(String(localized: "The recording tones were silenced (quick mode)."))
                ToneZeroLog.shared.append("applyCachedSilence: success")
            } catch {
                timer.mark("write failed")
                reportOperationError(error)
            }
        }
    }

    /// Validates the on-disk cache against the tones this build manages.
    ///
    /// The required/allowed split is the same for both callers: a tone the app
    /// cannot live without must be present, and a file an older build wrote
    /// must never be pushed into the system folder by this one.
    private func loadSilenceCache() -> SilenceCacheState {
        // The bytes' length, not their format, is what a settings change
        // breaks. Rebuilding them here keeps both callers — the foreground run
        // and a locked-screen Shortcut — working after the slider moved.
        syncSilenceCacheWithSettings()
        return SilenceCache.load(
            requiredNames: files.filter { !$0.optional }.map(\.name),
            allowedNames: Set(files.map(\.name))
        )
    }

    /// Brings the cached silent bytes to the length and mode selected now.
    ///
    /// Local work only: the generator uses its input as a format template, so
    /// the cached file can stand in for the original and no device session is
    /// opened. Without this, moving the slider made the cache "unusable — the
    /// silence length changed", and both quick mode and every Shortcut refused
    /// until the user silenced again with the screen unlocked.
    @discardableResult
    private func syncSilenceCacheWithSettings() -> Bool {
        let mode = SilenceDuration.mode
        let bundled = mode == .bundled ? bundledSilenceBytes() : [:]
        let outcome = SilenceCache.rebuildIfNeeded(
            mode: mode,
            bundledTones: bundled,
            fallbackOriginals: { [self] in backupOriginalDurations() }
        )
        switch outcome {
        case .notNeeded:
            return false
        case .rebuilt(let count):
            ToneZeroLog.shared.append(
                "silenceCache: rebuilt \(count) tones for mode="
                + "\(mode.rawValue) (\(String(format: "%.2f", SilenceDuration.seconds))s) "
                + "— \(SilenceCache.describe())"
            )
            silenceCacheSummary = SilenceCache.summary()
            return true
        case .failed(let reason):
            ToneZeroLog.shared.append(
                "silenceCache: could not follow the settings — \(reason); "
                + "the next unlocked run rebuilds it from the device"
            )
            return false
        }
    }

    /// Called by Settings as the slider moves, so the locked-screen copy is
    /// rebuilt in the same breath and the row that reports it is never stale.
    @discardableResult
    func followSilenceSettings() -> SilenceCacheSummary {
        syncSilenceCacheWithSettings()
        silenceCacheSummary = SilenceCache.summary()
        return silenceCacheSummary
    }

    /// Drops the cached copy and republishes the state the home screen shows.
    /// One call site instead of the view clearing files and the two screens
    /// disagreeing about what is on disk.
    func forgetSilenceCache() {
        SilenceCache.clear()
        silenceCacheSummary = SilenceCache.summary()
        ToneZeroLog.shared.append("silenceCache: forgotten by the user")
    }

    /// The fixed shortest files, keyed by the system tone name they replace.
    private func bundledSilenceBytes() -> [String: Data] {
        var out: [String: Data] = [:]
        for file in files {
            guard let url = resourceURL(for: file), let data = try? Data(contentsOf: url) else {
                continue
            }
            out[file.name] = data
        }
        return out
    }

    /// Original lengths from the backup folder, for a cache written before the
    /// manifest recorded them. Three local probes, only on a re-length.
    private func backupOriginalDurations() -> [String: Double] {
        var out: [String: Double] = [:]
        for file in files {
            let url = backupURL(for: file)
            guard FileManager.default.fileExists(atPath: url.path),
                  case .success(let spec) = SilenceGenerator.probe(url: url),
                  spec.duration > 0 else { continue }
            out[file.name] = spec.duration
        }
        return out
    }

    /// Keeps the bytes a full run just wrote, so the next background run can
    /// write them again without reading anything.
    ///
    /// These are exactly the bytes that went to the device, including the
    /// bundled fallback for a slot whose original could not be read: caching
    /// them reproduces what the full path already did rather than inventing a
    /// different file. A slot with no silence at all aborts the whole save,
    /// because a cache missing one tone is worse than no cache — the fast path
    /// would then leave one announcement audible and call it success.
    private func cacheSilence(originals: [Data?], silence: [Data?]) {
        var tones: [(name: String, silence: Data, sourceHash: String?, originalSeconds: Double?)] = []
        for (index, file) in files.enumerated() {
            guard let data = silence.indices.contains(index) ? silence[index] : nil else {
                ToneZeroLog.shared.append(
                    "cacheSilence: skipped — no silence for \(file.name)"
                )
                return
            }
            let original = originals.indices.contains(index) ? originals[index] : nil
            // The original's own length is recorded so the cache can be
            // re-lengthened from itself when the slider moves, without reading
            // anything off the device and without guessing a ceiling.
            let originalSeconds = original.flatMap { data -> Double? in
                guard case .success(let spec) = SilenceGenerator.probe(
                    data, pathExtension: file.originalExtension), spec.duration > 0
                else { return nil }
                return spec.duration
            }
            tones.append((
                file.name, data,
                original.map { SilenceGenerator.sha256($0) },
                originalSeconds
            ))
        }
        do {
            try SilenceCache.save(tones: tones)
            ToneZeroLog.shared.append("cacheSilence: saved \(tones.count) tones — \(SilenceCache.describe())")
            // The home screen's "can a locked run work" line is derived from
            // this, so it has to change the moment the cache does.
            silenceCacheSummary = SilenceCache.summary()
        } catch {
            // The cache is an optimisation. Failing to write it must never fail
            // a silence that already succeeded on the device.
            ToneZeroLog.shared.append(
                "cacheSilence: could not save — \(error.localizedDescription)"
            )
        }
    }

    private func applySilentToneBody() async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        let timer = OperationTimer("silence")
        guard await prepareForOperation() else { return }
        timer.mark("prepare")
        ToneZeroLog.shared.append("applySilentTone: start")

        await withBusyScreen(String(localized: "Applying silence to call recording tones")) { [self] in
            do {
                // The interface set may have changed since launch (VPN enabled,
                // Wi-Fi subnet changed) — refresh the tunnel candidates first.
                NetworkStatus.syncTargetHostsToAirlift()

                let backend = try accessBackend()

                // A usable cache turns the manual run into the same single
                // write the background path uses. The bytes do not change
                // between runs, so reading all three tones back — about seven
                // seconds each over the tunnel — only re-derives what is
                // already on disk.
                //
                // Two conditions keep it safe. A real original backup must
                // exist: the read is what stops a silence from being recorded
                // over the only copy of the originals. And the cache's
                // environment key must still match, so a system update or a
                // language change falls through to the full read, which is the
                // only way to learn the format iOS rebuilt underneath us.
                refreshBackupState()
                if backupReady, case .ready(let snapshot) = loadSilenceCache() {
                    setStage(String(localized: "Writing the cached silence…"))
                    try await sendTones(snapshot.tones, using: backend)
                    timer.mark("write(cached)")
                    ToneZeroStatusStore.shared.noteApplied(readBack: false)
                    finishSuccess(
                        String(localized: "The recording tones were silenced from the cache, without reading them back. Use the Check action to confirm.")
                    )
                    ToneZeroLog.shared.append(
                        "applySilentTone: cached write (\(snapshot.tones.count) tones), no read"
                    )
                    return
                }

                // Why the cache was not used, so a slow run explains itself.
                switch silenceCacheSummary {
                case .ready:
                    break
                case .missing:
                    ToneZeroLog.shared.append("applySilentTone: no cache yet, reading")
                case .stale(let reason):
                    ToneZeroLog.shared.append("applySilentTone: cache stale (\(reason)), reading")
                }

                setStage(String(localized: "Reading the original tones…"))
                let current = await readTonesTolerant(using: backend)
                timer.mark("read")

                // "Already silent" is a waveform decision. Generate a
                // replacement only after that check fails, so a format the
                // generator cannot rebuild never blocks a no-op.
                if current.count == files.count,
                   zip(files, current).allSatisfy({ $0.1 != nil && toneIsSilent($0.1, file: $0.0) }) {
                    refreshBackupState()
                    // The device is silent, but possibly at an older length.
                    // A slider change must still take effect: if the installed
                    // bytes do not match the selected length and a usable
                    // original backup exists, regenerate from the backup and
                    // write again. Without a backup there is nothing to derive
                    // the new length from, so keep the old no-op behaviour.
                    let backups = (try? readBackupsTolerant()) ?? []
                    if !deviceSilenceMatchesTarget(current, originals: backups),
                       isUsableBackup(backups) {
                        ToneZeroLog.shared.append(
                            "applySilentTone: already silent at a different length, rebuilding from backup"
                        )
                        let rebuilt = try silentTones(for: backups)
                        try await writeTones(rebuilt, using: backend)
                        cacheSilence(originals: backups, silence: rebuilt)
                        ToneZeroStatusStore.shared.noteApplied(readBack: false)
                        finishSuccess(String(localized: "The recording tones were silenced at the new length."))
                        ToneZeroLog.shared.append("applySilentTone: rebuilt at new length")
                        return
                    }
                    ToneZeroStatusStore.shared.noteApplied(readBack: true)
                    // A device that was already silent before this build has no
                    // cache yet, and an automation would refuse every trigger
                    // until the tones were restored and silenced again. What is
                    // on the device right now is exactly what a background run
                    // should write, so record it as the cache.
                    cacheSilence(
                        originals: [Data?](repeating: nil, count: files.count),
                        silence: current
                    )
                    finishSuccess(String(localized: "The recording tones are already silent."))
                    ToneZeroLog.shared.append("applySilentTone: already silent")
                    return
                }

                // A backup is a convenience now, not a gate: iOS rebuilds the
                // originals after a language change. Save whatever can be read
                // but continue even if the folder is unwritable.
                do {
                    try ensureBackup(current)
                } catch {
                    ToneZeroLog.shared.append(
                        "applySilentTone: backup skipped — \(error.localizedDescription)"
                    )
                }
                refreshBackupState()
                let haveBackup = backupReady
                ToneZeroLog.shared.append(
                    "applySilentTone: backupReady=\(haveBackup), writing silence"
                )

                // The one limit that remains is technical, not about backups:
                // silence is generated with the original's codec, sample rate,
                // channels and duration. A silent file in the wrong format can
                // disable call recording, so every required original must have
                // been read. iOS regenerates them on a language change.
                let unreadableRequired = files.enumerated().compactMap { index, file -> String? in
                    guard !file.optional else { return nil }
                    guard let data = current.indices.contains(index) ? current[index] : nil,
                          !data.isEmpty else { return file.name }
                    return nil
                }
                guard unreadableRequired.isEmpty else {
                    throw CallRecordingToneError.toneReadFailed(
                        unreadableRequired[0], "no data"
                    )
                }
                let silent = try silentTones(for: current)
                timer.mark("generate")

                do {
                    setStage(String(localized: "Writing silence to the device…"))
                    let verified = try await writeTones(silent, using: backend)
                    timer.mark(verified ? "write+verify" : "write")
                    ToneBackupStateCache.save(!haveBackup)
                    // The bytes that just went to the device are also the ones a
                    // background run will write later, so keep them. A failed
                    // re-read does not disqualify them: the write channel
                    // reported success, and the cache is only ever read back
                    // when the environment still matches the one it was made in.
                    cacheSilence(originals: current, silence: silent)
                    // `verified` means the write channel re-read the tones and
                    // they matched, which is a real confirmation, not a guess.
                    ToneZeroStatusStore.shared.noteApplied(readBack: verified)
                    if verified {
                        finishSuccess(
                            haveBackup
                                ? String(localized: "The recording tones were silenced.")
                                : String(localized: "The recording tones were silenced. Change the system language once if you want the originals back.")
                        )
                    } else {
                        // The write channel reported success but the read-back
                        // could not confirm it (the read channel is unreliable
                        // on some iOS releases). Say so instead of claiming a
                        // verified success, and point at the manual check.
                        finishSuccess(
                            String(localized: "The silence was written, but the result could not be verified automatically. Use \"Check tone status\" to confirm.")
                        )
                    }
                    ToneZeroLog.shared.append("applySilentTone: success")
                } catch {
                    ToneZeroLog.shared.append(
                        "operation failed, rolling back: \(error.localizedDescription)"
                    )
                    do {
                        try await self.writeTones(current, using: backend)
                    } catch let rollbackError {
                        // Never swallow a failed rollback: the device may be
                        // left with a partially applied change, and reporting
                        // only the original error would hide that.
                        let reason = rollbackError.localizedDescription
                        ToneZeroLog.shared.append("rollback failed: \(reason)")
                        throw CallRecordingToneError.rollbackFailed(reason)
                    }
                    throw error
                }
            } catch {
                self.reportOperationError(error)
            }
        }
    }

    /// Reads the disclosure tones on demand and reports what they actually
    /// sound like.
    ///
    /// The verdict now comes from the decoded waveform, not from a byte
    /// comparison against regenerated silence. The old comparison answered "is
    /// this the same file I wrote last time", so any silence this app had not
    /// produced itself — another tool's, an earlier install's, one generated
    /// before the fingerprint cache was cleared — was reported as "the original
    /// tones are still in place" on a device that was already silent.
    ///
    /// Still a manual action: the read channel moves each file out of place and
    /// back, so it must never run automatically or gate an operation.
    func verifyToneStatus() async {
        await operations.enqueue { await self.verifyToneStatusBody() }
    }

    private func verifyToneStatusBody() async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        let timer = OperationTimer("check")
        guard await prepareForOperation() else { return }
        timer.mark("prepare")
        ToneZeroLog.shared.append("verifyToneStatus: start")

        await withBusyScreen(String(localized: "Checking the recording tone status")) { [self] in
            do {
                NetworkStatus.syncTargetHostsToAirlift()

                let backend = try accessBackend()
                setStage(String(localized: "Reading the tone files…"))
                let current = await readTonesTolerant(using: backend)
                timer.mark("read")

                // Reading is only half the wait: decoding three files and
                // measuring their peaks takes a moment too, and without this
                // the card would still claim it was reading.
                setStage(String(localized: "Measuring the waveform…"))
                var measured: [(file: ToneFile, loudness: ToneLoudness)] = []
                var missingRequired: [String] = []

                for (index, file) in files.enumerated() {
                    let data = current.indices.contains(index) ? current[index] : nil
                    guard let data, !data.isEmpty else {
                        if !file.optional { missingRequired.append(file.name) }
                        continue
                    }
                    guard let loudness = ToneLoudnessMeter.measure(
                        data, pathExtension: file.originalExtension
                    ) else {
                        // Undecodable is not silence. Treat it as unmeasured so
                        // it can never be reported as a quiet tone.
                        ToneZeroLog.shared.append(
                            "verifyToneStatus: \(file.name) is not decodable audio (\(data.count) bytes)"
                        )
                        if !file.optional { missingRequired.append(file.name) }
                        continue
                    }
                    ToneZeroLog.shared.append(
                        "verifyToneStatus: \(file.name) peak \(loudness.peakLabel), "
                        + "\(loudness.durationLabel), \(data.count) bytes"
                    )
                    measured.append((file, loudness))
                }
                timer.mark("measure")

                guard !measured.isEmpty else {
                    verificationMessage = String(
                        localized: "The tone status could not be checked: no tone file could be read on this iOS release. The last change may or may not have taken effect."
                    )
                    ToneZeroLog.shared.append("verifyToneStatus: unreadable")
                    return
                }

                let audible = measured
                    .filter { !$0.loudness.isSilent }
                    .sorted { $0.loudness.peakDBFS > $1.loudness.peakDBFS }
                if !audible.isEmpty {
                    ToneZeroStatusStore.shared.noteVerified(silenced: false)
                    // Name every audible tone, not just the loudest one: iOS
                    // restores all three greetings together on a restart, and a
                    // single-file report reads as "only this one is a problem"
                    // even when the whole set was put back.
                    let separator = String(localized: "List separator")
                    let detail = audible
                        .map { "\($0.file.name) \($0.loudness.peakLabel)" }
                        .joined(separator: separator)
                    verificationMessage = String(
                        format: String(
                            localized: "The tones still have sound: %1$d of %2$d files are audible — %3$@, so the silence has not taken effect."
                        ),
                        audible.count,
                        measured.count,
                        detail
                    )
                    for entry in audible {
                        ToneZeroLog.shared.append(
                            "verifyToneStatus: audible \(entry.file.name) \(entry.loudness.peakLabel)"
                        )
                    }
                    return
                }

                let loudestSilent = measured.max(by: { $0.loudness.peakDBFS < $1.loudness.peakDBFS })

                if !missingRequired.isEmpty {
                    // Everything readable is quiet, but a required file was not
                    // measured — refuse to claim a verified silence on partial
                    // evidence, and leave the recorded state alone.
                    verificationMessage = String(
                        format: String(
                            localized: "Every tone file that could be read is silent, but %@ could not be checked, so this result is only partial. The last recorded state is unchanged."
                        ),
                        missingRequired.joined(separator: ", ")
                    )
                    ToneZeroLog.shared.append(
                        "verifyToneStatus: partial, unmeasured \(missingRequired.joined(separator: ","))"
                    )
                    return
                }

                ToneZeroStatusStore.shared.noteVerified(silenced: true)
                verificationMessage = String(
                    format: String(
                        localized: "The recording tones are silent on this device: %1$d files checked, the loudest sample is %2$@."
                    ),
                    measured.count,
                    loudestSilent?.loudness.peakLabel ?? "−∞ dB"
                )
                ToneZeroLog.shared.append("verifyToneStatus: silenced")
            } catch {
                reportOperationError(error)
            }
        }
    }

    /// Reads the three tones that are on the device right now, for the preview
    /// screen in Backup Files. Nothing is written and nothing is measured here:
    /// the caller shows the copy and can play it.
    ///
    /// This uses the same move-and-restore channel as Check, so it stays manual
    /// and refuses up front — with the reason — instead of running a read that
    /// cannot succeed when the network or the pairing is missing.
    func readTonesForPreview() async -> ToneReadout {
        await operations.enqueue { await self.readTonesForPreviewBody() }
    }

    private func readTonesForPreviewBody() async -> ToneReadout {
        guard !isBusy else {
            return ToneReadout(
                samples: [],
                error: String(localized: "Another operation is already running.")
            )
        }
        isBusy = true
        defer { isBusy = false }

        updateNetworkState()
        // A tap is also a retry: the cache and a stuck probe verdict from an
        // earlier attempt must not keep refusing a read the user just asked for.
        if readiness == .tunnelUnreachable {
            probeCache.invalidate()
            readiness = .unknown
        }
        if readiness.blocksOperations {
            return ToneReadout(samples: [], error: readiness.blockedMessage)
        }
        if SystemCompatibility.blocksOperations {
            ToneZeroLog.shared.append(
                "readTonesForPreview: refused — AirTraffic channel closed on \(SystemCompatibility.currentVersionDescription)"
            )
            return ToneReadout(samples: [], error: systemWarningMessage)
        }
        // Same reasoning as `withBusyScreen`: this read moves three real files
        // out of their folder and puts them back, so the process must not be
        // suspended halfway through.
        KeepAlive.shared.begin()
        defer { KeepAlive.shared.end() }
        do {
            let backend = try accessBackend()
            ToneZeroLog.shared.append("readTonesForPreview: start")
            let read = await readTonesTolerant(using: backend)
            let samples = files.enumerated().map { (index, file) -> ToneSample in
                let bytes = read.indices.contains(index) ? read[index] : nil
                return ToneSample(
                    name: file.name,
                    data: bytes,
                    note: bytes == nil
                        ? String(localized: "This file could not be read on this iOS release.")
                        : nil
                )
            }
            guard samples.contains(where: { $0.data != nil }) else {
                return ToneReadout(
                    samples: samples,
                    error: String(localized: "No tone file could be read on this iOS release.")
                )
            }
            return ToneReadout(samples: samples, error: nil)
        } catch {
            return ToneReadout(samples: [], error: error.localizedDescription)
        }
    }

    func restoreSystemTone() async {
        await operations.enqueue { await self.restoreSystemToneBody() }
    }

    private func restoreSystemToneBody() async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        let timer = OperationTimer("restore")
        guard await prepareForOperation() else { return }
        timer.mark("prepare")
        ToneZeroLog.shared.append("restoreSystemTone: start")

        await withBusyScreen(String(localized: "Restoring original call recording tones")) { [self] in
            do {
                NetworkStatus.syncTargetHostsToAirlift()

                let backend = try accessBackend()
                // Decide from the local backup first. With nothing to restore
                // and nothing ever silenced there is nothing to do, and reading
                // the device would move all three files for no reason.
                let backups = try? self.readBackupsTolerant()
                let usableBackup = backups.map { self.isUsableBackup($0) } ?? false
                if !usableBackup, !ToneBackupStateCache.load() {
                    self.refreshBackupState()
                    ToneZeroStatusStore.shared.noteRestored()
                    self.finishSuccess(
                        String(localized: "The original recording tones are already in place.")
                    )
                    ToneZeroLog.shared.append("restoreSystemTone: no backup, already original")
                    return
                }

                setStage(String(localized: "Reading the tone files…"))
                let current = await readTonesTolerant(using: backend)
                timer.mark("read")

                guard let backups, self.isUsableBackup(backups) else {
                    // No usable backup. If we never silenced without one, the
                    // tones were never changed and are already original.
                    guard ToneBackupStateCache.load() else {
                        self.refreshBackupState()
                        ToneZeroStatusStore.shared.noteRestored()
                        self.finishSuccess(
                            String(localized: "The original recording tones are already in place.")
                        )
                        ToneZeroLog.shared.append("restoreSystemTone: no backup, already original")
                        return
                    }
                    // We silenced without a backup. Any tone that could be read
                    // and is not the bundled silence means iOS already
                    // regenerated the original disclosure audio.
                    let readable = zip(files, current).filter { $0.1 != nil }
                    if !readable.isEmpty, !readable.allSatisfy({ toneIsSilent($0.1, file: $0.0) }) {
                        ToneBackupStateCache.save(false)
                        self.refreshBackupState()
                        ToneZeroStatusStore.shared.noteRestored()
                        self.finishSuccess(
                            String(localized: "The original recording tones were restored.")
                        )
                        ToneZeroLog.shared.append("restoreSystemTone: originals already regenerated")
                        return
                    }
                    throw CallRecordingToneError.languageRestoreRequired
                }

                if Self.tones(current, equal: backups, requireAll: true) {
                    ToneBackupStateCache.save(false)
                    self.refreshBackupState()
                    ToneZeroStatusStore.shared.noteRestored()
                    self.finishSuccess(
                        String(localized: "The original recording tones are already in place.")
                    )
                    ToneZeroLog.shared.append("restoreSystemTone: already original")
                    return
                }

                do {
                    ToneZeroLog.shared.append("restoreSystemTone: writing original from backup")
                    setStage(String(localized: "Writing the original tones back…"))
                    try await writeTones(backups, using: backend)
                    timer.mark("write+verify")
                    ToneBackupStateCache.save(false)
                    self.refreshBackupState()
                    ToneZeroStatusStore.shared.noteRestored()
                    self.finishSuccess(
                        String(localized: "The original recording tones were restored.")
                    )
                    ToneZeroLog.shared.append("restoreSystemTone: success")
                } catch {
                    ToneZeroLog.shared.append(
                        "operation failed, rolling back: \(error.localizedDescription)"
                    )
                    do {
                        try await self.writeTones(current, using: backend)
                    } catch let rollbackError {
                        // Never swallow a failed rollback: the device may be
                        // left with a partially applied change, and reporting
                        // only the original error would hide that.
                        let reason = rollbackError.localizedDescription
                        ToneZeroLog.shared.append("rollback failed: \(reason)")
                        throw CallRecordingToneError.rollbackFailed(reason)
                    }
                    throw error
                }
            } catch {
                reportOperationError(error)
            }
        }
    }

    private func refreshBackupState() {
        backupReady = hasUsableBackup()
    }

    private func finishSuccess(_ message: String) {
        needsAirliftSetup = false
        lastError = nil
        successMessage = message
    }

    /// Keeps the screen awake and shows a warning banner while an operation
    /// runs, then restores normal idle behaviour.
    private func withBusyScreen(_ message: String, operation: @escaping () async -> Void) async {
        busyMessage = message
        UIApplication.shared.isIdleTimerDisabled = true
        // Hold the process alive for the whole operation. These steps move real
        // system files and write them back in a second round trip; if iOS
        // suspends the app in between — the user switches to Settings, the
        // screen locks, a call comes in — the write-back never runs and the
        // tone stays wherever the move left it. The audio session keeps the
        // app running, which is cheaper than repairing that afterwards.
        KeepAlive.shared.begin()
        defer {
            KeepAlive.shared.end()
            busyMessage = nil
            UIApplication.shared.isIdleTimerDisabled = false
        }
        await operation()
    }


    private func reportOperationError(_ error: Error) {
        updateNetworkState()
        // A read failure used to open the "re-pair" card. It almost never means
        // bad pairing: the preflight has already confirmed pairing and the
        // tunnel, so an unreadable tone here points at the iOS read channel or
        // a tunnel that dropped mid-operation. Point at the transport instead.
        needsAirliftSetup = shouldOfferAirliftSetup(for: error) && !readiness.blocksOperations
        lastError = message(for: error)
        successMessage = nil
        verificationMessage = nil
        ToneZeroLog.shared.append("operation error: \(error.localizedDescription)")
        // Keep evidence from a failed run even though normal logging is
        // memory-only. Does not flip the user's persistence setting.
        ToneZeroLog.shared.flushToDisk()
    }

    /// Appends a transport explanation only to failures the tunnel could
    /// produce. A format error or a full backup disk must not be blamed on the
    /// network.
    private func message(for error: Error) -> String {
        let base = error.localizedDescription
        guard tunnelFailureOnly(error) else { return base }
        switch readiness {
        case .noWiFi, .noTunnel, .tunnelUnreachable:
            return base + "\n\n" + readiness.blockedMessage
        case .unknown:
            // Preflight passed but the read channel still failed — this is the
            // known iOS read-channel problem, not a pairing issue.
            guard isReadFailure(error) else { return base }
            return base + "\n\n" + String(
                localized: "The loopback check passed, so this is not a connection problem. On some iOS releases the tone read channel is unavailable; try again, and if it persists make a short test call to judge the result by ear."
            )
        }
    }

    private func tunnelFailureOnly(_ error: Error) -> Bool {
        guard let toneError = error as? CallRecordingToneError else { return false }
        switch toneError {
        case .airliftFailed, .airliftUnavailable, .toneReadFailed:
            return true
        default:
            return false
        }
    }

    private func isReadFailure(_ error: Error) -> Bool {
        guard let toneError = error as? CallRecordingToneError else { return false }
        if case .toneReadFailed = toneError { return true }
        return false
    }

    private func accessBackend() throws -> AccessBackend {
        // System compatibility is advisory only. An untested release may still
        // expose the tone files; refusing up front would lock those users out
        // with no evidence. The warning card asks for a one-time acknowledgement
        // and the actual read is what decides.
        let pairingPath = PairingController.pairingFilePath()
        let attributes = try? FileManager.default.attributesOfItem(atPath: pairingPath)
        let size = attributes?[.size] as? Int ?? 0
        guard size > 0 else {
            throw CallRecordingToneError.pairingRequired
        }
        return .airlift(pairingPath: pairingPath)
    }

    private func shouldOfferAirliftSetup(for error: Error) -> Bool {
        guard let error = error as? CallRecordingToneError else { return false }
        switch error {
        case .pairingRequired, .airliftUnavailable, .airliftFailed:
            return true
        // A failed tone read is deliberately NOT a pairing hint. It is either
        // a transport drop (surfaced via `readiness`) or the known iOS read
        // channel limitation — re-pairing fixes neither. The same goes for a
        // tone left outside its folder: the repair card says what to do.
        case .toneReadFailed, .missingTone, .invalidToneBundle,
             .verificationFailed, .languageRestoreRequired,
             .unsupportedTone, .toneLeftInMedia, .rollbackFailed:
            return false
        }
    }

    // MARK: - Reading

    /// Reads every disclosure tone, one file at a time. The airlift read
    /// channel moves each file through AirTraffic and can fail to recover it
    /// on some iOS releases even though the write channel works, so a failed
    /// read never aborts the operation — the entry is `nil` and the caller
    /// decides how to proceed (backup fallback or language-change recovery).
    ///
    /// `forceRefresh` bypasses the short-lived cache. It is required for the
    /// read-back check after a write, which exists precisely to see the file
    /// that write just produced.
    private func readTonesTolerant(
        using backend: AccessBackend,
        forceRefresh: Bool = false
    ) async -> [Data?] {
        if !forceRefresh, let cache = readCache, cache.isValid, cache.tones.count == files.count {
            ToneZeroLog.shared.append(
                "readTones: served from cache (\(Int(Date().timeIntervalSince(cache.at)))s old), files not moved"
            )
            return cache.tones
        }

        var tones: [Data?] = []
        tones.reserveCapacity(files.count)

        // One AirTraffic session for all files when the native library supports
        // it. This is not mainly about speed: it shrinks the window in which a
        // disclosure file sits outside its system folder. Fall back to reading
        // one at a time on an older library, or if the batch itself fails.
        let usedBatch = await readTonesInOneBatch(using: backend, into: &tones)
        if !usedBatch {
            for file in files {
                do {
                    tones.append(try await readTone(file, using: backend))
                } catch {
                    if file.optional {
                        ToneZeroLog.shared.append(
                            "readTones: optional tone \(file.name) unavailable (\(error.localizedDescription))"
                        )
                    } else {
                        ToneZeroLog.shared.append(
                            "readTones: \(file.name) could not be read (\(error.localizedDescription)); continuing"
                        )
                    }
                    tones.append(nil)
                }
            }
        }

        // A partial read is never cached: a later step would take the missing
        // entry for an unreadable file instead of retrying it.
        let complete = zip(files, tones).allSatisfy { file, data in
            file.optional || data != nil
        }
        if complete {
            readCache = ToneReadCache(tones: tones, at: Date())
        } else {
            readCache = nil
        }
        return tones
    }

    /// Reads all tones in one AirTraffic session. Returns true when the batch
    /// ran (so the caller must not read again); false means it could not be
    /// used and the caller should fall back to per-file reads. Results are
    /// appended to `tones` in the same order as `files`.
    private func readTonesInOneBatch(
        using backend: AccessBackend,
        into tones: inout [Data?]
    ) async -> Bool {
        guard case .airlift(let pairingPath) = backend,
              AirliftToneTransport.supportsBatchRead else {
            return false
        }

        // Batch read uses each file's documented path only. Fallback paths are
        // empty by design today; if one is ever added, the whole batch falls
        // back so a fallback is not silently skipped.
        guard files.allSatisfy({ $0.fallbackPaths.isEmpty }) else {
            ToneZeroLog.shared.append("readTones: batch skipped — a tone has fallback paths")
            return false
        }

        let paths = files.map(\.systemPath)
        let results: [AirliftToneTransport.BatchReadResult]
        do {
            results = try await AirliftToneTransport.shared.readBatch(
                paths: paths,
                pairingPath: pairingPath
            )
        } catch {
            let reason = error.localizedDescription
            // The batch moved files into Media but could not write them back.
            // Falling back to another read here would move more files on top of
            // the missing ones, so repair every file from the local backup
            // first, then refuse this batch.
            if reason.contains("writing them back failed") {
                ToneZeroLog.shared.append(
                    "readTones: batch write-back failed — repairing all tones from backup"
                )
                for file in files {
                    let outcome = await putBackToneFromBackup(file, using: backend)
                    repairNotice = ToneRepairNotice(toneName: file.name, outcome: outcome)
                }
                // One card per file is not expressible; the last one is shown
                // and every file has been attempted. Report the batch as
                // consumed so no follow-up reads run.
                tones.append(contentsOf: files.map { _ in nil })
                return true
            }
            ToneZeroLog.shared.append(
                "readTones: batch read failed, falling back to per-file reads (\(reason))"
            )
            return false
        }
        guard results.count == files.count else {
            ToneZeroLog.shared.append("readTones: batch size mismatch, falling back to per-file reads")
            return false
        }

        ToneZeroLog.shared.append("readTones: one batch session for \(files.count) files")
        for (file, result) in zip(files, results) {
            switch result {
            case .data(let data):
                tones.append(data)
            case .failure(let reason):
                ToneZeroLog.shared.append(
                    "readTones: \(file.name) failed in batch (\(reason)); continuing"
                )
                // A batch that moved a tone out and failed to write it back is
                // reported as a batch-level error by the Rust core, so a slot
                // failure here means the file was never moved. No per-file
                // repair card is needed; treat it like an unreadable tone.
                tones.append(nil)
            }
        }
        return true
    }

    /// Reads one tone, trying the documented path first and any recorded
    /// fallbacks only after it fails. A missing file costs a full AirTraffic
    /// round trip before it gives up, so the fallback list stays empty by
    /// default — guessing at paths would make every failed check slower without
    /// making it more accurate.
    private func readTone(_ file: ToneFile, using backend: AccessBackend) async throws -> Data {
        var lastError: Error = CallRecordingToneError.toneReadFailed(file.name, "unreadable")

        for path in [file.systemPath] + file.fallbackPaths {
            do {
                switch backend {
                case .airlift(let pairingPath):
                    return try await AirliftToneTransport.shared.read(
                        path: path,
                        pairingPath: pairingPath
                    )
                }
            } catch {
                // A read is a move-and-restore. If the move already happened and
                // the file never came back, the system folder is now short one
                // tone; put the local copy back before doing anything else, and
                // never fall through to a fallback path that would move another
                // file on top of a missing one.
                if Self.readLeftToneOutside(error) {
                    ToneZeroLog.shared.append(
                        "readTones: \(file.name) was left outside its folder (\(error.localizedDescription))"
                    )
                    let outcome = await putBackToneFromBackup(file, using: backend)
                    repairNotice = ToneRepairNotice(toneName: file.name, outcome: outcome)
                    throw CallRecordingToneError.toneLeftInMedia(file.name, outcome)
                }

                lastError = error
                ToneZeroLog.shared.append(
                    "readTones: \(file.name) not readable at \(path) (\(error.localizedDescription))"
                )
            }
        }

        throw lastError
    }

    /// True when a failed read may have left the tone outside its system folder.
    ///
    /// The Rust core reports these two states only after it has already told
    /// AirTraffic to move the file: `did not recover` means the move happened
    /// but the copy never appeared in Media, and `but restoring it failed`
    /// means the copy was read but the write-back did not land. Every other
    /// failure happens before the first FileComplete, so the file was untouched
    /// and retrying another path is safe.
    private static func readLeftToneOutside(_ error: Error) -> Bool {
        guard let toneError = error as? CallRecordingToneError,
              case .airliftFailed(let reason) = toneError else { return false }
        return reason.contains("did not recover") || reason.contains("but restoring it failed")
    }

    // MARK: - Repair

    /// Puts one tone back from the local backup using the write channel only.
    ///
    /// The write channel never moves an existing file, so it is the one path
    /// that cannot make things worse. Three attempts with a short backoff cover
    /// the usual failure here — the tunnel dropping mid-read — without holding
    /// the screen for long.
    ///
    /// The restored bytes are the *backup*, so the file comes back as the
    /// original audio. That is deliberate: an audible tone is a working device,
    /// a missing one is not.
    private func putBackToneFromBackup(
        _ file: ToneFile,
        using backend: AccessBackend
    ) async -> ToneRepairOutcome {
        let url = backupURL(for: file)
        guard let data = try? Data(contentsOf: url), !data.isEmpty else {
            ToneZeroLog.shared.append("repair: no local backup for \(file.name), nothing to put back")
            return .noBackup
        }

        for attempt in 0..<3 {
            do {
                try await sendTones(
                    [AirliftToneFile(name: file.name, data: data)],
                    using: backend
                )
                ToneZeroLog.shared.append(
                    "repair: put \(file.name) back from backup on attempt \(attempt + 1)"
                )
                return .restoredFromBackup
            } catch {
                ToneZeroLog.shared.append(
                    "repair: \(file.name) write-back attempt \(attempt + 1) failed "
                        + "(\(error.localizedDescription))"
                )
                if attempt < 2 {
                    let delay: UInt64 = attempt == 0 ? 500_000_000 : 1_500_000_000
                    try? await Task.sleep(nanoseconds: delay)
                }
            }
        }

        return .writeBackFailed
    }

    /// Retries the repair for the tone named in `repairNotice`.
    ///
    /// Reached from the home card when the automatic attempt during the failed
    /// read could not write (usually the tunnel dropped). It works entirely
    /// through the write channel: no read, so no further file is moved.
    func repairTonesFromBackup() async {
        await operations.enqueue { await self.repairTonesFromBackupBody() }
    }

    private func repairTonesFromBackupBody() async {
        guard let notice = repairNotice else { return }
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        guard await prepareForOperation() else { return }
        ToneZeroLog.shared.append("repairTonesFromBackup: start for \(notice.toneName)")

        await withBusyScreen(String(localized: "Putting the tone file back")) { [self] in
            do {
                NetworkStatus.syncTargetHostsToAirlift()
                let backend = try accessBackend()
                guard let file = files.first(where: { $0.name == notice.toneName }) else {
                    repairNotice = nil
                    return
                }

                let outcome = await putBackToneFromBackup(file, using: backend)
                repairNotice = ToneRepairNotice(toneName: file.name, outcome: outcome)
                switch outcome {
                case .restoredFromBackup:
                    refreshBackupState()
                    finishSuccess(
                        String(localized: "The tone file was put back from the local backup.")
                    )
                    ToneZeroLog.shared.append("repairTonesFromBackup: success")
                case .noBackup, .writeBackFailed:
                    lastError = CallRecordingToneError
                        .toneLeftInMedia(file.name, outcome)
                        .localizedDescription
                    ToneZeroLog.shared.append("repairTonesFromBackup: failed (\(outcome))")
                }
            } catch {
                reportOperationError(error)
            }
        }
    }

    func clearRepairNotice() {
        repairNotice = nil
    }

    /// Element-wise comparison of tone arrays. `nil` entries (unread tone or
    /// missing backup) count as "not equal" so the operation errs on the side
    /// of writing. With `requireAll` the comparison only matches when every
    /// entry is present and equal.
    private static func tones(_ lhs: [Data?], equal rhs: [Data?], requireAll: Bool) -> Bool {
        guard lhs.count == rhs.count else { return false }
        for (l, r) in zip(lhs, rhs) {
            switch (l, r) {
            case (nil, _), (_, nil):
                if requireAll { return false }
            case let (l?, r?):
                guard l == r else { return false }
            }
        }
        return true
    }

    /// Waveform-only silence check used for decisions that must not depend on
    /// the generator: backup, restore and the "nothing to do" check. An
    /// undecodable file is treated as not silent so it can never be skipped or
    /// filed away as an original.
    private func toneIsSilent(_ data: Data?, file: ToneFile) -> Bool {
        guard let data, !data.isEmpty else { return false }
        return ToneLoudnessMeter.measure(data, pathExtension: file.originalExtension)?.isSilent == true
    }

    // MARK: - Silent assets & backups

    /// Produces a silence table aligned with `current`.
    ///
    /// For every readable original we generate a silent file with the exact
    /// same codec, sample rate, channel count and duration as that original —
    /// this is the fix for the earlier fixed-file format mismatch that could
    /// disable call recording. If a tone cannot be read, we fall back to the
    /// legacy bundled file for that slot.
    ///
    /// A slot that is *already* silent returns its own bytes, whoever produced
    /// them. Identifying silence by waveform rather than only by this app's own
    /// fingerprint matters twice over: every caller compares `current` against
    /// this table to decide "already silent", and `ensureBackup` uses the same
    /// comparison to decide what is not an original. Before this, a silence
    /// written by another tool — or by this app before its fingerprint cache was
    /// cleared — mismatched here, so a silent device was reported as
    /// un-silenced, and its silent file could be filed away as the "original"
    /// to restore later.
    private func silentTones(for current: [Data?]) throws -> [Data?] {
        try files.enumerated().map { index, file in
            // Bundled-shortest mode writes the fixed asset bytes directly. This
            // bypasses the generator entirely — including its one-packet
            // priming floor — so the m4a can be 0.01 s and the two caf files
            // 0.02 s. No read of the original, no format detection, no slider.
            if SilenceDuration.writesBundledBytes {
                guard let url = resourceURL(for: file) else {
                    throw CallRecordingToneError.invalidToneBundle
                }
                let data = try Data(contentsOf: url)
                let seconds = (try? SilenceGenerator.probe(url: url).get().duration) ?? -1
                ToneZeroLog.shared.append(
                    "silentTones: \(file.name) bundled minimum "
                    + "(\(data.count) bytes, declared=\(String(format: "%.3f", seconds))s)"
                )
                return data
            }
            let data = current.indices.contains(index) ? current[index] : nil
            guard let data else {
                guard let url = resourceURL(for: file) else {
                    throw CallRecordingToneError.invalidToneBundle
                }
                return try Data(contentsOf: url)
            }
            let hash = SilenceGenerator.sha256(data)
            if SilenceFingerprintCache.contains(hash) {
                ToneZeroLog.shared.append("silentTones: \(file.name) already matches generated silence")
                return data
            }
            if ToneLoudnessMeter.measure(data, pathExtension: file.originalExtension)?.isSilent == true {
                SilenceFingerprintCache.insert(hash)
                ToneZeroLog.shared.append("silentTones: \(file.name) is already silent by waveform")
                return data
            }
            do {
                // `original` passes this tone's own length, not nothing: with no
                // target the generator keeps the input's frames and the encoder
                // adds a priming packet, which is exactly the 0.02 s overshoot.
                // `generated` passes the encoder floor.
                let target = SilenceDuration.generationTarget(
                    original: data, pathExtension: file.originalExtension)
                let result = try SilenceGenerator.generateSilenceDetailed(
                    matching: data, pathExtension: file.originalExtension,
                    targetDuration: target
                )
                SilenceFingerprintCache.insert(SilenceGenerator.sha256(result.data))
                let actual = result.generatedSpec.duration
                ToneZeroLog.shared.append(
                    "silentTones: generated \(file.name) silence "
                    + "(\(result.data.count) bytes, strategy=\(result.strategy.rawValue), "
                    + "format=\(result.generatedSpec.formatName), "
                    + "mode=\(SilenceDuration.mode.rawValue), "
                    + "target=\(target.map { String(format: "%.2f", $0) } ?? "own"), "
                    + "actual=\(String(format: "%.3f", actual))s)"
                )
                return result.data
            } catch {
                let detail = error.localizedDescription
                ToneZeroLog.shared.append(
                    "silentTones: generation failed for \(file.name): \(detail)"
                )
                throw CallRecordingToneError.unsupportedTone(file.name, detail)
            }
        }
    }

    /// Whether the silence currently installed already matches the selected
    /// length. Used to detect a slider change on an already-silent device:
    /// "already silent" alone is not enough, because the bytes on the device
    /// may be from an older, longer silence. Probing costs three local decodes
    /// and no device round trip.
    private func deviceSilenceMatchesTarget(_ current: [Data?], originals: [Data?]) -> Bool {
        // Bundled mode targets fixed bytes, not a duration: compare the bytes
        // on the device with the bundled assets. Generated silence at the same
        // declared length is a different file and must be rebuilt, otherwise
        // switching mode on an already-silent device would be a silent no-op.
        if SilenceDuration.writesBundledBytes {
            for (index, file) in files.enumerated() {
                guard let data = current.indices.contains(index) ? current[index] : nil,
                      let url = resourceURL(for: file),
                      let bundled = try? Data(contentsOf: url),
                      SilenceGenerator.sha256(data) == SilenceGenerator.sha256(bundled) else {
                    return false
                }
            }
            return true
        }
        // One encoder packet plus priming is under 60 ms; 0.15 s tolerates that
        // while still telling the 0.04 s floor apart from a full-length tone.
        let tolerance = 0.15
        for (index, file) in files.enumerated() {
            guard let data = current.indices.contains(index) ? current[index] : nil else {
                return false
            }
            guard case .success(let spec) = SilenceGenerator.probe(
                data, pathExtension: file.originalExtension) else {
                return false
            }
            switch SilenceDuration.mode {
            case .bundled:
                return false
            case .generated:
                // The floor is two packets, so the target is ~0.04 s. A tone
                // left from another mode is far longer than that and is rebuilt.
                if spec.duration > 0.2 { return false }
                // Bundled bytes are also short, so length alone cannot tell the
                // two modes apart. Comparing bytes makes the switch take effect
                // instead of being a silent no-op on an already-short device.
                if let url = resourceURL(for: file),
                   let bundled = try? Data(contentsOf: url),
                   SilenceGenerator.sha256(data) == SilenceGenerator.sha256(bundled) {
                    return false
                }
            case .original:
                // Each tone is its own original's length, so the expectation is
                // per-tone. With no backup to read there is nothing to compare
                // against; the installed silence is then the best available and
                // is left alone rather than stretched by guesswork.
                let original = originals.indices.contains(index) ? originals[index] : nil
                guard let original,
                      case .success(let originalSpec) = SilenceGenerator.probe(
                        original, pathExtension: file.originalExtension) else {
                    continue
                }
                if abs(spec.duration - originalSpec.duration) > tolerance { return false }
            }
        }
        return true
    }

    private func resourceURL(for file: ToneFile) -> URL? {
        let bundle = Bundle.main
        return bundle.url(forResource: file.resourceName, withExtension: file.resourceExtension)
            ?? bundle.url(
                forResource: file.resourceName,
                withExtension: file.resourceExtension,
                subdirectory: "Resources"
            )
            ?? bundle.url(
                forResource: file.resourceName,
                withExtension: file.resourceExtension,
                subdirectory: "SilentTones"
            )
    }

    /// Saves a backup for every tone that was read successfully and does not
    /// already have one. Existing backups are never overwritten, and entries
    /// that are already silent are not stored as "originals".
    private func ensureBackup(_ current: [Data?]) throws {
        try FileManager.default.createDirectory(
            at: backupDirectory,
            withIntermediateDirectories: true
        )
        for (index, file) in files.enumerated() {
            guard let data = current.indices.contains(index) ? current[index] : nil else { continue }
            let url = backupURL(for: file)
            guard !FileManager.default.fileExists(atPath: url.path) else { continue }
            if toneIsSilent(data, file: file) {
                ToneZeroLog.shared.append("ensureBackup: \(file.name) is already silent by waveform, not backed up")
                continue
            }
            try data.write(to: url, options: .atomic)
            ToneZeroLog.shared.append("ensureBackup: saved \(file.name)")
        }
    }

    /// Loads the backup for every tone; `nil` where no backup exists.
    private func readBackupsTolerant() throws -> [Data?] {
        try files.map { file in
            let url = backupURL(for: file)
            guard FileManager.default.fileExists(atPath: url.path) else {
                return nil
            }
            return try Data(contentsOf: url)
        }
    }

    /// A backup is usable when every required tone has a non-empty copy.
    private func isCompleteRequiredBackup(_ backups: [Data?]) -> Bool {
        guard backups.count == files.count else { return false }
        return zip(files, backups).allSatisfy { file, data in
            file.optional || (data?.isEmpty == false)
        }
    }

    /// A backup is usable when every required tone holds a copy that decodes
    /// and is not silence.
    ///
    /// Existing is not the same as usable. An earlier build could file a silent
    /// file away as the "original" — it compared bytes against its own
    /// generated silence instead of measuring the waveform — and a backup like
    /// that would be trusted here, restored later, and reported as success
    /// while the call tones stayed silent. Measuring costs one decode per file
    /// and only ever runs against local files, never the device.
    private func isUsableBackup(_ backups: [Data?]) -> Bool {
        guard isCompleteRequiredBackup(backups) else { return false }
        for (index, file) in files.enumerated() where !file.optional {
            guard let data = backups[index],
                  let loudness = ToneLoudnessMeter.measure(
                    data, pathExtension: file.originalExtension
                  ),
                  !loudness.isSilent else {
                return false
            }
        }
        return true
    }

    private func hasUsableBackup() -> Bool {
        guard let backups = try? readBackupsTolerant() else { return false }
        return isUsableBackup(backups)
    }

    private func backupURL(for file: ToneFile) -> URL {
        let current = backupDirectory.appending(path: file.backupName)
        if FileManager.default.fileExists(atPath: current.path) { return current }
        // Only reached when migration was blocked; never prefer the old path.
        let legacy = Self.legacyBackupDirectoryURL.appending(path: file.backupName)
        if FileManager.default.fileExists(atPath: legacy.path) { return legacy }
        return current
    }

    // MARK: - Writing

    /// Sends files through the airlift write channel and nothing else.
    ///
    /// The write channel creates a symlink into the target folder and drops the
    /// payload through it, so unlike a read it never moves an existing file.
    /// That is why recovery after a damaged read uses this path: it is the only
    /// operation here that cannot lose a tone.
    private func sendTones(_ payload: [AirliftToneFile], using backend: AccessBackend) async throws {
        guard !payload.isEmpty else { return }
        switch backend {
        case .airlift(let pairingPath):
            try await AirliftToneTransport.shared.write(files: payload, pairingPath: pairingPath)
        }
        // Whatever is on the device now came from this write, so an older read
        // must never be handed to a later step. A successful write also clears a
        // stale repair card: the file it complained about has just been written.
        readCache = nil
        repairNotice = nil
    }

    /// Writes the given tones (aligned with `files`; `nil` entries are
    /// skipped) through the airlift write channel. The write channel is
    /// independent of the flaky read channel, so it stays the source of
    /// truth: its return code decides success. The read-back verification
    /// runs best-effort — it still fails the operation when the re-read tone is
    /// audible, while an unavailable read only logs.
    ///
    /// Returns `true` when every expected tone was re-read and matched. A
    /// `false` return means the re-read was unavailable, not that the write
    /// failed; the caller picks the corresponding success wording.
    @discardableResult
    private func writeTones(_ tones: [Data?], using backend: AccessBackend) async throws -> Bool {
        let payload = zip(files, tones).compactMap { file, data -> AirliftToneFile? in
            guard let data else { return nil }
            return AirliftToneFile(name: file.name, data: data)
        }
        guard !payload.isEmpty else { return true }
        try await sendTones(payload, using: backend)

        setStage(String(localized: "Verifying the result…"))
        // The cache was just cleared by the write, but be explicit: this read
        // exists to see the file the write produced.
        let verified = await readTonesTolerant(using: backend, forceRefresh: true)
        var allVerified = true
        for (index, file) in files.enumerated() {
            guard let expected = tones.indices.contains(index) ? tones[index] : nil else { continue }
            guard verified.indices.contains(index), let actual = verified[index] else {
                ToneZeroLog.shared.append(
                    "writeTones: could not re-read \(file.name) to verify; write channel reported success"
                )
                allVerified = false
                continue
            }
            guard actual == expected || Self.isSilent(actual, file: file) else {
                throw CallRecordingToneError.verificationFailed(file.name)
            }
        }
        return allVerified
    }

    /// True when the bytes decode to a quiet waveform.
    ///
    /// The payload we sent is silence, so what matters afterwards is whether the
    /// file still sounds silent — not whether the codec reproduced our bytes bit
    /// for bit. A re-encode, a different but equally silent encoder, or a file
    /// the system rewrote identically are all successes. Anything audible, or
    /// anything that cannot be decoded, falls back to the byte comparison.
    private static func isSilent(_ data: Data, file: ToneFile) -> Bool {
        guard let loudness = ToneLoudnessMeter.measure(
            data, pathExtension: file.originalExtension
        ) else {
            ToneZeroLog.shared.append("writeTones: \(file.name) re-read is not decodable")
            return false
        }
        guard loudness.isSilent else {
            ToneZeroLog.shared.append(
                "writeTones: \(file.name) still peaks at \(loudness.peakLabel) after the write"
            )
            return false
        }
        ToneZeroLog.shared.append(
            "writeTones: \(file.name) reads back silent (peak \(loudness.peakLabel))"
        )
        return true
    }
}
