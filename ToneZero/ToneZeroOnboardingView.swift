import SwiftUI
import Network
import ToneCore
import ToneUseCases

/// First-run setup wizard. It walks a new install through the operations that
/// matter, in the order that makes them work: understand the legal context,
/// confirm the transport (Wi-Fi + loopback tunnel), pair the device, silence
/// the tones, and finish with an optional check.
///
/// The wizard deliberately reuses `CallRecordingToneService` instead of
/// reimplementing any tone logic — every button calls the same method the home
/// screen uses, so there is a single code path for silence and check.
/// A backup is optional now: iOS regenerates the originals when the system
/// language changes, so no step refuses to advance because a copy is missing.
/// It can be skipped at any time and restarted from Settings.
struct ToneZeroOnboardingView: View {
    @ObservedObject private var service = CallRecordingToneService.shared
    @ObservedObject private var composition = AppComposition.shared
    @Environment(\.dismiss) private var dismiss

    @State private var step: Step = .welcome
    @State private var showingAirliftSetup = false
    @State private var pairingReady = false
    /// Each step keeps its own result. The home screen's shared messages can
    /// be cleared by a refresh, so the wizard must not depend on them.
    @State private var silenceMessage: String?
    @State private var silenceError: String?
    @State private var checkMessage: String?
    @State private var checkError: String?
    /// The one-time direct-channel probe result. `nil` until the user runs it.
    @State private var detectionResult: DetectionResult?
    @State private var detecting = false
    /// Triggers a re-read when Wi-Fi or the VPN changes while the wizard is
    /// open. It is only a trigger: the decision still comes from the interface
    /// table, because `NWPath` reports the Wi-Fi path as unsatisfied once the
    /// loopback VPN owns the default route.
    @State private var pathMonitor: NWPathMonitor?

    private enum Step: Int, CaseIterable {
        case welcome, environment, detection, pairing, silence, done
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                progress
                if service.isSystemPatched {
                    patchedNotice
                }
                ScrollView { stage }
                // Pinned above the buttons so it stays visible on a long step.
                if service.isBusy {
                    busyCard
                }
                Spacer(minLength: 4)
                controls
            }
            .padding(20)
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Setup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    // Skip stays live on a patched release: the wizard cannot
                    // do anything there, and trapping the user inside it would
                    // be worse than letting them close it.
                    Button("Skip") { finish() }
                        .disabled(service.isBusy)
                }
            }
            .sheet(isPresented: $showingAirliftSetup, onDismiss: {
                refreshPairing()
                service.refreshNetworkState()
            }) {
                ToneZeroAirliftSetupView()
            }
            .onAppear {
                service.setAlertsSuppressed(true)
                refreshPairing()
                service.refreshNetworkState()
                startPathMonitor()
            }
            .onDisappear {
                stopPathMonitor()
                service.setAlertsSuppressed(false)
            }
        }
    }

    // MARK: - Progress

    /// Same card as the home screen. The wizard runs the very same service
    /// calls, and that service publishes the current stage the whole way
    /// ("Reading the original tones…", "Writing silence to the device…"), but
    /// the wizard used to render none of it: the button simply greyed out, so a
    /// slow tunnel looked like a dead tap.
    private var busyCard: some View {
        HStack(spacing: 12) {
            ProgressView()
                .progressViewStyle(.circular)
                .tint(.orange)
            VStack(alignment: .leading, spacing: 3) {
                Text(service.busyMessage ?? String(localized: "Working…"))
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

    /// Shown on a release where Apple closed the file channel. The wizard stays
    /// browsable — reading what it would do is harmless — but every action is
    /// disabled, because the first one that ran would move a tone out of its
    /// folder with no way to put it back.
    private var patchedNotice: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("This iOS release cannot be used", systemImage: "xmark.octagon.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.red)

            Text(
                String(
                    format: String(localized: "%@ is past the release where Apple closed the file channel, so none of these steps can run. If the tones are silenced and you want the originals back, change the system language once (Settings › General › Language & Region)."),
                    SystemCompatibility.currentVersionDescription
                )
            )
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color.red.opacity(0.12), in: .rect(cornerRadius: 14))
    }

    private var progress: some View {
        VStack(spacing: 6) {
            HStack {
                Text("Step \(step.rawValue + 1) of \(Step.allCases.count)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
            }
            ProgressView(value: Double(step.rawValue + 1), total: Double(Step.allCases.count))
                .tint(.orange)
        }
    }

    // MARK: - Stages

    @ViewBuilder
    private var stage: some View {
        switch step {
        case .welcome: welcomeStage
        case .environment: environmentStage
        case .detection: detectionStage
        case .pairing: pairingStage
        case .silence: silenceStage
        case .done: doneStage
        }
    }

    private var welcomeStage: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: "waveform.slash")
                .font(.system(size: 44, weight: .semibold))
                .foregroundStyle(.orange)
            Text("Welcome to ToneZero")
                .font(.title2.bold())
            Text("ToneZero silences the two beeps iOS plays when a call recording starts and ends. Recording itself keeps working. Saving a backup is optional: it gives you a one-tap restore, but changing the system language once also brings the originals back.")
                .font(.body)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 6) {
                Label("Legal notice", systemImage: "exclamationmark.shield.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.orange)
                Text("In some jurisdictions the law requires the other party to be notified of a call recording. Disabling the disclosure tone may break that requirement. Use only where lawful and with any required consent — you are responsible for compliance where you use this app.")
                    .font(.footnote)
                    .foregroundStyle(.primary)
            }
            .padding(14)
            .background(Color.orange.opacity(0.10), in: .rect(cornerRadius: 14))
        }
    }

    private var environmentStage: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: "network")
                .font(.system(size: 40, weight: .semibold))
                .foregroundStyle(.orange)
            Text("Connect the device")
                .font(.title3.bold())
            Text("Every tone operation reads or writes files on the iPhone through the LocalDevVPN loopback tunnel. That tunnel needs Wi-Fi — it does not work over cellular.")
                .font(.body)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 10) {
                requirementRow(
                    title: "Wi-Fi",
                    ok: service.wifiUp,
                    detail: "Connect to a Wi-Fi network."
                )
                requirementRow(
                    title: "Loopback tunnel",
                    ok: service.tunnelUp,
                    detail: "Open LocalDevVPN and tap Connect."
                )
            }
            .padding(14)
            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 14))

            // No "Check again" button here on purpose. Both rows follow the
            // interface table and refresh themselves while this screen is open,
            // and pairing — which any real probe needs — happens in the next
            // step, so a tap could only ever answer "not paired yet".
            Text("Turning Wi-Fi or the VPN on or off while this screen is open updates both rows automatically.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// The one-time direct-channel probe. It runs a full business test — read
    /// the originals, write matching silence, read back and confirm by
    /// waveform — and restores the originals if anything fails. Passing here
    /// means the route is remembered and no pairing is needed; failing means
    /// the wizard offers the paired channel (where iOS still supports it).
    private var detectionStage: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: "bolt.fill")
                .font(.system(size: 40, weight: .semibold))
                .foregroundStyle(.orange)
            Text("Detect a direct channel")
                .font(.title3.bold())
            Text("ToneZero tests once whether it can reach the tone files directly. If it works, that route is remembered and the rest of the setup is skipped — no pairing needed. Nothing is probed again on later runs.")
                .font(.body)
                .foregroundStyle(.secondary)

            if detecting {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Testing the direct channel…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } else if let result = detectionResult {
                detectionOutcome(result)
            }

            Button {
                runDetection()
            } label: {
                Label(detectionResult == nil ? "Test direct channel" : "Test again",
                      systemImage: "bolt.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
            .controlSize(.large)
            .disabled(detecting || service.isBusy)
        }
    }

    @ViewBuilder
    private func detectionOutcome(_ result: DetectionResult) -> some View {
        switch result.route {
        case .hotd0g:
            Label("Direct channel works. This route is now saved.", systemImage: "checkmark.circle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.green)
        case .airlift:
            Label("Paired channel selected.", systemImage: "link.circle.fill")
                .font(.subheadline)
                .foregroundStyle(.blue)
        case .none:
            VStack(alignment: .leading, spacing: 6) {
                Label(
                    result.needsAirliftSetup
                        ? "Direct channel unavailable. You can set up the paired channel next."
                        : "No channel is available on this iOS release.",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.subheadline)
                .foregroundStyle(.orange)
                if let code = result.failureCode {
                    Text(verbatim: code)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func requirementRow(title: LocalizedStringKey, ok: Bool, detail: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: ok ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(ok ? .green : .secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                if !ok { Text(detail).font(.footnote).foregroundStyle(.secondary) }
            }
        }
    }

    private var pairingStage: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: "link.badge.plus")
                .font(.system(size: 40, weight: .semibold))
                .foregroundStyle(.orange)
            Text("Pair this iPhone")
                .font(.title3.bold())
            Text("Pairing lets ToneZero reach the system tone files. On iOS 27+ you can pair on the device itself in Settings › Developer Mode; first enter the phone's unlock passcode, then the pairing code appears in ToneZero.")
                .font(.body)
                .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                Image(systemName: pairingReady ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(pairingReady ? .green : .secondary)
                Text(pairingReady ? "Pairing file found" : "No pairing file yet")
                    .font(.subheadline)
            }

            Button {
                showingAirliftSetup = true
            } label: {
                Label("Open Airlift Setup", systemImage: "gearshape")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
            .controlSize(.large)
            Button {
                refreshPairing()
            } label: {
                Label("Refresh pairing status", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.bordered)
            Text("Pairing writes the file in the background. Refresh after importing one, or after pairing finishes.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var silenceStage: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: "speaker.slash.fill")
                .font(.system(size: 40, weight: .semibold))
                .foregroundStyle(.orange)
            Text("Apply the silence")
                .font(.title3.bold())
            Text("ToneZero writes silent files matched to the originals' format and length. A backup is optional — it gives you a one-tap restore. Without one, change the system language once to get the originals back.")
                .font(.body)
                .foregroundStyle(.secondary)

            if let message = silenceMessage {
                Text(message).font(.footnote).foregroundStyle(.green)
            }
            if let error = silenceError {
                Text(error).font(.footnote).foregroundStyle(.orange)
                Text("Nothing was changed by a failed attempt. Retry, or continue and use the home screen later.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Button {
                silenceMessage = nil
                silenceError = nil
                Task {
                    await service.applySilentTone()
                    silenceMessage = service.successMessage
                    silenceError = service.lastError
                }
            } label: {
                Label(
                    silenceError == nil ? "Silence recording tone" : "Retry silence",
                    systemImage: "speaker.slash.fill"
                )
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
            .controlSize(.large)
            .disabled(service.isBusy || service.isSystemPatched)
        }
    }

    private var doneStage: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 48, weight: .semibold))
                .foregroundStyle(.green)
            Text("You're all set")
                .font(.title2.bold())
            Text("Make a short test call to confirm by ear that the beeps are gone and that call recording still works. If the phone restarts later, iOS may restore the tones — just open ToneZero and apply the silence again. You can also check the result below at any time.")
                .font(.body)
                .foregroundStyle(.secondary)

            Divider()

            // Optional, never a gate: the check only reads the tones and may
            // fail on releases whose read channel is unavailable. It must not
            // keep the user from finishing setup.
            Button {
                checkMessage = nil
                checkError = nil
                Task {
                    await service.verifyToneStatus()
                    checkMessage = service.verificationMessage
                    checkError = service.lastError
                }
            } label: {
                Label(checkError == nil ? "Check tone status" : "Check again",
                      systemImage: "checkmark.seal")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .disabled(service.isBusy || service.isSystemPatched)

            if let message = checkMessage {
                Text(message).font(.footnote).foregroundStyle(.primary)
            }
            if let error = checkError {
                Text(error).font(.footnote).foregroundStyle(.orange)
            }
        }
    }

    // MARK: - Controls

    /// Navigation stays available after a failed attempt. Skipping is always
    /// possible from the toolbar; no step holds the user hostage over a backup
    /// or an unreliable read channel.
    private var controls: some View {
        HStack(spacing: 12) {
            if step != .welcome {
                Button("Back") { step = Step(rawValue: step.rawValue - 1)! }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .disabled(service.isBusy)
            }
            Spacer()
            if step == .done {
                Button("Finish") { finish() }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .controlSize(.large)
            } else {
                Button("Continue") { step = nextStep() }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .controlSize(.large)
                    .disabled(service.isBusy || detecting || (step == .detection && detectionResult == nil))
            }
        }
    }

    // MARK: - Helpers

    private func refreshPairing() {
        let path = PairingController.pairingFilePath()
        let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int) ?? 0
        pairingReady = size > 0
        // Pairing file present: record the paired route so daily runs follow
        // it without ever probing the direct channel again.
        if pairingReady, composition.snapshot.route != .airlift {
            _ = composition.confirmAirlift()
        }
    }

    /// Runs the one-time direct-channel business test. The case restores the
    /// originals on failure, so this never leaves the device half-silenced.
    private func runDetection() {
        detecting = true
        Task {
            let result = await composition.detectChannel()
            await MainActor.run {
                detectionResult = result
                detecting = false
            }
        }
    }

    /// Where "Continue" goes. A passing direct probe skips pairing entirely
    /// (the probe already silenced and verified the tones), so the wizard goes
    /// straight to done. A failure routes to pairing where that is possible.
    private func nextStep() -> Step {
        switch step {
        case .detection:
            guard let result = detectionResult else { return .detection }
            switch result.route {
            case .hotd0g: return .done
            case .airlift: return .pairing
            case .none: return result.needsAirliftSetup ? .pairing : .done
            }
        default:
            return Step(rawValue: step.rawValue + 1) ?? .done
        }
    }

    /// Starts a generic path monitor purely as a change trigger, so the two
    /// rows update when the user flips Wi-Fi or the VPN and comes back. The
    /// verdict itself is read from the interface table inside the service.
    private func startPathMonitor() {
        guard pathMonitor == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { _ in
            Task { @MainActor in
                CallRecordingToneService.shared.refreshNetworkState()
            }
        }
        monitor.start(queue: DispatchQueue(label: "com.tonezero.onboarding.path"))
        pathMonitor = monitor
    }

    private func stopPathMonitor() {
        pathMonitor?.cancel()
        pathMonitor = nil
    }

    private func finish() {
        // Keep the wizard's results on its own screen only. Without this, a
        // just-failed step could pop an old global alert on the home screen.
        service.clearTransientFeedback()
        ToneZeroOnboarding.markDone()
        dismiss()
    }
}

/// Persists whether the first-run wizard has been completed or skipped.
enum ToneZeroOnboarding {
    private static let key = "ToneZeroOnboardingDone"

    static var isDone: Bool {
        UserDefaults.standard.bool(forKey: key)
    }

    static func markDone() {
        UserDefaults.standard.set(true, forKey: key)
    }

    static func reset() {
        UserDefaults.standard.removeObject(forKey: key)
    }
}

#Preview {
    ToneZeroOnboardingView()
}
