//
//  HomeView.swift
//  ToneZero
//
//  The home screen: one status console, the remembered route, the two device
//  actions and the notices that explain what is wrong. Every value comes from
//  the L3 state layer; the view makes no business decision.
//

import SwiftUI
import UIKit
import ToneCore
import ToneUseCases

struct HomeView: View {
    @EnvironmentObject private var model: ToneScreenModel
    @Environment(\.scenePhase) private var scenePhase

    @State private var showingSettings = false
    @State private var showingOnboarding = false
    @State private var pendingWrite: PendingWrite?
    @State private var loggedMotionState = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: ToneDesign.sectionSpacing) {
                    brandHeader
                    routeStrip
                    heroCard
                    banners
                    actions
                    notesCard
                }
                .padding(.horizontal, ToneDesign.pagePadding)
                .frame(maxWidth: 720, alignment: .leading)
                .padding(.top, 6)
                .padding(.bottom, 32)
            }
            .background(ToneBackdrop())
            .overlay(alignment: .top) {
                // Confirmations show at the top, right under the bar, where
                // the eye already is after tapping an action — the bottom
                // placement was easy to miss. They still fade by themselves
                // and carry no button.
                if let notice = model.notice, notice.isTransient {
                    transientToast(notice)
                        .padding(.horizontal, ToneDesign.pagePadding)
                        .padding(.top, 8)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(.easeOut(duration: 0.24), value: model.notice)
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showingSettings) { SettingsView() }
            .sheet(isPresented: $showingOnboarding) {
                SetupWizardView(mode: ToneZeroOnboarding.isUpgradePending ? .upgrade : .fresh)
            }
            .alert(pendingWriteTitle, isPresented: pendingBinding, presenting: pendingWrite) { prompt in
                switch prompt {
                case .silence:
                    Button("Cancel", role: .cancel) {}
                    Button("Apply Silence") {
                        Task { await model.applySilence() }
                    }
                case .restore:
                    Button("Cancel", role: .cancel) {}
                    Button("Restore", role: .destructive) {
                        Task { await model.restoreOriginals() }
                    }
                case .lock:
                    Button("Cancel", role: .cancel) {}
                    Button("Lock now") {
                        Task { await model.setToneLock(true) }
                    }
                }
            } message: { prompt in
                switch prompt {
                case .silence:
                    Text(silenceMessage)
                case .restore:
                    Text(restoreMessage)
                case .lock:
                    Text("Locking the tone files protects the silence from being reverted, but it also stops iOS rebuilding them. Before you uninstall or remove ToneZero, return here and unlock.")
                }
            }
        }
        .tint(ToneDesign.signal)
        .fontDesign(.rounded)
        .onOpenURL { url in
            handleIncomingURL(url)
        }
        .onAppear {
            model.refresh()
            if !loggedMotionState {
                loggedMotionState = true
                ToneZeroLog.shared.append(
                    "motion: system reduceMotion=\(UIAccessibility.isReduceMotionEnabled ? "on" : "off")"
                )
            }
            // Read the real lock flags on every launch so the setting and the
            // restore warning match the device after an app update.
            Task { await model.refreshLockedTones() }
            // A remembered, usable channel outranks the onboarding flag: an
            // app update must not make the user pick the channel again.
            if !ToneZeroOnboarding.isDone && !model.hasUsableRoute {
                showingOnboarding = true
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                // Also re-reads the cache summary: the user can delete the
                // cache folder in Files while ToneZero is in the background.
                model.refresh()
            }
        }
        // Sheets keep the parent alive, so onAppear does not run again when
        // the wizard or Settings is dismissed. Refresh the device-derived
        // state (backup, cache, lock flags) explicitly on close.
        .onChange(of: showingOnboarding) { _, showing in
            guard !showing else { return }
            model.refresh()
            Task { await model.refreshLockedTones() }
        }
        .onChange(of: showingSettings) { _, showing in
            guard !showing else { return }
            model.refresh()
            Task { await model.refreshLockedTones() }
        }
    }

    // MARK: - Identity

    /// The brand mark sits in the page itself instead of the navigation bar,
    /// so it can be large and carry motion without fighting the system chrome.
    private var brandHeader: some View {
        HStack(alignment: .center) {
            ToneWordmark()
            Spacer(minLength: 0)
        }
        .padding(.top, 2)
    }

    // MARK: - Route

    private var routeStrip: some View {
        let present = model.homePresentation
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                TonePill(
                    symbol: routeSymbol(present.routeBadge),
                    title: routeTitle(present.routeBadge),
                    tint: routeTint(present.routeBadge)
                )
                Spacer(minLength: 8)
                // Settings lives in the same capsule family as the channel
                // pill and "Check" instead of a toolbar button: on iOS 26/27
                // the toolbar gave it a bright glass bubble that clashed
                // with the dark console.
                ToneLinkChip(title: "Settings", symbol: "gearshape.fill", tint: ToneDesign.inkSecondary) {
                    showingSettings = true
                }
            }
            if present.showsSetupGuide {
                ToneLinkChip(title: "Set up a channel", symbol: "wand.and.stars") {
                    showingOnboarding = true
                }
            }
        }
    }

    private func routeSymbol(_ badge: RouteBadge) -> String {
        switch badge {
        case .direct: return "bolt.fill"
        case .paired: return "link.circle.fill"
        case .none: return "questionmark.circle.fill"
        }
    }

    private func routeTitle(_ badge: RouteBadge) -> LocalizedStringKey {
        switch badge {
        case .direct: return "Direct channel"
        case .paired: return "Paired channel"
        case .none: return "Channel not set up"
        }
    }

    private func routeTint(_ badge: RouteBadge) -> Color {
        switch badge {
        case .direct: return ToneDesign.signal
        case .paired: return ToneDesign.paired
        case .none: return ToneDesign.amber
        }
    }

    // MARK: - Hero

    private var heroCard: some View {
        let state = model.displayState
        return ToneCard {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .center, spacing: 8) {
                    statusEyebrow(state)
                    Spacer(minLength: 8)
                    ToneLinkChip(title: "Check", symbol: "checkmark.seal.fill") {
                        Task { await model.verifyStatus() }
                    }
                    .disabled(!canCheck)
                    .opacity(canCheck ? 1 : 0.45)
                }
                HStack(alignment: .center, spacing: 16) {
                    ToneDial(state: state)
                        .overlay {
                            // "Silence written" scene: ripples leave the dial
                            // and fireflies drift upward, once per success.
                            ToneFireflyRitual(mode: .silence, cue: model.motionCue)
                        }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(stateHeadline(state))
                            .font(ToneDesign.display)
                            .foregroundStyle(ToneDesign.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        if let detail = stateDetail(state) {
                            Text(detail)
                                .font(.footnote)
                                .foregroundStyle(ToneDesign.inkSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                if state.isLost {
                    ToneHint(
                        symbol: "exclamationmark.triangle.fill",
                        message: String(localized: "The tones on the device are original again. Silence was applied earlier, so either the device restarted or iOS regenerated them."),
                        tint: ToneDesign.amber
                    )
                }
                if model.route != .none {
                    Rectangle()
                        .fill(ToneDesign.line)
                        .frame(height: 1)
                    lockBlock
                    Rectangle()
                        .fill(ToneDesign.line)
                        .frame(height: 1)
                    quickModeBlock
                }
            }
        }
    }

    /// Whether a locked-screen Shortcut can write right now. The 3.0 console
    /// dropped the 2.x line, so deleting the cache (or switching length while
    /// the cache could not follow) left Home with no warning until the
    /// Shortcut failed. Amber whenever quick mode is not ready.
    private var quickModeBlock: some View {
        let ready = model.quickModeReady
        return HStack(alignment: .top, spacing: 8) {
            Image(systemName: ready ? "bolt.badge.clock.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 16, alignment: .center)
                .padding(.top, 1)
            Text(verbatim: model.quickModeSummary)
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(ready ? ToneDesign.inkSecondary : ToneDesign.amber)
        .accessibilityElement(children: .combine)
    }

    private func statusEyebrow(_ state: ToneZeroDisplayState) -> some View {
        let tint = stateTint(state)
        return HStack(spacing: 6) {
            Circle()
                .fill(tint)
                .frame(width: 6, height: 6)
            Text(stateEyebrow(state))
                .font(ToneDesign.label)
                .textCase(.uppercase)
                .tracking(1.3)
                .foregroundStyle(tint)
        }
    }

    private func stateEyebrow(_ state: ToneZeroDisplayState) -> LocalizedStringKey {
        if state.isLost { return "Action needed" }
        if state.needsRecheck { return "Recheck due" }
        if state.isConfirmedSilent { return "Confirmed" }
        if state.isSilenced { return "Applied" }
        if case .originalVerified = state { return "Original" }
        return "Not started"
    }

    /// Reads the device's real lock state, not a stored preference. The
    /// paired channel has no lock capability, so it says so instead of
    /// pretending the files are unlocked. On the direct channel the row is
    /// always followed by an unlock-before-uninstalling note with an icon.
    private var lockBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                ToneIconTile(symbol: lockStatusSymbol, tint: lockStatusTint, size: 32)
                    .overlay {
                        // Lock / unlock scene: amber fireflies gather into the
                        // lock when locking; cyan ones scatter out when freeing.
                        ToneFireflyRitual(mode: .lockToggle, cue: model.motionCue)
                    }
                Text(lockStatusText)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ToneDesign.ink)
                Spacer(minLength: 8)
                if model.supportsLocking {
                    // Lock and unlock directly from Home — no detour through
                    // Settings. Locking asks first because forgetting to
                    // unlock before uninstalling leaves the tones silent.
                    // The label is the action ("Lock now" / "Unlock"), not the
                    // bare state word, so it never reads as "not locked —
                    // locked?" next to the status text.
                    ToneLinkChip(
                        title: model.lockEnabled ? "Unlock" : "Lock now",
                        symbol: model.lockEnabled ? "lock.open.fill" : "lock.fill",
                        tint: model.lockEnabled ? ToneDesign.amber : ToneDesign.signal
                    ) {
                        if model.lockEnabled {
                            Task { await model.setToneLock(false) }
                        } else {
                            pendingWrite = .lock
                        }
                    }
                    .disabled(model.isBusy)
                    .opacity(model.isBusy ? 0.45 : 1)
                }
            }
            if model.supportsLocking {
                ToneHint(
                    symbol: "exclamationmark.triangle.fill",
                    message: String(localized: "Unlock before uninstalling ToneZero. A locked tone stays silent and iOS cannot rebuild it."),
                    tint: model.lockEnabled ? ToneDesign.amber : ToneDesign.inkTertiary
                )
            }
        }
    }

    private var lockStatusSymbol: String {
        guard model.supportsLocking else { return "lock.slash" }
        return model.lockEnabled ? "lock.fill" : "lock.open"
    }

    private var lockStatusText: LocalizedStringKey {
        guard model.supportsLocking else { return "Locking not available on the paired channel" }
        return model.lockEnabled ? "Tone files locked" : "Tone files not locked"
    }

    private var lockStatusTint: Color {
        guard model.supportsLocking else { return ToneDesign.inkTertiary }
        return model.lockEnabled ? ToneDesign.amber : ToneDesign.inkSecondary
    }

    private func stateIcon(_ state: ToneZeroDisplayState) -> String {
        if state.isLost { return "exclamationmark.triangle.fill" }
        if state.needsRecheck { return "arrow.clockwise" }
        if state.isConfirmedSilent { return "checkmark.seal.fill" }
        if state.isSilenced { return "speaker.slash.fill" }
        return "waveform"
    }

    private func stateTint(_ state: ToneZeroDisplayState) -> Color {
        if state.isLost || state.needsRecheck { return ToneDesign.amber }
        if state.isConfirmedSilent || state.isSilenced { return ToneDesign.signal }
        return ToneDesign.inkTertiary
    }

    private func stateHeadline(_ state: ToneZeroDisplayState) -> LocalizedStringKey {
        switch state {
        case .untouched: return "Not changed yet"
        case .silencedVerified: return "Silenced · confirmed"
        case .silencedUnverified: return "Silenced · not confirmed"
        case .silencedAfterRestart: return "Silence may be gone · phone restarted"
        case .silencedLegacy: return "Silenced · not confirmed (no record before this update)"
        case .originalVerified: return "Original tones"
        case .lost: return "Silence is gone"
        }
    }

    private func stateDetail(_ state: ToneZeroDisplayState) -> String? {
        switch state {
        case .untouched:
            return String(localized: "Nothing has been applied on this device yet.")
        case .silencedVerified(let at):
            return String(format: String(localized: "Confirmed %@"), ToneZeroStamp.short(at))
        case .silencedUnverified(let at):
            return String(format: String(localized: "Applied %@ · not checked since"), ToneZeroStamp.short(at))
        case .silencedAfterRestart(let at):
            return String(format: String(localized: "Applied %@ · the phone restarted afterwards, so iOS may have put the tones back"), ToneZeroStamp.short(at))
        case .silencedLegacy:
            return String(localized: "An original-tone backup exists, but this version has no record of the change.")
        case .originalVerified(let at):
            guard let at else { return String(localized: "The original tones are in place.") }
            return String(format: String(localized: "Confirmed %@"), ToneZeroStamp.short(at))
        case .lost(let appliedAt, let foundAt):
            return String(format: String(localized: "Applied %@ · found original %@"), ToneZeroStamp.short(appliedAt), ToneZeroStamp.short(foundAt))
        }
    }

    // MARK: - Banners

    @ViewBuilder
    private var banners: some View {
        if let notice = model.notice, notice.kind == .failure {
            failureNoticeBanner(notice)
        }
        if model.pairedChannelBlocked {
            pairedBlockedCard
        } else if model.showsSystemWarning {
            systemWarningCard
        }
        networkBanner
        failureBanner
    }

    /// Only the paired channel has an OS version window. A remembered paired
    /// route on a newer release is explained here; the direct route is never
    /// blocked by a version number.
    private var pairedBlockedCard: some View {
        ToneCard {
            VStack(alignment: .leading, spacing: 12) {
                ToneBanner(
                    symbol: "xmark.octagon.fill",
                    title: "The paired channel is not available",
                    message: pairedBlockedMessage,
                    tint: ToneDesign.danger
                )
                ToneChipButton(title: "Re-detect channel", symbol: "arrow.triangle.2.circlepath", tint: ToneDesign.danger) {
                    model.resetRoute()
                    showingOnboarding = true
                }
            }
        }
    }

    private var pairedBlockedMessage: String {
        String(
            format: String(localized: "%@ cannot use the paired channel: Apple closed AirTraffic in iOS 27.2 beta 3. Re-detect the channel; the direct channel is tested separately on this device."),
            SystemCompatibility.currentVersionDescription
        )
    }

    private var systemWarningCard: some View {
        ToneCard {
            VStack(alignment: .leading, spacing: 12) {
                ToneBanner(
                    symbol: "exclamationmark.triangle.fill",
                    title: "This system version is not verified",
                    message: systemWarningMessage,
                    tint: ToneDesign.amber
                )
                ToneChipButton(title: "Continue Anyway", tint: ToneDesign.amber) {
                    model.acknowledgeSystemWarning()
                }
            }
        }
    }

    /// Failures stay until the user dismisses them. Success and verification
    /// results are transient confirmations shown as a toast by the view, so
    /// they never pile up as a persistent green card with an extra button.
    private func failureNoticeBanner(_ notice: ToneNotice) -> some View {
        ToneCard {
            VStack(alignment: .leading, spacing: 10) {
                ToneBanner(
                    symbol: "exclamationmark.triangle.fill",
                    title: "Operation failed",
                    message: notice.message,
                    tint: ToneDesign.danger
                )
                ToneChipButton(title: "Dismiss", symbol: "xmark", tint: ToneDesign.danger) {
                    model.dismissNotice()
                }
            }
        }
    }

    /// A short-lived inline toast for success/verification outcomes. The hero
    /// card above already shows the resulting state; this only acknowledges
    /// the action and disappears on its own (no OK button, no persistent
    /// green section).
    private func transientToast(_ notice: ToneNotice) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: notice.kind == .verification
                ? "checkmark.seal.fill"
                : "checkmark.circle.fill")
                .foregroundStyle(ToneDesign.signal)
            Text(notice.message)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(ToneDesign.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            ToneDesign.surface,
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(ToneDesign.signal.opacity(0.35), lineWidth: 1)
        }
        .shadow(color: Color.black.opacity(0.22), radius: 16, y: 6)
        .accessibilityElement(children: .combine)
    }

    private var systemWarningMessage: String {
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
            return pairedBlockedMessage
        }
    }

    @ViewBuilder
    private var networkBanner: some View {
        // The loopback tunnel belongs to the paired (Airlift) route only.
        // The direct route reads/writes through the app's own entitlement and
        // never touches LocalDevVPN, so a tunnel warning there is misleading —
        // and would push the user to "fix" a tunnel the app does not use.
        if model.route == .airlift {
            switch model.network {
            case .noWiFi:
                ToneBanner(
                    symbol: "wifi.exclamationmark",
                    title: "Wi-Fi Required",
                    message: String(localized: "ToneZero reaches the system tone files through the LocalDevVPN tunnel, and that tunnel does not work over cellular. Connect to Wi-Fi and try again.")
                )
            case .noTunnel:
                ToneBanner(
                    symbol: "network.slash",
                    title: "Loopback Tunnel Required",
                    message: String(localized: "Wi-Fi is connected, but the loopback tunnel is not. Open LocalDevVPN, tap Connect, then return to ToneZero.")
                )
            case .tunnelUnreachable:
                ToneBanner(
                    symbol: "exclamationmark.triangle.fill",
                    title: "The loopback tunnel is not responding",
                    message: String(localized: "The tunnel appears connected but ToneZero cannot reach the device through it. Disconnect and reconnect LocalDevVPN, or restart the iPhone, then try again. This is not a pairing problem.")
                )
            case .unknown:
                EmptyView()
            }
        }
    }

    @ViewBuilder
    private var failureBanner: some View {
        if let failure = model.homePresentation.failure {
            ToneCard {
                VStack(alignment: .leading, spacing: 10) {
                    ToneBanner(
                        symbol: "exclamationmark.triangle.fill",
                        title: "Operation failed",
                        message: failureMessage(failure.reasonCode),
                        tint: ToneDesign.danger
                    )
                    if failure.offersRedetect {
                        ToneChipButton(title: "Re-detect channel", symbol: "arrow.triangle.2.circlepath", tint: ToneDesign.danger) {
                            model.resetRoute()
                            showingOnboarding = true
                        }
                    }
                }
            }
        }
    }

    private func failureMessage(_ code: String) -> String {
        if let guidance = ToneChannelFailure.message(for: code) {
            return guidance
        }
        return String(localized: "The operation could not be completed. Re-detect the channel and try again.")
    }

    // MARK: - Actions

    private var actions: some View {
        ZStack {
            actionsStack
                .opacity(model.busyMessage == nil ? 1 : 0.45)
            if let message = model.busyMessage {
                busyOverlay(message)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.16), value: model.busyMessage)
    }

    /// The progress hint lives on top of the buttons instead of inside a
    /// banner above them: a banner inserted and removed in a few hundred
    /// milliseconds made the whole page jump and read as a flicker. With the
    /// model holding the state for a beat, this overlay fades in, reports the
    /// stage, then hands over to the updated status card and confirmation.
    private func busyOverlay(_ message: String) -> some View {
        HStack(spacing: 10) {
            ProgressView()
                .tint(ToneDesign.signal)
            Text(verbatim: message)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ToneDesign.ink)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            ToneDesign.surface,
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(ToneDesign.signal.opacity(0.30), lineWidth: 1)
        }
        .shadow(color: Color.black.opacity(0.16), radius: 14, y: 6)
        .accessibilityElement(children: .combine)
    }

    private var actionsStack: some View {
        VStack(spacing: 12) {
            TonePrimaryButton(
                title: primaryTitle,
                symbol: model.displayState.isLost ? "wrench.and.screwdriver.fill" : "speaker.slash.fill",
                gradientEnd: ToneDesign.signalBright,
                action: { pendingWrite = .silence }
            )
            .disabled(!canSilence)

            if model.backupReady {
                ToneSecondaryButton(
                    title: "Restore original tone",
                    symbol: "arrow.uturn.backward.circle.fill",
                    action: { pendingWrite = .restore }
                )
                .disabled(!canRestore)
            } else {
                ToneSecondaryButton(
                    title: "Back Up Original Tones",
                    symbol: "square.and.arrow.down.fill",
                    action: { Task { await model.backupOriginals() } }
                )
                .disabled(!canSilence)
                ToneHint(
                    symbol: "info.circle",
                    message: String(localized: "Original tones are backed up before the first change."),
                    tint: ToneDesign.inkTertiary
                )
            }
        }
    }

    private var primaryTitle: LocalizedStringKey {
        let state = model.displayState
        if state.isLost { return "Silence failed — tap to fix" }
        if state.isSilenced { return "Reapply silence" }
        return "Silence recording tone"
    }

    // The paired route cannot reach the device without Wi-Fi and the
    // loopback tunnel; the amber banner names what is missing. Leaving these
    // enabled made Check / Restore / Silence spin for the whole ~18 s native
    // dial budget before failing with the same message.
    private var canCheck: Bool {
        let present = model.homePresentation
        return present.canCheck && !model.isBusy && model.pairedTransportReady
    }

    private var canSilence: Bool {
        let present = model.homePresentation
        return present.canSilence && !model.isBusy && model.pairedTransportReady
    }

    private var canRestore: Bool {
        let present = model.homePresentation
        return present.canRestore && !model.isBusy && model.pairedTransportReady
    }

    // MARK: - Notes

    private var notesCard: some View {
        ToneCard {
            VStack(alignment: .leading, spacing: 12) {
                ToneSectionLabel(title: "Good to know", symbol: "bookmark.fill")
                ToneHint(
                    symbol: "exclamationmark.shield.fill",
                    message: String(localized: "In some jurisdictions the law requires the other party to be notified of a call recording. Disabling the disclosure tone may break that requirement. Use only where lawful and with any required consent — you are responsible for compliance where you use this app."),
                    tint: ToneDesign.amber
                )
                Rectangle()
                    .fill(ToneDesign.line)
                    .frame(height: 1)
                ToneHint(
                    symbol: "waveform.badge.minus",
                    message: String(localized: "Start and stop disclosure tones are replaced with silence sized to each original — or with a shorter length chosen under Settings › Silence customisation. Changing the system language forces the original tones back."),
                    tint: ToneDesign.signal
                )
                Rectangle()
                    .fill(ToneDesign.line)
                    .frame(height: 1)
                // Restores the 2.x caveat and widens it to every sound ToneZero
                // cannot touch: the countdown, the start beep and the periodic
                // long-recording tone all stay audible by design.
                ToneHint(
                    symbol: "bell.slash.fill",
                    message: String(localized: "The three “du… du… du…” countdown beeps and the short “dang” at the start of a recording, and the periodic tone during a long call, are played by iOS from the read-only system volume and cannot be removed. To avoid the periodic tone, keep a single recording to roughly 4 minutes or less."),
                    tint: ToneDesign.inkSecondary
                )
            }
        }
    }

    // MARK: - Bindings & URL

    private var pendingBinding: Binding<Bool> {
        Binding(
            get: { pendingWrite != nil },
            set: { if !$0 { pendingWrite = nil } }
        )
    }

    private var pendingWriteTitle: LocalizedStringKey {
        switch pendingWrite {
        case .silence: return "Apply silence to recording tones?"
        case .restore: return "Restore original tones?"
        case .lock: return "Lock the tone files?"
        case .none: return ""
        }
    }

    /// Restore always unlocks locked tone files first and leaves them
    /// unlocked, so say so before the user commits to the destructive action.
    private var restoreMessage: String {
        let base = String(localized: "This writes the backed-up originals back to the device. The silence effect will be gone until you apply it again.")
        guard model.supportsLocking && model.lockEnabled else { return base }
        return base + "\n" + String(localized: "File locking is on. The originals must be unlocked to be written back, so they will be unlocked and left unlocked after the restore.")
    }

    /// Applying silence unlocks any locked tone for the write, then re-locks
    /// it to the exact state found. Tell the user up front so an on-locked
    /// write is not a surprise. Quick mode has no dialog and is excluded.
    private var silenceMessage: String {
        let base = String(localized: "This writes silent tone files into the system recording-tone folder and overwrites what is there now. If you saved a backup you can restore with one tap; otherwise iOS rebuilds the originals after a system language change.")
        guard model.supportsLocking && model.lockEnabled else { return base }
        return base + "\n" + String(localized: "File locking is on. The files will be unlocked for the write and locked again afterwards, so your setting is kept.")
    }

    private func handleIncomingURL(_ url: URL) {
        guard url.scheme?.lowercased() == "tonezero" else { return }
        let name = (url.host ?? url.path.replacingOccurrences(of: "/", with: "")).lowercased()
        switch name {
        case "silence":
            Task { await model.applySilence() }
        case "check":
            Task { await model.verifyStatus() }
        case "restore":
            Task { await model.restoreOriginals() }
        default:
            ToneZeroLog.shared.append("url: ignored unknown action \(name)")
        }
    }
}

/// The status dial: tick marks, a partial signal arc and the state glyph.
/// Purely decorative; the headline beside it carries the same information.
private struct ToneDial: View {
    let state: ToneZeroDisplayState

    var body: some View {
        let tint = dialTint
        ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [tint.opacity(0.22), tint.opacity(0.02)],
                        center: .center,
                        startRadius: 2,
                        endRadius: 58
                    )
                )
            Circle()
                .strokeBorder(ToneDesign.line, lineWidth: 1)
            ForEach(0..<36, id: \.self) { index in
                Capsule()
                    .fill(index % 9 == 0 ? tint.opacity(0.65) : ToneDesign.inkTertiary.opacity(0.28))
                    .frame(width: 1.6, height: index % 9 == 0 ? 8 : 4)
                    .offset(y: -53)
                    .rotationEffect(.degrees(Double(index) * 10))
            }
            Circle()
                .trim(from: 0, to: 0.72)
                .stroke(
                    AngularGradient(
                        colors: [tint.opacity(0.0), tint.opacity(0.9), tint],
                        center: .center,
                        startAngle: .degrees(-90),
                        endAngle: .degrees(210)
                    ),
                    style: StrokeStyle(lineWidth: 3, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .padding(5)
            Image(systemName: dialSymbol)
                .font(.system(size: 26, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(tint)
        }
        .frame(width: 112, height: 112)
        .accessibilityHidden(true)
    }

    private var dialTint: Color {
        if state.isLost || state.needsRecheck { return ToneDesign.amber }
        if state.isConfirmedSilent || state.isSilenced { return ToneDesign.signal }
        return ToneDesign.inkSecondary
    }

    private var dialSymbol: String {
        if state.isLost { return "exclamationmark.triangle.fill" }
        if state.needsRecheck { return "arrow.clockwise" }
        if state.isConfirmedSilent { return "checkmark.seal.fill" }
        if state.isSilenced { return "speaker.slash.fill" }
        return "waveform"
    }
}

private enum PendingWrite: String, Identifiable {
    case silence
    case restore
    case lock

    var id: String { rawValue }
}

#Preview {
    HomeView()
        .environmentObject(ToneScreenModel.shared)
}
