//
//  SetupWizardView.swift
//  ToneZero
//
//  First-run wizard: legal notice, transport check, one-time direct-channel
//  probe, pairing when needed, and the finish screen. Detection is the only
//  place that ever probes the channel.
//

import SwiftUI
import ToneCore
import ToneUseCases

struct SetupWizardView: View {
    /// Which guide to show. A fresh install walks the legal notice and the
    /// one-time channel setup. A user arriving from 2.x already has a backup,
    /// a pairing record and a channel choice: their guide says what was kept,
    /// lets them confirm the new silence-length setting, and adopts the
    /// migrated pairing file instead of asking them to pair again.
    enum Mode {
        case fresh
        case upgrade
    }

    let mode: Mode
    @EnvironmentObject private var model: ToneScreenModel
    @Environment(\.dismiss) private var dismiss

    init(mode: Mode = .fresh) {
        self.mode = mode
    }

    @State private var step: Step = .welcome
    /// Actual navigation history, so Back always returns to the step the
    /// user came from — never to a skipped pairing step.
    @State private var history: [Step] = []
    @State private var usesPairingStep = true
    /// The environment (Wi-Fi + loopback tunnel) step only applies when the
    /// paired channel is part of this run; the direct channel never sees it.
    @State private var usesEnvironmentStep = true
    /// Existing pairing record adopted after the environment check.
    @State private var pendingAdoptAfterEnvironment = false
    @State private var detectionResult: DetectionResult?
    @State private var detecting = false
    @State private var showingPairing = false
    @State private var pairingReady = false
    @State private var checkMessage: String?
    @State private var silenceApplied = false
    @State private var silenceFailed = false
    @State private var silenceMessage: String?
    @State private var selectedMode = SilenceDuration.mode
    /// Set when the user picks the paired channel even though the direct
    /// channel tested fine (offered while the paired window is still open).
    @State private var prefersPaired = false
    /// Whether the wizard should lock the tone files once silence is written.
    @State private var locksAfterSilence = false

    /// Order follows the real flow: the direct-channel test always comes
    /// first, and the environment (Wi-Fi + tunnel) step is only inserted when
    /// the paired channel is needed or chosen.
    private enum Step: Int, CaseIterable {
        case welcome, silenceMode, detection, environment, pairing, silence, done
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                progress
                // Progress belongs under the step indicator, not below the
                // scroll area: at the bottom it squeezed the ScrollView so the
                // action button was clipped and the card covered it.
                if model.isBusy || detecting { busyCard }
                ScrollView {
                    stage
                        .frame(maxWidth: 640, alignment: .leading)
                        .frame(maxWidth: .infinity)
                }
                Spacer(minLength: 4)
                controls
            }
            .padding(ToneDesign.pagePadding)
            .background(ToneBackdrop())
            .navigationTitle("Setup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Skip") { finish() }
                }
            }
            .sheet(isPresented: $showingPairing, onDismiss: { refreshPairing() }) {
                PairingView()
            }
        }
        .tint(ToneDesign.signal)
        .fontDesign(.rounded)
    }

    // MARK: - Progress

    /// Steps that actually apply to this run: the environment and pairing
    /// steps are omitted when the direct channel works (or the paired channel
    /// is unavailable).
    private var plannedSteps: [Step] {
        Step.allCases.filter {
            ($0 != .pairing || usesPairingStep) && ($0 != .environment || usesEnvironmentStep)
        }
    }

    private var progress: some View {
        let steps = plannedSteps
        let index = steps.firstIndex(of: step) ?? 0
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                ForEach(Array(steps.enumerated()), id: \.element) { position, _ in
                    Capsule()
                        .fill(position <= index ? ToneDesign.signal : ToneDesign.line)
                        .frame(height: 4)
                        .frame(maxWidth: .infinity)
                }
            }
            Text("Step \(index + 1) of \(steps.count)")
                .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(ToneDesign.inkSecondary)
        }
    }

    @ViewBuilder
    private var stage: some View {
        switch step {
        case .welcome: welcomeStage
        case .silenceMode: silenceModeStage
        case .environment: environmentStage
        case .detection: detectionStage
        case .pairing: pairingStage
        case .silence: silenceStage
        case .done: doneStage
        }
    }

    // MARK: - Welcome

    private var welcomeStage: some View {
        VStack(alignment: .leading, spacing: 14) {
            ToneStageIcon(symbol: mode == .upgrade ? "arrow.up.circle.fill" : "waveform.slash")
            Text(mode == .upgrade ? "Updated to ToneZero 3" : "Welcome to ToneZero")
                .font(ToneDesign.title)
                .foregroundStyle(ToneDesign.ink)
            if mode == .upgrade {
                Text("Your original-tone backup, pairing record and saved preferences from the previous version were kept. This update adds the silence-length choice and the locked-screen cache — review the steps below; nothing on the device is changed until you run Silence.")
                    .font(.body)
                    .foregroundStyle(ToneDesign.inkSecondary)
                Text("The legal notice you accepted in the earlier version still applies: use the app only where lawful and with any required consent.")
                    .font(.footnote)
                    .foregroundStyle(ToneDesign.inkSecondary)
            } else {
                Text("ToneZero silences the spoken call-recording notice iOS plays when a recording starts and ends. Recording itself keeps working.")
                    .font(.body)
                    .foregroundStyle(ToneDesign.inkSecondary)
                ToneCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Legal notice", systemImage: "exclamationmark.shield.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(ToneDesign.amber)
                        Text("In some jurisdictions the law requires the other party to be notified of a call recording. Disabling the disclosure tone may break that requirement. Use only where lawful and with any required consent — you are responsible for compliance where you use this app.")
                            .font(.footnote)
                            .foregroundStyle(ToneDesign.inkSecondary)
                    }
                }
                ToneHint(
                    symbol: "bell.slash.fill",
                    message: String(localized: "The three “du… du… du…” countdown beeps and the short “dang” at the start of a recording, and the periodic tone during a long call, are played by iOS from the read-only system volume and cannot be removed. To avoid the periodic tone, keep a single recording to roughly 4 minutes or less."),
                    tint: ToneDesign.inkTertiary
                )
            }
        }
    }

    // MARK: - Silence mode

    private var silenceModeStage: some View {
        VStack(alignment: .leading, spacing: 14) {
            ToneStageIcon(symbol: "waveform")
            Text("Choose the silence length")
                .font(ToneDesign.title)
                .foregroundStyle(ToneDesign.ink)
            Text("Recording starts only after the silence finishes, so a shorter silence starts recording sooner. You can change this later in Settings.")
                .font(.body)
                .foregroundStyle(ToneDesign.inkSecondary)
            VStack(spacing: 10) {
                ForEach(SilenceMode.allCases) { mode in
                    ToneChoiceCard(
                        title: modeTitle(mode),
                        detail: modeDetail(mode),
                        selected: selectedMode == mode
                    ) {
                        selectedMode = mode
                    }
                }
            }
            if selectedMode != .original {
                ToneHint(
                    symbol: "exclamationmark.triangle.fill",
                    message: String(localized: "Experimental · only equal length has been confirmed on other devices. If a recording fails, choose Original length."),
                    tint: ToneDesign.amber
                )
            }
        }
        .onAppear { selectedMode = model.silenceMode }
    }

    private func modeTitle(_ mode: SilenceMode) -> String {
        switch mode {
        case .original: return String(localized: "Original length")
        case .generated: return String(localized: "Generated minimum · about 0.04 s")
        case .bundled: return String(localized: "Bundled minimum · 0.01–0.02 s")
        }
    }

    private func modeDetail(_ mode: SilenceMode) -> String {
        switch mode {
        case .original:
            return String(localized: "Each tone at its own original length. The only combination confirmed on other devices.")
        case .generated:
            return String(localized: "The encoder turns 0.02 s of input into two packets, so the file is about 0.04 s. Much earlier recording start, but not confirmed on other devices.")
        case .bundled:
            return String(localized: "Writes the three fixed files shipped with the app — m4a 0.01 s, each caf 0.02 s. The shortest possible; fixed bytes do not follow a format change in iOS.")
        }
    }

    // MARK: - Environment

    private var environmentStage: some View {
        VStack(alignment: .leading, spacing: 14) {
            ToneStageIcon(symbol: "network", tint: ToneDesign.paired)
            Text("Connect the device")
                .font(ToneDesign.title)
                .foregroundStyle(ToneDesign.ink)
            Text("The paired channel reads and writes files through the LocalDevVPN loopback tunnel. That tunnel needs Wi-Fi — it does not work over cellular.")
                .font(.body)
                .foregroundStyle(ToneDesign.inkSecondary)
            ToneCard {
                VStack(alignment: .leading, spacing: 10) {
                    ToneStatusRow(symbol: "wifi", label: "Wi-Fi",
                                  value: model.wifiUp ? String(localized: "Connected") : String(localized: "Not connected"),
                                  valueIsGood: model.wifiUp)
                    ToneStatusRow(symbol: "network", label: "Loopback tunnel",
                                  value: model.tunnelUp ? String(localized: "Connected") : String(localized: "Not connected"),
                                  valueIsGood: model.tunnelUp)
                }
            }
            if let message = environmentBlockedMessage {
                ToneHint(
                    symbol: "exclamationmark.triangle.fill",
                    message: message,
                    tint: ToneDesign.amber
                )
            }
            ToneHint(
                symbol: "info.circle",
                message: String(localized: "This step only prepares the paired channel: the direct channel needs no Wi-Fi or tunnel and skips it."),
                tint: ToneDesign.inkTertiary
            )
        }
        .onAppear { model.refreshNetwork() }
    }

    /// Shown under the status card while Continue is held back. The paired
    /// channel cannot read or write without both, and pressing Continue
    /// would only lead to a silence step that cannot finish.
    private var environmentBlockedMessage: String? {
        if !model.wifiUp {
            return String(localized: "ToneZero reaches the system tone files through the LocalDevVPN tunnel, and that tunnel does not work over cellular. Connect to Wi-Fi and try again.")
        }
        if !model.tunnelUp {
            return String(localized: "Wi-Fi is connected, but the loopback tunnel is not. Open LocalDevVPN, tap Connect, then return to ToneZero.")
        }
        return nil
    }

    // MARK: - Detection

    private var detectionStage: some View {
        VStack(alignment: .leading, spacing: 14) {
            ToneStageIcon(symbol: "bolt.fill")
            Text("Detect a direct channel")
                .font(ToneDesign.title)
                .foregroundStyle(ToneDesign.ink)
            Text("ToneZero tests once whether it can reach the tone files directly. If it works, that route is remembered and the rest of the setup is skipped — no pairing needed. Nothing is probed again on later runs.")
                .font(.body)
                .foregroundStyle(ToneDesign.inkSecondary)
            if mode == .upgrade, hasPairingFile {
                ToneHint(
                    symbol: "checkmark.seal.fill",
                    message: String(localized: "A pairing file from the previous version was kept. If the direct channel does not work, the paired channel is adopted without pairing again."),
                    tint: ToneDesign.signal
                )
            }
            if let result = detectionResult {
                detectionOutcome(result)
            }
            TonePrimaryButton(
                title: detectionButtonTitle,
                symbol: "bolt.fill",
                action: { runDetection() }
            )
            .disabled(detecting || model.isBusy)
        }
    }

    private var detectionButtonTitle: LocalizedStringKey {
        detectionResult == nil ? "Test direct channel" : "Test again"
    }

    @ViewBuilder
    private func detectionOutcome(_ result: DetectionResult) -> some View {
        switch result.route {
        case .hotd0g:
            if SystemCompatibility.airliftAvailable {
                VStack(alignment: .leading, spacing: 10) {
                    ToneHint(
                        symbol: "checkmark.circle.fill",
                        message: String(localized: "Direct channel works on this device. The paired channel is also available on this iOS release — choose the one to set up."),
                        tint: ToneDesign.signal
                    )
                    ToneChoiceCard(
                        title: String(localized: "Direct channel"),
                        detail: String(localized: "Detected and works on this device. No pairing or tunnel needed."),
                        selected: !prefersPaired
                    ) {
                        prefersPaired = false
                    }
                    ToneChoiceCard(
                        title: String(localized: "Paired channel"),
                        detail: String(localized: "Available on this iOS release. Needs pairing and the loopback tunnel."),
                        selected: prefersPaired
                    ) {
                        prefersPaired = true
                    }
                }
            } else {
                ToneHint(
                    symbol: "checkmark.circle.fill",
                    message: String(localized: "Direct channel works. This route is now saved."),
                    tint: ToneDesign.signal
                )
            }
        case .airlift:
            ToneHint(
                symbol: "link.circle.fill",
                message: String(localized: "Paired channel selected."),
                tint: ToneDesign.paired
            )
        case .none:
            VStack(alignment: .leading, spacing: 8) {
                ToneHint(
                    symbol: "exclamationmark.triangle.fill",
                    message: detectionFailureText(result),
                    tint: ToneDesign.amber
                )
                if let hint = ToneChannelFailure.message(for: result.failureCode) {
                    Text(hint)
                        .font(.footnote)
                        .foregroundStyle(ToneDesign.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let code = result.failureCode {
                    Text(verbatim: code)
                        .font(.caption2.monospaced())
                        .foregroundStyle(ToneDesign.inkTertiary)
                }
            }
        }
    }

    private func detectionFailureText(_ result: DetectionResult) -> String {
        result.needsAirliftSetup
            ? String(localized: "Direct channel unavailable. You can set up the paired channel next.")
            : String(localized: "Direct channel test failed, and the paired channel is not available on this iOS release.")
    }

    private func runDetection() {
        detecting = true
        detectionResult = nil
        Task {
            let result = await model.detectChannel()
            await MainActor.run {
                detectionResult = result
                prefersPaired = false
                detecting = false
            }
        }
    }

    // MARK: - Pairing

    private var pairingStage: some View {
        VStack(alignment: .leading, spacing: 14) {
            ToneStageIcon(symbol: "link.badge.plus", tint: ToneDesign.paired)
            Text("Pair this iPhone")
                .font(ToneDesign.title)
                .foregroundStyle(ToneDesign.ink)
            Text("Pairing lets ToneZero reach the system tone files through the paired channel.")
                .font(.body)
                .foregroundStyle(ToneDesign.inkSecondary)
            ToneCard {
                HStack(spacing: 10) {
                    Image(systemName: pairingReady ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(pairingReady ? ToneDesign.signal : ToneDesign.inkTertiary)
                    Text(pairingReady ? "Pairing file found" : "No pairing file yet")
                        .font(.subheadline)
                        .foregroundStyle(ToneDesign.ink)
                }
            }
            TonePrimaryButton(
                title: "Open pairing setup",
                symbol: "gearshape",
                tint: ToneDesign.paired,
                foreground: ToneDesign.onSignal,
                action: { showingPairing = true }
            )
            ToneChipButton(title: "Refresh pairing status", symbol: "arrow.clockwise", tint: ToneDesign.paired) {
                refreshPairing()
            }
        }
        .onAppear { refreshPairing() }
    }

    private func refreshPairing() {
        let path = PairingController.pairingFilePath()
        let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int) ?? 0
        pairingReady = size > 0
        if pairingReady, model.route != .airlift {
            _ = model.confirmAirlift()
        }
    }

    // MARK: - Silence

    /// The actual write step. Detection is read-only by design; the tones only
    /// change here, after the user sees the chosen length and the backup note.
    private var silenceStage: some View {
        // Kept compact so the closing test-call hint stays on screen without
        // scrolling: 10 pt rhythm, 12 pt cards and a single-line lock note.
        VStack(alignment: .leading, spacing: 10) {
            ToneStageIcon(symbol: "speaker.slash.fill")
            Text("Silence the recording tones")
                .font(ToneDesign.title)
                .foregroundStyle(ToneDesign.ink)
            Text("ToneZero backs up the original tones first, then writes the silent copies using the length you chose. This is the step that changes the tones on this iPhone.")
                .font(.body)
                .foregroundStyle(ToneDesign.inkSecondary)
            ToneCard(padding: 12) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: model.backupReady ? "checkmark.circle.fill" : "arrow.down.circle")
                        .foregroundStyle(model.backupReady ? ToneDesign.signal : ToneDesign.inkSecondary)
                    Text(model.backupReady
                        ? "Original tones are already backed up."
                        : "The originals are backed up automatically before the first change.")
                        .font(.footnote)
                        .foregroundStyle(ToneDesign.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if model.supportsLocking {
                ToneCard(padding: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        Toggle(isOn: $locksAfterSilence) {
                            HStack(spacing: 10) {
                                ToneIconTile(
                                    symbol: "lock.fill",
                                    tint: locksAfterSilence ? ToneDesign.amber : ToneDesign.inkSecondary,
                                    size: 28
                                )
                                Text("Lock the tone files after applying silence")
                                    .font(ToneDesign.rowTitle)
                                    .foregroundStyle(ToneDesign.ink)
                            }
                        }
                        .tint(ToneDesign.signal)
                        ToneHint(
                            symbol: "exclamationmark.triangle.fill",
                            message: String(localized: "Unlock before uninstalling ToneZero. A locked tone stays silent and iOS cannot rebuild it."),
                            tint: locksAfterSilence ? ToneDesign.amber : ToneDesign.inkTertiary
                        )
                    }
                }
            }
            TonePrimaryButton(
                title: silenceButtonTitle,
                symbol: "speaker.slash.fill",
                action: { runSilence() }
            )
            .disabled(model.isBusy || !model.pairedTransportReady)
            if let message = model.pairedTransportMessage {
                ToneHint(
                    symbol: "exclamationmark.triangle.fill",
                    message: message,
                    tint: ToneDesign.amber
                )
            }
            if let silenceMessage {
                ToneHint(
                    symbol: silenceFailed ? "exclamationmark.triangle.fill" : "checkmark.circle.fill",
                    message: silenceMessage,
                    tint: silenceFailed ? ToneDesign.amber : ToneDesign.signal
                )
            }
            ToneHint(
                symbol: "phone.fill",
                message: String(localized: "On the last step you can make a short test call to confirm the spoken disclosure is gone and call recording still works."),
                tint: ToneDesign.inkTertiary
            )
        }
        .onAppear { locksAfterSilence = model.lockEnabled }
    }

    private var silenceButtonTitle: LocalizedStringKey {
        silenceApplied ? "Apply silence again" : "Apply silence"
    }

    private func runSilence() {
        silenceMessage = nil
        silenceFailed = false
        Task { @MainActor in
            let result = await model.applySilence()
            var failed = result.state == .failed
            var message = model.notice?.message
            // The wizard shows the result inline; clear the shared notice so
            // Home does not repeat the same transient toast afterwards.
            model.dismissNotice()
            if !failed, model.supportsLocking {
                // Bring the device lock state in line with the choice above.
                if locksAfterSilence && !model.lockEnabled {
                    _ = await model.lockTones()
                    if !model.lockEnabled {
                        failed = true
                        message = String(localized: "Silence was applied, but the tone files could not be locked.")
                    }
                } else if !locksAfterSilence && model.lockEnabled {
                    _ = await model.unlockTones()
                }
            }
            silenceFailed = failed
            silenceApplied = result.state != .failed
            silenceMessage = message
        }
    }

    // MARK: - Done

    private var doneStage: some View {
        VStack(alignment: .leading, spacing: 14) {
            if model.route == .none {
                noChannelDone
            } else {
                ToneStageIcon(symbol: "checkmark.seal.fill")
                Text("You're all set")
                    .font(ToneDesign.title)
                    .foregroundStyle(ToneDesign.ink)
                Text("Make a short test call to confirm the spoken notice is gone and call recording still works. If the phone restarts later, iOS may restore the tones — open ToneZero and apply the silence again.")
                    .font(.body)
                    .foregroundStyle(ToneDesign.inkSecondary)
                if mode == .upgrade {
                    ToneHint(
                        symbol: "externaldrive.fill",
                        message: String(localized: "Your previous backup and pairing record are already in place."),
                        tint: ToneDesign.inkTertiary
                    )
                }
                ToneSecondaryButton(
                    title: "Check tone status",
                    symbol: "checkmark.seal",
                    action: {
                        checkMessage = nil
                        Task {
                            _ = await model.verifyStatus()
                            await MainActor.run {
                                checkMessage = model.notice?.message
                                // The wizard shows the result inline; clear the shared
                                // notice so Home does not repeat it after dismissal.
                                model.dismissNotice()
                            }
                        }
                    }
                )
                .disabled(model.isBusy || !model.pairedTransportReady)
                if let message = model.pairedTransportMessage {
                    ToneHint(
                        symbol: "exclamationmark.triangle.fill",
                        message: message,
                        tint: ToneDesign.amber
                    )
                }
                if let message = checkMessage {
                    ToneHint(
                        symbol: "checkmark.seal.fill",
                        message: message,
                        tint: ToneDesign.signal
                    )
                }
            }
        }
    }

    @ViewBuilder
    private var noChannelDone: some View {
        ToneStageIcon(symbol: "exclamationmark.triangle.fill", tint: ToneDesign.amber)
        Text("No channel is available yet")
            .font(ToneDesign.title)
            .foregroundStyle(ToneDesign.ink)
        Text("The direct channel test did not pass, and the paired channel is not available on this iOS release. You can re-run the channel test later in Settings.")
            .font(.body)
            .foregroundStyle(ToneDesign.inkSecondary)
    }

    // MARK: - Controls

    private var busyCard: some View {
        ToneCard(padding: 12) {
            HStack(spacing: 10) {
                ProgressView()
                    .tint(ToneDesign.signal)
                Text(busyText)
                    .font(.subheadline)
                    .foregroundStyle(ToneDesign.inkSecondary)
            }
        }
    }

    private var busyText: String {
        if detecting {
            return String(localized: "Testing the direct channel…")
        }
        return model.busyMessage ?? String(localized: "Working…")
    }

    private var controls: some View {
        HStack(spacing: 12) {
            if !history.isEmpty {
                ToneChipButton(title: "Back", symbol: "chevron.left") {
                    goBack()
                }
                .disabled(model.isBusy || detecting)
            }
            Spacer()
            if step == .done {
                ToneChipButton(title: "Finish", symbol: "checkmark", filled: true) {
                    finish()
                }
            } else {
                ToneChipButton(title: "Continue", symbol: "arrow.right", filled: true) {
                    nextStep()
                }
                .disabled(model.isBusy || detecting || continueBlocked)
            }
        }
    }

    private var continueBlocked: Bool {
        switch step {
        case .detection:
            return detectionResult == nil
        case .environment:
            // The paired route cannot proceed without Wi-Fi and the tunnel;
            // the status card and hint above say which one is missing.
            return !model.wifiUp || !model.tunnelUp
        case .pairing:
            return model.route != .airlift
        case .silence:
            return !silenceApplied
        default:
            return false
        }
    }

    private func goBack() {
        guard let previous = history.popLast() else { return }
        if previous == .detection {
            // Going back to the test makes the plan unknown again: both the
            // environment and pairing steps are provisionally shown until the
            // next Continue chooses the route.
            usesEnvironmentStep = true
            usesPairingStep = true
            pendingAdoptAfterEnvironment = false
        }
        step = previous
    }

    private func advance(to next: Step) {
        history.append(step)
        step = next
    }

    private func nextStep() {
        switch step {
        case .welcome:
            advance(to: .silenceMode)
        case .silenceMode:
            model.selectSilenceMode(selectedMode)
            // The direct-channel test always comes first; Wi-Fi and the tunnel
            // are only relevant if the test fails or the paired channel is
            // chosen afterwards.
            advance(to: .detection)
        case .detection:
            guard let result = detectionResult else { return }
            switch result.route {
            case .hotd0g:
                if prefersPaired, SystemCompatibility.airliftAvailable {
                    usesEnvironmentStep = true
                    if hasPairingFile {
                        // Pairing already exists: check the tunnel, then adopt
                        // the paired channel and skip the pairing step.
                        usesPairingStep = false
                        pendingAdoptAfterEnvironment = true
                    } else {
                        usesPairingStep = true
                        pendingAdoptAfterEnvironment = false
                    }
                    advance(to: .environment)
                } else {
                    usesEnvironmentStep = false
                    usesPairingStep = false
                    pendingAdoptAfterEnvironment = false
                    advance(to: .silence)
                }
            case .airlift:
                usesEnvironmentStep = true
                if mode == .upgrade, hasPairingFile {
                    usesPairingStep = false
                    pendingAdoptAfterEnvironment = true
                } else {
                    usesPairingStep = true
                    pendingAdoptAfterEnvironment = false
                }
                advance(to: .environment)
            case .none:
                if !result.needsAirliftSetup {
                    usesEnvironmentStep = false
                    usesPairingStep = false
                    pendingAdoptAfterEnvironment = false
                    advance(to: .done)
                } else if mode == .upgrade, hasPairingFile {
                    // 2.x already paired: check the tunnel, then keep the
                    // migrated record and adopt the paired channel instead of
                    // asking to pair again.
                    usesEnvironmentStep = true
                    usesPairingStep = false
                    pendingAdoptAfterEnvironment = true
                    advance(to: .environment)
                } else {
                    usesEnvironmentStep = true
                    usesPairingStep = true
                    pendingAdoptAfterEnvironment = false
                    advance(to: .environment)
                }
            }
        case .environment:
            guard model.wifiUp, model.tunnelUp else { return }
            if pendingAdoptAfterEnvironment {
                pendingAdoptAfterEnvironment = false
                adoptExistingPairing()
            } else {
                advance(to: .pairing)
            }
        case .pairing:
            guard model.route == .airlift else { return }
            advance(to: .silence)
        case .silence:
            guard silenceApplied else { return }
            advance(to: .done)
        case .done:
            finish()
        }
    }

    private var hasPairingFile: Bool {
        let path = PairingController.pairingFilePath()
        let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int) ?? 0
        return size > 0
    }

    private func adoptExistingPairing() {
        ToneZeroLog.shared.append("pairing: wizard upgrade adopting migrated pairing record")
        _ = model.confirmAirlift()
        advance(to: model.route == .airlift ? .silence : .done)
    }

    private func finish() {
        model.selectSilenceMode(selectedMode)
        ToneZeroOnboarding.markDone()
        dismiss()
    }
}

/// Persists whether the guide has been completed or skipped, and whether a
/// user arriving from 2.x still needs the upgrade guide. One flag is kept per
/// concern so a fresh install never inherits an upgrade state by accident.
/// Earlier 3.0 betas carry their own completed flag: their data still migrates
/// at launch, but they are not pushed back through setup.
enum ToneZeroOnboarding {
    private static let key = "ToneZeroOnboardingDone"
    private static let upgradeKey = "ToneZeroOnboardingUpgradePending"

    static var isDone: Bool {
        UserDefaults.standard.bool(forKey: key)
    }

    /// True only for a 2.x user whose legacy data was migrated and who has not
    /// finished the upgrade guide yet. Pre-build50 3.0 betas already marked
    /// onboarding done, so they keep their existing guide state.
    static var isUpgradePending: Bool {
        !isDone && UserDefaults.standard.bool(forKey: upgradeKey)
    }

    /// Short label for the launch log: fresh / upgrade / done.
    static var guideLabel: String {
        if isDone { return "done" }
        return isUpgradePending ? "upgrade" : "fresh"
    }

    /// Called once at launch after the one-time legacy-layout migration.
    static func noteLegacyDataMigrated(_ foundLegacy: Bool) {
        guard !isDone else { return }
        if foundLegacy {
            UserDefaults.standard.set(true, forKey: upgradeKey)
        }
    }

    static func markDone() {
        UserDefaults.standard.set(true, forKey: key)
        UserDefaults.standard.removeObject(forKey: upgradeKey)
    }

    static func reset() {
        UserDefaults.standard.removeObject(forKey: key)
        UserDefaults.standard.removeObject(forKey: upgradeKey)
    }
}

#Preview {
    SetupWizardView()
        .environmentObject(ToneScreenModel.shared)
}
