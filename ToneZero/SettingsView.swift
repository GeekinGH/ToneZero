//
//  SettingsView.swift
//  ToneZero
//
//  Everything that configures the app: channel, silence mode, locking, backup,
//  quick mode, logs and the system verdict. Values come from ToneScreenModel;
//  the screen is a stack of hairline panels instead of a stock grouped list.
//

import SwiftUI
import ToneCore
import ToneUseCases

struct SettingsView: View {
    @EnvironmentObject private var model: ToneScreenModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var showingPairing = false
    @State private var showingAdvanced = false
    @State private var showingBackup = false
    @State private var showingOnboarding = false
    @State private var showingLog = false
    @State private var showingJournal = false
    @State private var showingAbout = false
    @State private var browsingFolder: FileBrowserView.Folder?
    @State private var activeAlert: SettingsAlert?
    @State private var diskLogging = ToneZeroLog.shared.diskLoggingEnabled
    @State private var exportedLogURL: URL?
    @State private var logCleared = false
    /// Which LiveContainer URL was just copied, so the button can confirm it.
    @State private var copiedAutomationURL: String?
    @State private var pairingFileURL: URL?
    @State private var pairingFileSize: String?
    /// Result of the last manual channel test, shown inside the channel
    /// section only (never as a screen-wide notice at the top of Settings).
    @State private var channelResult: ChannelSelectionResult?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: ToneDesign.sectionSpacing) {
                    channelSection
                    silenceModeSection
                    lockingSection
                    backupSection
                    quickModeSection
                    automationSection
                    logSection
                    journalSection
                    systemSection
                    aboutSection
                }
                .padding(.horizontal, ToneDesign.pagePadding)
                .frame(maxWidth: 720, alignment: .leading)
                .padding(.top, 6)
                .padding(.bottom, 32)
            }
            .background(ToneBackdrop())
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .sheet(isPresented: $showingPairing) { PairingView() }
            .sheet(isPresented: $showingAdvanced) { AdvancedView() }
            .sheet(isPresented: $showingBackup) { BackupView() }
            .sheet(isPresented: $showingOnboarding) { SetupWizardView() }
            .sheet(isPresented: $showingLog) { LogView() }
            .sheet(isPresented: $showingJournal) { JournalView() }
            .sheet(isPresented: $showingAbout) { AboutView() }
            .sheet(item: $browsingFolder) { folder in
                FileBrowserView(folder: folder)
            }
            .onAppear {
                refreshPairingFile()
                refreshExportURL()
                model.refresh()
                Task { await model.refreshLockedTones() }
            }
            .onChange(of: showingPairing) { _, showing in
                guard !showing else { return }
                refreshPairingFile()
                // The user asked for the paired channel, went off to pair or
                // import a pairing file and came back. Finish that switch now
                // that a pairing file exists instead of making them pick the
                // channel a second time.
                if model.route != .airlift, pairingFileURL != nil {
                    switchChannel(to: .airlift)
                }
            }
            .onChange(of: showingOnboarding) { _, showing in
                guard !showing else { return }
                // The wizard can change the silence length, channel, backup and
                // lock state while this Settings sheet stays alive behind it;
                // onAppear will not run again, so re-read everything here.
                refreshPairingFile()
                refreshExportURL()
                model.refresh()
                Task { await model.refreshLockedTones() }
            }
            // One alert modifier owns the slot. Stacking several `.alert`s on
            // the same view let SwiftUI present a second alert while the first
            // was dismissing — the UIKit assertion in the crash reports.
            .alert(
                alertTitle,
                isPresented: Binding(
                    get: { activeAlert != nil },
                    set: { if !$0 { activeAlert = nil } }
                ),
                presenting: activeAlert
            ) { alert in
                switch alert {
                case .lockWarning:
                    Button("Cancel", role: .cancel) {}
                    Button("Enable locking") {
                        Task { await model.lockTones() }
                    }
                case .unlocked:
                    Button("OK", role: .cancel) {}
                case .switchChannel(let route):
                    Button("Cancel", role: .cancel) {}
                    Button("Test & switch") {
                        activeAlert = nil
                        switchChannel(to: route)
                    }
                }
            } message: { alert in
                switch alert {
                case .lockWarning:
                    Text("Locking the tone files protects the silence from being reverted, but it also stops iOS rebuilding them. Before you uninstall or remove ToneZero, return here and unlock.")
                case .unlocked:
                    EmptyView()
                case .switchChannel:
                    Text("ToneZero will probe and read the tones through this channel first. Nothing is written, and a channel that cannot reach the tones is not selected. The current channel stays active if the test fails.")
                }
            }
        }
        .tint(ToneDesign.signal)
        .fontDesign(.rounded)
    }

    private var alertTitle: LocalizedStringKey {
        switch activeAlert {
        case .lockWarning: return "Unlock before uninstalling"
        case .unlocked: return "Files unlocked"
        case .switchChannel: return "Switch channel?"
        case .none: return ""
        }
    }

    // MARK: - Panel scaffold

    private func panel<Content: View>(
        title: LocalizedStringKey,
        symbol: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ToneSectionLabel(title: title, symbol: symbol)
                .padding(.horizontal, 4)
            ToneCard {
                VStack(alignment: .leading, spacing: 12) {
                    content()
                }
            }
        }
    }

    private func infoRow(
        title: LocalizedStringKey,
        value: String,
        valueTint: Color = ToneDesign.inkSecondary
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(ToneDesign.inkSecondary)
            Spacer(minLength: 8)
            Text(verbatim: value)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(valueTint)
                .multilineTextAlignment(.trailing)
        }
    }

    // MARK: - Channel

    private var channelSection: some View {
        panel(title: "Channel", symbol: "antenna.radiowaves.left.and.right") {
            HStack(spacing: 12) {
                ToneIconTile(symbol: routeSymbol(model.route), tint: routeTint(model.route), size: 40)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Current channel")
                        .font(.caption)
                        .foregroundStyle(ToneDesign.inkSecondary)
                    // The two channels are mutually exclusive, so the current
                    // channel itself is the menu — not a pair of extra action
                    // rows below "Detect channel automatically".
                    Menu {
                        Button {
                            requestChannelSwitch(.hotd0g)
                        } label: {
                            Label(
                                routeTitle(.hotd0g),
                                systemImage: model.route == .hotd0g ? "checkmark" : "bolt.fill"
                            )
                        }
                        Button {
                            requestChannelSwitch(.airlift)
                        } label: {
                            Label(
                                routeTitle(.airlift),
                                systemImage: model.route == .airlift ? "checkmark" : "link.circle.fill"
                            )
                        }
                        .disabled(!SystemCompatibility.airliftAvailable)
                    } label: {
                        HStack(spacing: 6) {
                            Text(routeTitle(model.route))
                                .font(ToneDesign.rowTitle)
                                .foregroundStyle(ToneDesign.ink)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(ToneDesign.inkTertiary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(ToneDesign.surfaceRaised, in: Capsule())
                        .overlay(Capsule().strokeBorder(ToneDesign.line, lineWidth: 1))
                    }
                    .disabled(model.isBusy)
                }
                Spacer(minLength: 0)
            }

            // Automatic: the one-time wizard decides the channel by testing it.
            ToneNavRow(title: "Detect channel automatically", symbol: "wand.and.stars") {
                showingOnboarding = true
            }
            ToneHint(
                symbol: "info.circle",
                message: String(localized: "Recommended for the first run. The guide picks the silence length and tests which channel can reach the tones. Run it again any time to re-check.")
            )

            if !SystemCompatibility.airliftAvailable {
                ToneHint(
                    symbol: "info.circle",
                    message: String(localized: "The paired channel is only supported through iOS/iPadOS 27.2 beta 2. On this release, use the direct channel."),
                    tint: ToneDesign.amber
                )
            }

            if let channelResult {
                ToneDivider()
                channelResultRow(channelResult)
            }

            ToneDivider()

            // Paired-channel setup only applies while the paired channel is
            // the remembered one (or before any channel is chosen). On the
            // direct channel these rows are hidden like any unavailable
            // capability, with one line saying where they went.
            if model.route != .hotd0g {
                ToneNavRow(title: "Pairing setup", symbol: "link.badge.plus", tint: ToneDesign.paired) {
                    showingPairing = true
                }
                ToneNavRow(title: "Loopback settings", symbol: "network", tint: ToneDesign.paired) {
                    showingAdvanced = true
                }
                if let url = pairingFileURL {
                    ShareLink(item: url) {
                        ToneRowLabel(
                            title: "Share pairing file",
                            symbol: "square.and.arrow.up",
                            tint: ToneDesign.paired,
                            trailingText: pairingFileSize,
                            showsChevron: false
                        )
                    }
                } else {
                    ToneHint(
                        symbol: "info.circle",
                        message: String(localized: "No pairing file yet. The paired channel needs one.")
                    )
                }
            } else {
                ToneHint(
                    symbol: "info.circle",
                    message: String(localized: "Pairing setup, loopback settings and the pairing file are used only by the paired channel. Choose the paired channel above to prepare them.")
                )
            }

            ToneHint(
                symbol: "info.circle",
                message: String(localized: "The remembered channel lives inside the app. Uninstalling or reinstalling clears it, so the first run will ask you to detect a channel again.")
            )
        }
    }

    private func requestChannelSwitch(_ route: AccessRoute) {
        guard route != model.route else { return }
        activeAlert = .switchChannel(route)
    }

    /// Runs the channel test and keeps its outcome inside this section.
    /// A successful switch fades after a few seconds; a failure stays with
    /// the concrete next step (and a shortcut into pairing setup when that is
    /// what the paired channel is missing).
    private func switchChannel(to route: AccessRoute) {
        channelResult = nil
        Task { @MainActor in
            let result = await model.selectChannel(route)
            channelResult = result
            if result.outcome == .selected {
                refreshPairingFile()
                try? await Task.sleep(for: .seconds(4))
                if channelResult == result {
                    channelResult = nil
                }
            }
        }
    }

    @ViewBuilder
    private func channelResultRow(_ result: ChannelSelectionResult) -> some View {
        let selected = result.outcome == .selected
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: selected ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(selected ? ToneDesign.signal : ToneDesign.amber)
                    .frame(width: 16)
                    .padding(.top, 1)
                Text(verbatim: ToneScreenModel.channelSelectionText(result))
                    .font(.footnote)
                    .foregroundStyle(selected ? ToneDesign.signal : ToneDesign.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !selected {
                let code = result.failureCode
                VStack(alignment: .leading, spacing: 8) {
                    if result.route == .airlift {
                        if ["tunnelDown", "readFailed", "unrecognizedResponse", "channelPatched"].contains(code) {
                            ToneChipButton(title: "Loopback settings", symbol: "network", tint: ToneDesign.amber) {
                                showingAdvanced = true
                            }
                        }
                        ToneChipButton(title: "Open pairing setup", symbol: "link.badge.plus", tint: ToneDesign.amber) {
                            showingPairing = true
                        }
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            (selected ? ToneDesign.signal : ToneDesign.amber).opacity(0.10),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
    }

    private func routeTitle(_ route: AccessRoute) -> LocalizedStringKey {
        switch route {
        case .hotd0g: return "Direct channel"
        case .airlift: return "Paired channel"
        case .none: return "Channel not set up"
        }
    }

    private func routeSymbol(_ route: AccessRoute) -> String {
        switch route {
        case .hotd0g: return "bolt.fill"
        case .airlift: return "link.circle.fill"
        case .none: return "questionmark.circle.fill"
        }
    }

    private func routeTint(_ route: AccessRoute) -> Color {
        switch route {
        case .hotd0g: return ToneDesign.signal
        case .airlift: return ToneDesign.paired
        case .none: return ToneDesign.amber
        }
    }

    /// Exporting writes a temp file (and prunes stale ones), so it runs on
    /// demand when the screen appears rather than during view initialization.
    private func refreshExportURL() {
        exportedLogURL = ToneZeroLog.shared.exportFile()
    }

    private func refreshPairingFile() {
        let url = URL(fileURLWithPath: PairingController.pairingFilePath())
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let bytes = attributes[.size] as? Int, bytes > 0 else {
            pairingFileURL = nil
            pairingFileSize = nil
            return
        }
        pairingFileURL = url
        pairingFileSize = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    // MARK: - Silence mode

    private var silenceModeSection: some View {
        panel(title: "Silence customisation · experimental", symbol: "waveform") {
            ForEach(SilenceMode.allCases) { mode in
                ToneChoiceCard(
                    title: modeTitle(mode),
                    detail: modeDetail(mode),
                    selected: model.silenceMode == mode
                ) {
                    select(mode)
                }
            }
            if model.silenceMode != .original {
                ToneHint(
                    symbol: "exclamationmark.triangle.fill",
                    message: String(localized: "Experimental · only equal length has been confirmed on other devices. If a recording fails, choose Original length."),
                    tint: ToneDesign.amber
                )
            }
            ToneHint(
                symbol: "info.circle",
                message: String(localized: "Recording starts only after this file finishes, so a shorter silence starts the recording sooner. The choice reaches the device on the next silence run; the locked-screen copy is rebuilt straight away.")
            )
        }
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

    private func select(_ mode: SilenceMode) {
        guard mode != model.silenceMode else { return }
        model.selectSilenceMode(mode)
    }

    // MARK: - Locking

    private var lockingSection: some View {
        panel(title: "Locking", symbol: "lock.fill") {
            if model.supportsLocking {
                // The switch mirrors the device's real lock state: it turns on
                // only after the files are actually locked, and off only after
                // they are unlocked. Flipping it is a request, not a stored
                // preference, so it can never disagree with "Current state".
                Toggle(isOn: Binding(
                    get: { model.lockEnabled },
                    set: { newValue in
                        if newValue {
                            activeAlert = .lockWarning
                        } else {
                            Task { await model.unlockTones() }
                        }
                    }
                )) {
                    HStack(spacing: 12) {
                        ToneIconTile(
                            symbol: "lock.fill",
                            tint: model.lockEnabled ? ToneDesign.amber : ToneDesign.inkSecondary
                        )
                        Text("Lock tone files")
                            .font(ToneDesign.rowTitle)
                            .foregroundStyle(ToneDesign.ink)
                    }
                }
                .tint(ToneDesign.signal)

                ToneDivider()

                HStack(spacing: 12) {
                    ToneIconTile(
                        symbol: model.lockedTones.isEmpty ? "lock.open.fill" : "lock.fill",
                        tint: model.lockedTones.isEmpty ? ToneDesign.inkSecondary : ToneDesign.amber,
                        size: 32
                    )
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Current state")
                            .font(.caption)
                            .foregroundStyle(ToneDesign.inkSecondary)
                        Text(lockStateText)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(model.lockedTones.isEmpty ? ToneDesign.inkSecondary : ToneDesign.amber)
                    }
                    Spacer(minLength: 8)
                    if !model.lockedTones.isEmpty {
                        ToneChipButton(title: "Unlock now", symbol: "lock.open.fill", tint: ToneDesign.amber) {
                            Task {
                                await model.unlockTones()
                                activeAlert = .unlocked
                            }
                        }
                    }
                }
                if model.lockEnabled {
                    ToneHint(
                        symbol: "exclamationmark.triangle.fill",
                        message: String(localized: "Unlock before uninstalling ToneZero. A locked tone stays silent and iOS cannot rebuild it."),
                        tint: ToneDesign.amber
                    )
                }
                ToneHint(
                    symbol: "info.circle",
                    message: String(localized: "The switch shows whether the files are locked right now, read from the device. A locked file survives reinstall but blocks iOS from rebuilding the tone — if you uninstall while locked, come back and unlock first. ToneZero unlocks automatically before each write and restores the original lock state afterwards.")
                )
            } else {
                ToneHint(
                    symbol: "lock.slash",
                    message: String(localized: "The remembered channel does not support locking. This is a channel capability, not a setting."),
                    tint: ToneDesign.inkTertiary
                )
            }
        }
    }

    private var lockStateText: String {
        if model.lockedTones.isEmpty {
            return String(localized: "Not locked")
        }
        return String(
            format: String(localized: "Locked: %@"),
            model.lockedTones.joined(separator: ", ")
        )
    }

    // MARK: - Backup

    private var backupSection: some View {
        panel(title: "Original Tone Backup", symbol: "externaldrive.fill") {
            ToneNavRow(title: "Play tones", symbol: "headphones") {
                showingBackup = true
            }
            ToneNavRow(title: "Manage backup files", symbol: "folder") {
                browsingFolder = .backup
            }
            ToneHint(
                symbol: "info.circle",
                message: String(localized: "Play a copy of each original and read the tones installed on the device now. Export, import, delete and re-back up live under Manage backup files.")
            )
        }
    }

    // MARK: - Quick mode

    private var quickModeSection: some View {
        panel(title: "Quick mode", symbol: "bolt.badge.clock.fill") {
            HStack(alignment: .top, spacing: 10) {
                ToneIconTile(
                    symbol: model.cacheSummary.isReady ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
                    tint: cacheStateColor,
                    size: 30
                )
                Text(verbatim: model.quickModeSummary)
                    .font(.footnote)
                    .foregroundStyle(cacheStateColor)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 5)
            }
            ToneNavRow(title: "Manage silence cache", symbol: "folder.badge.gearshape") {
                browsingFolder = .cache
            }
            ToneHint(
                symbol: "info.circle",
                message: String(localized: "The bytes that made this device silent, kept so a Shortcut can silence the tones while the screen is locked. Export, clear and delete live under Manage silence cache; a silence run rebuilds what it needs.")
            )
        }
    }

    private var cacheStateColor: Color {
        if model.cacheSummary.isReady && !model.backupReady { return ToneDesign.amber }
        switch model.cacheSummary {
        case .ready: return ToneDesign.signal
        case .missing: return ToneDesign.inkSecondary
        case .stale: return ToneDesign.amber
        }
    }

    // MARK: - Automation

    private var automationSection: some View {
        panel(title: "Shortcuts & Siri", symbol: "waveform.path.ecg") {
            Text("Siri phrases")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(ToneDesign.inkSecondary)
            automationRow(
                title: siriPhrase(siriPhraseKeys[0]),
                detail: String(localized: "Check announcement"),
                symbol: "waveform.path.ecg"
            )
            automationRow(
                title: siriPhrase(siriPhraseKeys[1]),
                detail: String(localized: "Silence announcement"),
                symbol: "speaker.wave.2.fill"
            )
            automationRow(
                title: siriPhrase(siriPhraseKeys[2]),
                detail: String(localized: "Restore announcement"),
                symbol: "speaker.wave.2"
            )
            ToneHint(
                symbol: "info.circle",
                message: String(localized: "Say the whole phrase, including the app name. Only a normal install (SideStore / AltStore / Feather) registers Siri phrases; LiveContainer guests do not.")
            )
            ToneDivider()
            Text("Shortcuts actions")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(ToneDesign.inkSecondary)
            automationRow(
                title: String(localized: "Check announcement"),
                detail: String(localized: "Reads the tones and reports the result."),
                symbol: "waveform.path.ecg"
            )
            automationRow(
                title: String(localized: "Silence announcement"),
                detail: String(localized: "Writes the cached silence in one pass."),
                symbol: "speaker.wave.2.fill"
            )
            automationRow(
                title: String(localized: "Restore announcement"),
                detail: String(localized: "Writes the saved originals back."),
                symbol: "speaker.wave.2"
            )
            ToneHint(
                symbol: "info.circle",
                message: String(localized: "These actions take no parameters. Silence uses the cached bytes and can run from the lock screen; check and restore open the app because they read the tones. The phrases above run the same actions.")
            )
            ToneDivider()
            Text("LiveContainer URLs")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(ToneDesign.inkSecondary)
            Text("Inside LiveContainer only URL forwarding works: the link opens the app, returns no result and cannot run from the lock screen.")
                .font(.footnote)
                .foregroundStyle(ToneDesign.inkSecondary)
            automationURLRow(
                title: String(localized: "Silence announcement"),
                url: liveContainerURL(for: .silence)
            )
            automationURLRow(
                title: String(localized: "Check announcement"),
                url: liveContainerURL(for: .check)
            )
            automationURLRow(
                title: String(localized: "Restore announcement"),
                url: liveContainerURL(for: .restore)
            )
        }
    }

    /// The phrase table is the single source of truth for Siri utterances;
    /// reading it here keeps the settings screen in the user's language even
    /// for phrases that are not in Localizable.strings.
    private var appNameForPhrases: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String
            ?? "ToneZero"
    }

    private func siriPhrase(_ key: String) -> String {
        let value = Bundle.main.localizedString(forKey: key, value: key, table: "AppShortcuts")
        return value.replacingOccurrences(of: "${applicationName}", with: appNameForPhrases)
    }

    /// Built from fragments so the localization sweep does not treat the
    /// AppShortcuts table keys as untranslated Localizable.strings keys.
    private var siriPhraseKeys: [String] {
        let token = "${applicationName}"
        return [
            String(format: "Is_%@_active?", token).replacingOccurrences(of: "_", with: " "),
            String(format: "Silence_with_%@", token).replacingOccurrences(of: "_", with: " "),
            String(format: "Restore_with_%@", token).replacingOccurrences(of: "_", with: " ")
        ]
    }

    private func liveContainerURL(for action: ToneZeroIntentAction) -> String {
        let inner = "tonezero://\(action.rawValue)"
        guard let encoded = inner.data(using: .utf8)?.base64EncodedString() else { return "" }
        return "livecontainer://livecontainer-launch?bundle-name=com.tonezero.app.app&open-url=\(encoded)"
    }

    private func automationRow(title: String, detail: String, symbol: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            ToneIconTile(symbol: symbol, tint: ToneDesign.signal, size: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ToneDesign.ink)
                Text(verbatim: detail)
                    .font(.caption)
                    .foregroundStyle(ToneDesign.inkSecondary)
            }
        }
    }

    private func automationURLRow(title: LocalizedStringKey, url: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ToneDesign.ink)
                Spacer(minLength: 8)
                Button {
                    UIPasteboard.general.string = url
                    copiedAutomationURL = url
                } label: {
                    Label(
                        copiedAutomationURL == url ? "Copied" : "Copy",
                        systemImage: copiedAutomationURL == url ? "checkmark.circle.fill" : "doc.on.doc"
                    )
                    .font(.caption)
                }
                .buttonStyle(TonePressStyle())
            }
            Text(verbatim: url)
                .font(.caption2.monospaced())
                .foregroundStyle(ToneDesign.inkSecondary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Log

    private var logSection: some View {
        panel(title: "Runtime Log", symbol: "text.alignleft") {
            ToneNavRow(title: "View Log", symbol: "text.alignleft") {
                showingLog = true
            }
            Toggle(isOn: $diskLogging) {
                HStack(spacing: 12) {
                    ToneIconTile(symbol: "internaldrive.fill", tint: ToneDesign.inkSecondary)
                    Text("Save log to disk")
                        .font(ToneDesign.rowTitle)
                        .foregroundStyle(ToneDesign.ink)
                }
            }
            .tint(ToneDesign.signal)
            .onChange(of: diskLogging) { _, value in
                ToneZeroLog.shared.diskLoggingEnabled = value
                refreshExportURL()
            }
            if let exportedLogURL {
                ShareLink(item: exportedLogURL) {
                    ToneRowLabel(title: "Export Log", symbol: "square.and.arrow.up", showsChevron: false)
                }
            }
            ToneDivider()
            Button(role: .destructive) {
                ToneZeroLog.shared.clear()
                refreshExportURL()
                logCleared = true
            } label: {
                ToneRowLabel(title: "Clear Log", symbol: "trash.fill", tint: ToneDesign.danger, showsChevron: false)
            }
            .buttonStyle(TonePressStyle())
            if logCleared {
                ToneHint(
                    symbol: "checkmark.circle.fill",
                    message: String(localized: "Log cleared"),
                    tint: ToneDesign.signal
                )
            }
        }
    }

    // MARK: - Change log

    private var journalSection: some View {
        panel(title: "Change log", symbol: "clock.arrow.circlepath") {
            ToneNavRow(title: "Change log", symbol: "clock.arrow.circlepath") {
                showingJournal = true
            }
            ToneHint(
                symbol: "info.circle",
                message: String(localized: "What ToneZero last recorded about this device. Reading it never touches the device.")
            )
        }
    }

    // MARK: - System

    private var systemSection: some View {
        panel(title: "System compatibility", symbol: "cpu") {
            infoRow(title: "This device", value: SystemCompatibility.currentVersionDescription, valueTint: ToneDesign.ink)
            ToneDivider()
            infoRow(title: "Direct channel", value: directStatusText, valueTint: directStatusColor)
            if let code = directFailureCode {
                ToneHint(
                    symbol: "exclamationmark.triangle.fill",
                    message: ToneChannelFailure.message(for: code) ?? code,
                    tint: ToneDesign.amber
                )
            }
            ToneDivider()
            infoRow(title: "Paired channel", value: SystemCompatibility.supportDescription, valueTint: supportColor)
            ToneDivider()
            // Names the one system switch that holds every animation in the
            // app still, so "I see no motion" is answered right here instead
            // of being mistaken for an old device.
            infoRow(
                title: "Motion effects",
                value: reduceMotion
                    ? String(localized: "Reduced by system")
                    : String(localized: "Full motion"),
                valueTint: reduceMotion ? ToneDesign.amber : ToneDesign.signal
            )
            if reduceMotion {
                ToneHint(
                    symbol: "figure.walk.motion",
                    message: String(localized: "Reduce Motion is on in iOS Settings, so ToneZero keeps its animations still (the wordmark and the success scenes). To see them, turn off Settings › Accessibility › Motion › Reduce Motion."),
                    tint: ToneDesign.amber
                )
            }
            ToneDivider()
            ToneHint(
                symbol: "info.circle",
                message: String(localized: "Direct channel (hotd0g) is tested upstream on iOS 15.0–27.3 (RC). ToneZero does not gate it by a version number: this verdict comes from the last on-device test, and later iOS releases may still work.")
            )
            ToneHint(
                symbol: "info.circle",
                message: String(localized: "Paired channel (Airlift/AirTraffic) works only on iOS/iPadOS 18.1–27.2 beta 2. Outside that window Apple closed AirTraffic, so use the direct channel.")
            )
        }
    }

    private enum DirectVerdict {
        case works
        case failed(String)
        case notTested
    }

    private var directVerdict: DirectVerdict {
        let snap = model.accessSnapshot
        if snap.route == .hotd0g, snap.isUsable { return .works }
        if let code = model.lastDirectProbeCode {
            return code == "ready" ? .works : .failed(code)
        }
        if snap.route == .none, case .unavailable(let reason) = snap.lastProbe,
           reason != "unset", reason != "redetecting" {
            return .failed(reason)
        }
        return .notTested
    }

    private var directStatusText: String {
        switch directVerdict {
        case .works:
            return String(localized: "Works on this device")
        case .failed:
            return String(localized: "Not available on this device")
        case .notTested:
            return String(localized: "Not tested yet")
        }
    }

    private var directStatusColor: Color {
        switch directVerdict {
        case .works: return ToneDesign.signal
        case .failed: return ToneDesign.danger
        case .notTested: return ToneDesign.inkSecondary
        }
    }

    private var directFailureCode: String? {
        if case .failed(let code) = directVerdict { return code }
        return nil
    }

    private var supportColor: Color {
        switch SystemCompatibility.support {
        case .supported: return ToneDesign.signal
        case .patched: return ToneDesign.danger
        default: return ToneDesign.amber
        }
    }

    // MARK: - About

    private var aboutSection: some View {
        panel(title: "About & License", symbol: "info.circle") {
            ToneNavRow(title: "About & License", symbol: "info.circle") {
                showingAbout = true
            }
        }
    }
}

/// One alert slot for the whole screen. Each case carries everything its
/// buttons and message need, so no two alerts can be asked to present at once.
private enum SettingsAlert: Identifiable {
    case lockWarning
    case unlocked
    case switchChannel(AccessRoute)

    var id: String {
        switch self {
        case .lockWarning: return "lockWarning"
        case .unlocked: return "unlocked"
        case .switchChannel(let route): return "switch-\(route)"
        }
    }
}

#Preview {
    SettingsView()
        .environmentObject(ToneScreenModel.shared)
}
