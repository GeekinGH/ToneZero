import SwiftUI
import ToneUseCases
import UIKit

struct ToneZeroRootView: View {
    @StateObject private var service = CallRecordingToneService.shared
    @ObservedObject private var status = ToneZeroStatusStore.shared
    @ObservedObject private var composition = AppComposition.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var showingAbout = false
    @State private var showingAirliftSetup = false
    @State private var showingJournal = false
    @State private var showingOnboarding = false
    @State private var pendingWrite: PendingWrite?

    var body: some View {
        NavigationStack {
            ScrollView {
                content
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .padding(.bottom, 20)
                    .alert(
                        pendingWriteTitle,
                        isPresented: Binding(
                            get: { pendingWrite != nil },
                            set: { if !$0 { pendingWrite = nil } }
                        ),
                        presenting: pendingWrite
                    ) { prompt in
                        switch prompt {
                        case .silence:
                            Button("Cancel", role: .cancel) {}
                            Button("Apply Silence") {
                                Task { await service.applySilentTone() }
                            }
                        case .restore:
                            Button("Cancel", role: .cancel) {}
                            Button("Restore", role: .destructive) {
                                Task { await service.restoreSystemTone() }
                            }
                        }
                    } message: { prompt in
                        switch prompt {
                        case .silence:
                            Text("This writes silent tone files into the system recording-tone folder and overwrites what is there now. If you saved a backup you can restore with one tap; otherwise iOS rebuilds the originals after a system language change.")
                        case .restore:
                            Text("This writes the backed-up originals back to the device. The silence effect will be gone until you apply it again.")
                        }
                    }
            }
            .background(Color(.systemGroupedBackground))
            // The name moved into the scrolling header: an inline "ToneZero"
            // here plus a hero "ToneZero" below it showed the same word twice,
            // one above the other.
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingAbout = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("Settings")
                }
            }
        }
        .onOpenURL { url in
            handleIncomingURL(url)
        }
        .onAppear {
            service.refresh()
            // First install opens the guided setup. It is skippable and never
            // auto-opens again once completed or skipped.
            if !ToneZeroOnboarding.isDone {
                showingOnboarding = true
            }
        }
        .onChange(of: scenePhase) { _, phase in
            // Coming back from Settings is how Wi-Fi gets turned on, so the
            // banner has to re-evaluate then — `refresh()` would clear any
            // alert the user has not read yet, hence the narrow call.
            if phase == .active {
                service.refreshNetworkState()
                // The tones can be rewritten from Settings — a language change
                // regenerates them — so a cached reading from before that trip
                // must not be presented as the current state.
                service.invalidateToneReadCache()
            }
        }
        .sheet(isPresented: $showingAbout) {
            ToneZeroAboutView()
        }
        .sheet(isPresented: $showingAirliftSetup, onDismiss: {
            service.refresh()
        }) {
            ToneZeroAirliftSetupView()
        }
        .sheet(isPresented: $showingJournal) {
            ToneZeroJournalView()
        }
        .sheet(isPresented: $showingOnboarding, onDismiss: {
            // The wizard owns its result messages and clears them on finish.
            // A full refresh here would wipe feedback the user has not seen.
            service.refreshNetworkState()
        }) {
            ToneZeroOnboardingView()
        }
        .alert(
            "Operation Failed",
            isPresented: Binding(
                get: { !service.alertsSuppressed && service.lastError != nil },
                set: { presented in
                    if !presented {
                        service.clearError()
                    }
                }
            )
        ) {
            Button("OK") {
                service.clearError()
            }
        } message: {
            Text(service.lastError ?? "")
        }
        .alert(
            "Done",
            isPresented: Binding(
                get: { !service.alertsSuppressed && service.successMessage != nil },
                set: { presented in
                    if !presented {
                        service.clearSuccess()
                    }
                }
            )
        ) {
            Button("OK") {
                service.clearSuccess()
            }
        } message: {
            Text(service.successMessage ?? "")
        }
        .alert(
            "Tone Status",
            isPresented: Binding(
                get: { !service.alertsSuppressed && service.verificationMessage != nil },
                set: { presented in
                    if !presented {
                        service.clearVerification()
                    }
                }
            )
        ) {
            Button("OK") {
                service.clearVerification()
            }
        } message: {
            Text(service.verificationMessage ?? "")
        }
    }

    /// Split into small builders on purpose: a single ViewBuilder holding every
    /// section made the type checker give up (`unable to type-check this
    /// expression in reasonable time`), which surfaces as a build error rather
    /// than a slow build.
    /// The vertical rhythm is deliberately tight. Every section a user needs
    /// on the first screen — state, the two buttons, the legal notice and the
    /// three caveats — has to fit above the fold on a 6.1" phone; at the old
    /// 24 pt spacing the last caveat (the periodic tone during a long
    /// recording) sat just below the edge and looked like it did not exist.
    private var content: some View {
        VStack(spacing: 16) {
            header
            workflowRail
            routeCard
            banners
            statusCard
            toneActions
            details
        }
    }

    /// The remembered channel, straight from the wizard's persisted choice.
    /// This is a label, never a live probe: showing a green "connected" dot
    /// here would re-introduce the per-run detection the design removes.
    private var homePresentation: HomePresentation {
        composition.homePresentation(toneState: displayState.presentationKind)
    }

    private var routeCard: some View {
        let present = homePresentation
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: routeBadgeSymbol(present.routeBadge))
                Text(routeBadgeTitle(present.routeBadge))
                    .font(.subheadline.weight(.semibold))
                Spacer(minLength: 4)
                Text(routeBadgeDetail(present.routeBadge))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .foregroundStyle(routeBadgeColor(present.routeBadge))

            if present.showsSetupGuide {
                Button {
                    showingOnboarding = true
                } label: {
                    Label("Set up a channel", systemImage: "wand.and.stars")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .tint(.orange)
            }

            if let failure = present.failure {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text(verbatim: failureReasonText(failure.reasonCode))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.footnote)
                .foregroundStyle(.orange)
                if failure.offersRedetect {
                    Button {
                        showingOnboarding = true
                    } label: {
                        Label("Re-detect channel", systemImage: "arrow.triangle.2.circlepath")
                            .font(.footnote.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .tint(.orange)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 14))
    }

    private func routeBadgeSymbol(_ badge: RouteBadge) -> String {
        switch badge {
        case .direct: return "bolt.fill"
        case .paired: return "link.circle.fill"
        case .none: return "questionmark.circle.fill"
        }
    }

    private func routeBadgeTitle(_ badge: RouteBadge) -> LocalizedStringKey {
        switch badge {
        case .direct: return "Direct channel"
        case .paired: return "Paired channel"
        case .none: return "Channel not set up"
        }
    }

    private func routeBadgeDetail(_ badge: RouteBadge) -> LocalizedStringKey {
        switch badge {
        case .direct: return "Detected once at setup · writes tones in place"
        case .paired: return "Detected once at setup · pairing + tunnel"
        case .none: return "Run setup to detect a channel"
        }
    }

    private func routeBadgeColor(_ badge: RouteBadge) -> Color {
        switch badge {
        case .direct: return .green
        case .paired: return .blue
        case .none: return .orange
        }
    }

    /// The structured failure code from the use case mapped to a localized
    /// sentence. Unknown codes fall back to a generic message rather than
    /// leaking the machine code into the UI.
    private func failureReasonText(_ code: String) -> String {
        if code.hasPrefix("probeUnavailable") || code == "routeUnavailable" {
            return String(localized: "The remembered channel is unavailable. Re-detect to choose a channel again.")
        }
        switch code {
        case "signatureMismatch":
            return String(localized: "The app signature does not match what the direct channel needs. Re-detect to try the paired channel.")
        case "needsPairing":
            return String(localized: "The paired channel needs a pairing file. Run setup to import one.")
        case "tunnelDown":
            return String(localized: "The paired channel needs the loopback tunnel. Enable it and re-detect.")
        default:
            return String(localized: "The operation could not be completed. Re-detect the channel and try again.")
        }
    }

    @ViewBuilder
    private var banners: some View {
        if service.isSystemPatched {
            patchedSystemCard
        }
        if service.showsSystemWarning {
            systemWarningCard
        }
        if let busyMessage = service.busyMessage {
            progressCard(message: busyMessage)
        } else {
            // Transport cards are hidden while an operation runs so progress
            // and failure states never stack on top of each other.
            switch service.readiness {
            case .noWiFi:
                wifiRequiredCard
            case .noTunnel:
                tunnelRequiredCard
            case .tunnelUnreachable:
                tunnelUnreachableCard
            case .unknown:
                EmptyView()
            }
        }
        if service.needsAirliftSetup {
            airliftSetupCard
        }
        // Not part of the transport switch above: a tone that a failed read
        // left outside its folder is the most urgent thing on this screen and
        // must stay visible while an operation runs.
        repairCard
    }

    /// The one verdict that is a gate rather than a warning.
    ///
    /// Apple closed the AirTraffic file boundary in iOS 27.2: a write that
    /// resolves outside Media is now skipped without an error, and a symlink
    /// cannot be staged or created at all. Reading is a move-and-restore, so a
    /// read here would move a tone into Media, read it, and have no way to put
    /// it back — with the restore step being the exact channel that closed.
    /// That is why nothing runs, and why this card has no "continue anyway".
    private var patchedSystemCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("This iOS release cannot be used", systemImage: "xmark.octagon.fill")
                .font(.headline)
                .foregroundStyle(.red)

            Text(patchedSystemDetail)
                .font(.subheadline)
                .foregroundStyle(.secondary)

            Text("Nothing will be read or written here. The tone files are left exactly as they are.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.red.opacity(0.12), in: .rect(cornerRadius: 16))
    }

    private var patchedSystemDetail: String {
        String(
            format: String(localized: "%@ is a release where Apple closed the file channel ToneZero needs, so reading or writing the tones cannot work any more. If they are currently silenced and you want the originals back, change the system language once (Settings › General › Language & Region) and iOS rebuilds them itself."),
            SystemCompatibility.currentVersionDescription
        )
    }

    /// Version verdicts are advisory. This card asks for a one-tap,
    /// session-scoped acknowledgement rather than disabling the app: a release
    /// we have not tested may still expose the tone files, and only an actual
    /// read can settle it.
    private var systemWarningCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(systemWarningTitle, systemImage: "info.circle.fill")
                .font(.headline)
                .foregroundStyle(.orange)

            Text(systemWarningDetail)
                .font(.subheadline)
                .foregroundStyle(.secondary)

            Button {
                service.acknowledgeSystemWarning()
            } label: {
                Text("Continue Anyway")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.orange.opacity(0.12), in: .rect(cornerRadius: 16))
    }

    private var systemWarningTitle: LocalizedStringKey {
        switch SystemCompatibility.support {
        case .supported:
            return "System version not verified"
        case .unverified:
            return "System version not verified"
        case .knownUnsupported:
            return "System version outside supported range"
        case .patched:
            return "This iOS release cannot be used"
        }
    }

    private var systemWarningDetail: String {
        switch SystemCompatibility.support {
        case .supported:
            return ""
        case .unverified:
            return String(
                format: String(localized: "%@ has not been tested with ToneZero. The tone files may or may not be readable. You can still try — nothing is written unless the read succeeds."),
                SystemCompatibility.currentVersionDescription
            )
        case .knownUnsupported:
            return String(
                format: String(localized: "%@ is below the system range ToneZero was built for, so the tone files are unlikely to be reachable. You can still try at your own risk."),
                SystemCompatibility.currentVersionDescription
            )
        case .patched:
            return patchedSystemDetail
        }
    }

    /// A failed read can leave one tone outside its system folder, because
    /// reading is a move-and-restore. This card is the only place that says so:
    /// the log is not a notification, and a missing disclosure tone quietly
    /// changes what the next call sounds like.
    @ViewBuilder
    private var repairCard: some View {
        if let notice = service.repairNotice {
            VStack(alignment: .leading, spacing: 10) {
                Label(repairTitle(notice.outcome), systemImage: repairSymbol(notice.outcome))
                    .font(.headline)
                    .foregroundStyle(notice.outcome == .restoredFromBackup ? Color.orange : Color.red)

                Text(repairMessage(notice))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                HStack(spacing: 12) {
                    if notice.outcome != .restoredFromBackup {
                        Button("Repair again") {
                            Task { await service.repairTonesFromBackup() }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                        .disabled(actionsDisabled)
                    }
                    Button("Dismiss") {
                        service.clearRepairNotice()
                    }
                    .buttonStyle(.bordered)
                    .disabled(actionsDisabled)
                }
                .font(.subheadline)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(
                (notice.outcome == .restoredFromBackup ? Color.orange : Color.red).opacity(0.12),
                in: .rect(cornerRadius: 16)
            )
        }
    }

    /// Handles `tonezero://check`, `://silence`, and `://restore` from a hand-
    /// written Shortcut, launcher or bookmark. Parsing is adapted from
    /// AirliftSilence-iOS (`ContentView.handle`, MIT; full notice in
    /// `Vendor/AirliftSilence-iOS/LICENSE`). Runs through the same service
    /// bridge as the AppIntents, so it shares the serialization queue and the
    /// app's preflight rules. Unknown actions are logged and ignored.
    private func handleIncomingURL(_ url: URL) {
        guard url.scheme?.lowercased() == "tonezero" else { return }
        let name = (url.host ?? url.path.replacingOccurrences(of: "/", with: "")).lowercased()
        guard let action = ToneZeroIntentAction(rawValue: name) else {
            ToneZeroLog.shared.append("url: unknown action \(url.absoluteString)")
            return
        }
        ToneZeroLog.shared.append("url: \(action.rawValue)")
        // A URL scheme always brings the app forward, so these run the full
        // in-app paths rather than the intent router: the router picks the
        // read-free path whenever the scene is not `.active`, and a cold launch
        // is `.inactive` for a moment. Here the app is on screen by
        // definition, and the full run can verify its own result.
        // `onOpenURL` is synchronous; the service entry points are async and
        // serialize themselves on the operation queue, so hand off and return.
        Task {
            switch action {
            case .silence: await service.applySilentTone()
            case .check: await service.verifyToneStatus()
            case .restore: await service.restoreSystemTone()
            }
        }
    }

    private func repairTitle(_ outcome: ToneRepairOutcome) -> LocalizedStringKey {
        switch outcome {
        case .restoredFromBackup: return "That tone file was put back"
        case .noBackup: return "A tone file is missing"
        case .writeBackFailed: return "A tone file is still missing"
        }
    }

    private func repairSymbol(_ outcome: ToneRepairOutcome) -> String {
        switch outcome {
        case .restoredFromBackup: return "exclamationmark.triangle.fill"
        case .noBackup, .writeBackFailed: return "exclamationmark.octagon.fill"
        }
    }

    /// One source of truth for the three outcomes: the error already explains
    /// what happened and what to do next.
    private func repairMessage(_ notice: ToneRepairNotice) -> String {
        CallRecordingToneError
            .toneLeftInMedia(notice.toneName, notice.outcome)
            .localizedDescription
    }

    /// Shown whenever no Wi-Fi interface is up, before any operation is tried.
    /// All four device operations — back up, silence, restore, check — are reads
    /// or writes over the LocalDevVPN tunnel, so on cellular they fail for the
    /// same reason, and the raw failure reads like a broken pairing.
    private var wifiRequiredCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Wi-Fi Required", systemImage: "wifi.exclamationmark")
                .font(.headline)
                .foregroundStyle(.orange)

            Text("ToneZero reaches the system tone files through the LocalDevVPN tunnel, and that tunnel does not work over cellular. Backing up, silencing, restoring and checking all need Wi-Fi.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.orange.opacity(0.12), in: .rect(cornerRadius: 16))
    }

    /// Shown when Wi-Fi is up but no tunnel interface exists. Opening
    /// LocalDevVPN is the only fix — the file channel cannot run without it.
    private var tunnelRequiredCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Loopback Tunnel Required", systemImage: "network.slash")
                .font(.headline)
                .foregroundStyle(.orange)

            Text("Wi-Fi is connected, but the loopback tunnel is not. Open LocalDevVPN, tap Connect, then return to ToneZero. Backing up, silencing, restoring and checking all need this tunnel.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.orange.opacity(0.12), in: .rect(cornerRadius: 16))
    }

    /// L1 saw a tunnel but the L2 container probe failed or timed out. This is
    /// the "VPN shows Connected but nothing works" case: a stale tunnel that
    /// needs reconnecting or a reboot, not re-pairing.
    private var tunnelUnreachableCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("The loopback tunnel is not responding", systemImage: "exclamationmark.triangle.fill")
                .font(.headline)
                .foregroundStyle(.orange)

            Text("The tunnel appears connected but ToneZero cannot reach the device through it. Disconnect and reconnect LocalDevVPN, or restart the iPhone, then try again. This is not a pairing problem.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.orange.opacity(0.12), in: .rect(cornerRadius: 16))
    }

    private var header: some View {
        VStack(spacing: 8) {
            // The app name is the headline. "Silence Call Recording Tones" as a
            // title read like a menu item, repeated the primary button, and put
            // "silence … tones" twice in the first two lines. The nav bar used
            // to carry the name; with it empty now, this is where the app
            // introduces itself.
            Text(verbatim: "ToneZero")
                .font(.largeTitle.bold())
                .multilineTextAlignment(.center)
            Text("Replaces the two beeps at the start and end of a call recording with silence. Recording itself keeps working.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Text(verbatim: versionLine)
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity)
    }

    /// A small, useful visual anchor in the space where the old orange glyph
    /// used to be: the three things this app does, with real state as colour.
    private var workflowRail: some View {
        HStack(spacing: 6) {
            workflowStep(title: "Backup", symbol: "square.and.arrow.down.fill", done: service.backupReady)
            workflowArrow
            workflowStep(title: "Silence", symbol: "speaker.slash.fill", done: displayState.isSilenced && !displayState.needsRecheck)
            workflowArrow
            workflowStep(title: "Check", symbol: "checkmark.seal.fill", done: displayState.isConfirmedSilent)
        }
        .padding(8)
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 16))
    }

    private var workflowArrow: some View {
        Image(systemName: "chevron.right")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.tertiary)
    }

    private func workflowStep(title: LocalizedStringKey, symbol: String, done: Bool) -> some View {
        VStack(spacing: 5) {
            Image(systemName: done ? "checkmark.circle.fill" : symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(done ? Color.orange : Color.secondary)
            Text(title)
                .font(.caption2.weight(done ? .semibold : .regular))
                .foregroundStyle(done ? Color.primary : Color.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(done ? Color.orange.opacity(0.12) : Color.clear)
        )
    }

    /// System version, then app name plus version.
    private var versionLine: String {
        let system = ProcessInfo.processInfo.operatingSystemVersion
        let platform = UIDevice.current.userInterfaceIdiom == .pad ? "iPadOS" : "iOS"
        let systemText = "\(platform) \(system.majorVersion).\(system.minorVersion).\(system.patchVersion)"
        return "\(systemText)  ToneZero v\(appVersion)"
    }

    /// Marketing version plus build number, e.g. `2.1.5 (41)` — with the beta
    /// label appended when this binary is a local test build.
    private var appVersion: String { BuildChannel.displayVersion }

    /// Title for the write confirmation. Built from the pending action so the
    /// alert stays a single modifier — stacking two `.alert`s on one view made
    /// the second one silently win, which is how a destructive tap could run
    /// without ever showing a prompt.
    private var pendingWriteTitle: Text {
        switch pendingWrite {
        case .silence: return Text("Apply Silence?")
        case .restore: return Text("Restore Original Tones?")
        case .none: return Text(verbatim: "")
        }
    }

    /// Two independent actions instead of one switch: silence the tones, and
    /// either back up the originals (when no backup exists yet) or restore
    /// them. The buttons no longer double as state indicators — the card above
    /// says what ToneZero last knows, so a wrong-looking button can no longer
    /// imply a wrong state.
    private var toneActions: some View {
        VStack(spacing: 12) {
            Button {
                // A mis-tap used to write to the device straight away, so the
                // actual write now waits for an explicit confirmation.
                pendingWrite = .silence
            } label: {
                Label {
                    primaryTitle
                } icon: {
                    Image(systemName: displayState.isLost ? "wrench.and.screwdriver.fill" : "speaker.slash.fill")
                }
                .font(.headline)
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .tint(.orange)
            .disabled(actionsDisabled)

            if service.backupReady {
                Button {
                    pendingWrite = .restore
                } label: {
                    Label("Restore original tone", systemImage: "arrow.uturn.backward.circle.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .disabled(actionsDisabled)
            } else {
                Button {
                    Task { await service.backupOriginalTones() }
                } label: {
                    Label("Back Up Original Tones", systemImage: "square.and.arrow.down.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .disabled(actionsDisabled)

                Text("Original tones are backed up before the first change.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            Divider()

            Button {
                showingJournal = true
            } label: {
                HStack {
                    Label("Change log", systemImage: "clock.arrow.circlepath")
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .font(.subheadline)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.primary)
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 16))
    }

    /// What ToneZero last knows about the device, stated in words instead of
    /// being inferred from which button is on screen.
    ///
    /// Everything here comes from recorded events, so it describes the last
    /// observation — not the present moment. "Check" is the only way to turn a
    /// belief into a confirmation, which is why it sits here and stays manual.
    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: statusIconName)
                    .font(.title3)
                    .foregroundStyle(statusIconColor)
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 4) {
                    headline
                        .font(.title3.bold())
                        .foregroundStyle(displayState.isLost ? Color.orange : Color.primary)
                    if let detailText {
                        Text(verbatim: detailText)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                Button {
                    Task { await service.verifyToneStatus() }
                } label: {
                    Label("Check", systemImage: "checkmark.seal")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .tint(.orange)
                .controlSize(.regular)
                .frame(minWidth: 84, minHeight: 36)
                .disabled(actionsDisabled)
                .accessibilityLabel("Check tone status")
            }

            if displayState.isLost {
                Label(
                    "The tones on the device are original again. Silence was applied earlier, so either the device restarted or iOS regenerated them.",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.footnote)
                .foregroundStyle(.orange)
            }

            silenceCacheLine
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 16))
    }

    /// Whether a locked-screen run can work right now.
    ///
    /// Silence cannot be verified from the phone and the log is not visible
    /// there, so without this line the only way to learn the answer is to run
    /// the action and hope — which is exactly why a test run clicked Silence
    /// twice to be sure. It is one short line, not a card: it is a precondition,
    /// not a problem to act on until it goes stale.
    /// A green light has to mean the quick path can actually write. The cache
    /// manifest alone cannot answer that: `applyCachedSilenceBody` also refuses
    /// when the original backup is unusable, and deleting the backup in Files
    /// leaves a perfectly valid cache behind. Network is deliberately left out
    /// — the locked-screen Shortcut raises LocalDevVPN itself before the action.
    private var lockScreenReady: Bool {
        service.silenceCacheSummary.isReady && service.backupReady
    }

    private var silenceCacheLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: lockScreenReady ? "lock.open.fill" : "lock.fill")
                .font(.caption)
            Text(verbatim: silenceCacheText)
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(lockScreenReady ? Color.green : Color.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var silenceCacheText: String {
        // The one state that used to show green and then refuse on the device.
        if service.silenceCacheSummary.isReady && !service.backupReady {
            return String(localized: "Locked-screen silence not ready · no usable original backup")
        }
        switch service.silenceCacheSummary {
        case .ready(let files, let createdAt):
            return String(
                format: String(localized: "Locked-screen silence ready · cached %1$@ · %2$d files"),
                ToneZeroStamp.short(createdAt),
                files
            )
        case .missing:
            return String(localized: "Locked-screen silence not ready · tap Silence once with the screen unlocked")
        case .stale(let reason):
            return String(
                format: String(localized: "Locked-screen silence not ready · %@"),
                reason
            )
        }
    }

    /// A patched release disables every device action. Nothing on this screen
    /// can work there, and a greyed-out button plus the card above says so
    /// before a tap instead of after an alert.
    private var actionsDisabled: Bool {
        service.isBusy || service.isSystemPatched
    }

    private var displayState: ToneZeroDisplayState {
        status.displayState(backupReady: service.backupReady)
    }

    private var statusIconName: String {
        if displayState.isLost { return "exclamationmark.triangle.fill" }
        if displayState.needsRecheck { return "arrow.clockwise" }
        if displayState.isConfirmedSilent { return "checkmark.seal.fill" }
        if displayState.isSilenced { return "speaker.slash.fill" }
        return "waveform"
    }

    private var statusIconColor: Color {
        if displayState.isLost { return .orange }
        if displayState.needsRecheck { return .orange }
        if displayState.isConfirmedSilent { return .green }
        return .secondary
    }

    private var headline: Text {
        switch displayState {
        case .untouched:
            Text("Not changed yet")
        case .silencedVerified:
            Text("Silenced · confirmed")
        case .silencedUnverified:
            Text("Silenced · not confirmed")
        case .silencedAfterRestart:
            Text("Silence may be gone · phone restarted")
        case .silencedLegacy:
            Text("Silenced · not confirmed (no record before this update)")
        case .originalVerified:
            Text("Original tones")
        case .lost:
            Text("Silence is gone")
        }
    }

    private var detailText: String? {
        switch displayState {
        case .untouched:
            return String(localized: "Nothing has been applied on this device yet.")
        case .silencedVerified(let at):
            return String(format: String(localized: "Confirmed %@"), ToneZeroStamp.short(at))
        case .silencedUnverified(let at):
            return String(format: String(localized: "Applied %@ · not checked since"), ToneZeroStamp.short(at))
        case .silencedAfterRestart(let at):
            return String(
                format: String(localized: "Applied %@ · the phone restarted afterwards, so iOS may have put the tones back"),
                ToneZeroStamp.short(at)
            )
        case .silencedLegacy:
            return String(localized: "An original-tone backup exists, but this version has no record of the change.")
        case .originalVerified(let at):
            guard let at else {
                return String(localized: "The original tones are in place.")
            }
            return String(format: String(localized: "Confirmed %@"), ToneZeroStamp.short(at))
        case let .lost(appliedAt, foundAt):
            return String(
                format: String(localized: "Applied %@ · found original %@"),
                ToneZeroStamp.short(appliedAt),
                ToneZeroStamp.short(foundAt)
            )
        }
    }

    private var primaryTitle: Text {
        if displayState.isLost {
            return Text("Silence failed — tap to fix")
        }
        if case .silencedVerified = displayState { return Text("Reapply silence") }
        if case .silencedUnverified = displayState { return Text("Reapply silence") }
        if case .silencedAfterRestart = displayState { return Text("Reapply silence") }
        if case .silencedLegacy = displayState { return Text("Reapply silence") }
        return Text("Silence recording tone")
    }

    /// A real progress card, not the old red "warning" banner: an operation in
    /// flight is normal, not an error. The rotating stage message tells the
    /// user exactly what is happening so the app never looks frozen.
    private func progressCard(message: String) -> some View {
        HStack(spacing: 12) {
            ProgressView()
                .progressViewStyle(.circular)
                .tint(.orange)
            VStack(alignment: .leading, spacing: 3) {
                Text(message)
                    .font(.headline)
                Text("Working… keep ToneZero open.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.orange.opacity(0.12), in: .rect(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }

    private var airliftSetupCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Airlift Setup Required", systemImage: "link.badge.plus")
                .font(.headline)

            Text("Pair this iPhone and connect LocalDevVPN to allow ToneZero to access the recording tone files.")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            Button {
                showingAirliftSetup = true
            } label: {
                Label("Open Airlift Setup", systemImage: "gearshape")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 16))
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Keep the legal notice on the first screen: an IPA can be shared
            // without the README, and the notice has to travel with the app.
            VStack(alignment: .leading, spacing: 5) {
                Label("Legal notice", systemImage: "exclamationmark.shield.fill")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.orange)
                Text("In some jurisdictions the law requires the other party to be notified of a call recording. Disabling the disclosure tone may break that requirement. Use only where lawful and with any required consent — you are responsible for compliance where you use this app.")
                    .font(.footnote)
                    .foregroundStyle(.primary)
            }

            Divider()

            Label("Start and stop sounds are replaced with equal-length silence.", systemImage: "waveform.slash")
            Label("Changing the system language will force the original tones back.", systemImage: "globe")
            Label(
                "The periodic tone during a long recording lives on the read-only system volume and cannot be replaced.",
                systemImage: "bell.slash"
            )
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A write that is waiting for the user to confirm it.
private enum PendingWrite: String, Identifiable {
    case silence
    case restore

    var id: String { rawValue }
}

#Preview {
    ToneZeroRootView()
}
