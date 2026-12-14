import SwiftUI
import UIKit

struct ToneZeroAboutView: View {
    @ObservedObject private var composition = AppComposition.shared
    @Environment(\.dismiss) private var dismiss
    @State private var showingAdvanced = false
    @State private var showingAirliftSetup = false
    @State private var showingBackupFiles = false
    @State private var browsingFolder: ToneZeroFileBrowserView.Folder?
    @State private var showingOnboarding = false
    @State private var showingLog = false
    /// ShareLink takes its item when the view is built, so the file has to be
    /// state that is refreshed after a clear — not a direct call inside `body`.
    /// A URL rather than the text itself: a bare string is exported under the
    /// system's generic name for plain text ("文本.txt"), which cannot tell two
    /// runs apart once it is in Files or a chat.
    @State private var exportedLogURL = ToneZeroLog.shared.exportFile()
    @State private var logCleared = false
    @State private var diskLogging = ToneZeroLog.shared.diskLoggingEnabled
    @State private var sourceCopied = false
    /// Local mirror of the selected length; SwiftUI needs a binding-free state
    /// to redraw the checkmark without re-reading defaults on every render.
    @State private var selectedMode = SilenceDuration.mode
    /// The pairing file, when it exists: the share row is built from this, and
    /// ShareLink takes its item at build time, so it has to be state.
    @State private var pairingFileURL: URL?
    @State private var pairingFileSize: String?
    /// Snapshot of the locked-screen copy. Refreshed when the sheet opens and
    /// after any change that rebuilds it, so the row never shows a state the
    /// bytes are no longer in.
    @State private var cacheSummary: SilenceCacheSummary = .missing
    /// Destructive actions here ask first. The cache is one tap from the
    /// screen's own description of it, and clearing it until the next unlocked
    /// run is the difference between a Shortcut working and refusing.
    @State private var confirmingForget = false
    /// Live lock state read back from the device. Never cached across launches.
    @State private var lockedTones: [String] = []
    @State private var showingLockWarning = false
    @State private var showingUnlockNotice = false

    /// The service owns the cache: these are its bytes, and a change made here
    /// has to reach the same state the home screen reads.
    private var service: CallRecordingToneService { .shared }

    private let repositoryURL = "https://github.com/GeekinGH/ToneZero"
    private let sourceURL = "https://raw.githubusercontent.com/GeekinGH/ToneZero/main/altstore-source.json"
    private let licenseURL = "https://github.com/GeekinGH/ToneZero/blob/main/LICENSE"
    private let referenceURL = "https://github.com/jiutinglifeng/ios-calltone-silence"
    private let automationReferenceURL = "https://github.com/YiHoooong/AirliftSilence-iOS"
    private let automationLicenseURL = "https://github.com/YiHoooong/AirliftSilence-iOS/blob/main/LICENSE"
    private let hotd0gURL = "https://github.com/lostfnm/hotd0g"
    private let facetURL = "https://github.com/huami1314/Facet"
    private let aircardURL = "https://github.com/mak5er/AirCard-iOS"

    /// GPL-3.0 §5(a) asks a modified version to state that it was modified and
    /// to give a relevant date. Only the first change needs to be a hand-written
    /// constant — it never changes. "Latest change" used to be hard-coded too,
    /// and it drifted out of date on every release, so the current build's
    /// version is read from the bundle instead: it moves by itself and tells the
    /// reader more than a date they cannot check.
    private enum Revision {
        static let firstChange = "2026-11-28"

        /// Read from the bundle, including the beta label a local test build
        /// carries in its Info.plist. That is how a beta is recognisable on the
        /// phone: no editing of this constant, and no way for a release to show
        /// a label it does not have.
        static var current: String { BuildChannel.displayVersion }
    }

    /// Green inside the verified range, red where the channel is closed, orange
    /// for anything else — the same three states the home card uses.
    private var supportColor: Color {
        switch SystemCompatibility.support {
        case .supported: return .green
        case .patched: return .red
        case .unverified, .knownUnsupported: return .orange
        }
    }

    /// One phrase for the locked-screen copy, the same words the home screen's
    /// line uses so the two never describe the same bytes differently.
    private var cacheStateText: String {
        switch cacheSummary {
        case .ready(let files, let createdAt):
            return String(
                format: String(localized: "Ready · %1$d files · cached %2$@"),
                files, ToneZeroStamp.short(createdAt)
            )
        case .missing:
            return String(localized: "Not built yet")
        case .stale(let reason):
            return String(format: String(localized: "Unusable · %@"), reason)
        }
    }

    private var cacheStateColor: Color {
        switch cacheSummary {
        case .ready: return .green
        case .missing: return .secondary
        case .stale: return .orange
        }
    }

    /// Title, subtitle and the metres each choice is worth. Returned as
    /// localized strings rather than built from a format with a number in it,
    /// so the three rows read like three choices and not like a deleted slider.
    private func title(for mode: SilenceMode) -> String {
        switch mode {
        case .original:
            return String(localized: "Original length")
        case .generated:
            return String(localized: "Generated minimum · about 0.04 s")
        case .bundled:
            return String(localized: "Bundled minimum · 0.01–0.02 s")
        }
    }

    /// The one line under each title. `original` names no number on purpose:
    /// the three lengths are whatever this device ships with — English tones
    /// run about 1.8 s, Chinese ones about 1.3 s — so a figure printed here
    /// would be wrong on another device and misleading on three tones at once.
    private func detail(for mode: SilenceMode) -> String {
        switch mode {
        case .original:
            return String(localized: "Each tone at its own original length. The only combination confirmed on other devices.")
        case .generated:
            return String(localized: "The encoder turns 0.02 s of input into two packets, so the file is about 0.04 s. Much earlier recording start, but not confirmed on other devices.")
        case .bundled:
            return String(localized: "Writes the three fixed files shipped with the app — m4a 0.01 s, each caf 0.02 s. The shortest possible; fixed bytes do not follow a format change in iOS.")
        }
    }

    /// Applies a choice and brings the locked-screen copy with it. Local work
    /// only: the copy is regenerated from the cached bytes, so no read and no
    /// tunnel are needed and a Shortcut keeps working straight away.
    private func select(_ mode: SilenceMode) {
        guard mode != selectedMode else { return }
        selectedMode = mode
        SilenceDuration.mode = mode
        cacheSummary = service.followSilenceSettings()
    }

    /// Reads the pairing file's presence and size for the share row. A missing
    /// or empty file is not offered: sharing a zero-byte plist would look like
    /// a usable backup and restore nothing.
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

    var body: some View {
        NavigationStack {
            List {
                // Ordered by what the data is, not by what changed most
                // recently: the connection and the pairing that feeds it, the
                // originals ToneZero backed up, the guided setup, then the
                // experimental silence control, then diagnostics and legal
                // text. Silence sits in the middle rather than on top on
                // purpose — it is a test-grade optimisation, not the reason
                // anyone opens Settings — and the one consequence of moving it
                // (the copy a locked-screen run writes) sits right below it.
                Section {
                    Button {
                        showingAirliftSetup = true
                    } label: {
                        Label("Airlift Setup", systemImage: "link.badge.plus")
                    }
                    Button {
                        showingAdvanced = true
                    } label: {
                        Label("Loopback Settings", systemImage: "network")
                    }
                    // The pairing file is shared right here rather than inside
                    // the setup sheet: it is the one record whose loss means
                    // pairing again, and a toolbar icon on a sheet was too easy
                    // to miss. A row with its size reads as data, not a command.
                    if let pairingFileURL {
                        ShareLink(item: pairingFileURL) {
                            HStack {
                                Label("Share pairing file", systemImage: "square.and.arrow.up")
                                Spacer(minLength: 8)
                                Text(verbatim: pairingFileSize ?? "")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Text("The pairing record Airlift uses to reach the system volume. Keep a copy outside the app: pairing again overwrites this file, and without it the tones cannot be read or changed.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("No pairing file yet. Run Airlift Setup first; the share row appears once the record exists.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Airlift")
                }

                Section {
                    Button {
                        showingBackupFiles = true
                    } label: {
                        Label("Original Tone Backup", systemImage: "externaldrive")
                    }
                    Text("Play a copy of each original, read the tones installed on the device now, or export everything as a ZIP.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button {
                        browsingFolder = .backup
                    } label: {
                        Label("Browse backup folder", systemImage: "folder")
                    }
                    Text("Open the backup folder directly inside ToneZero, without a third-party file tool.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("Original Tone Backup")
                }

                Section("Setup") {
                    Button {
                        showingOnboarding = true
                    } label: {
                        Label("Replay setup guide", systemImage: "list.number")
                    }
                    Text("Walk through pairing, backup, silencing and check again, step by step.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section {
                    // Three choices, not a slider. A slider was useful while
                    // finding out how short a phone would accept, but it made
                    // the one choice that matters ambiguous: with originals of
                    // 1.80 / 1.46 / 1.78 s, "1.79 s" reads as almost the
                    // longest while doing something different to each tone.
                    ForEach(SilenceMode.allCases) { mode in
                        Button {
                            select(mode)
                        } label: {
                            HStack(alignment: .top, spacing: 10) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(title(for: mode))
                                        .foregroundStyle(.primary)
                                    Text(detail(for: mode))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 8)
                                if selectedMode == mode {
                                    Image(systemName: "checkmark")
                                        .font(.body.weight(.semibold))
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                        }
                        // The row is the control: a plain style keeps the
                        // subtitle readable instead of tinting all of it blue.
                        .buttonStyle(.plain)
                    }
                    if selectedMode != .original {
                        Label("Experimental · only equal length has been confirmed on other devices. If a recording fails, choose Original length.", systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                } header: {
                    Text("Silence customisation · experimental")
                } footer: {
                    Text("Recording starts only after this file finishes, so a shorter silence starts the recording sooner. Original length changes nothing: each tone is regenerated at exactly its own original length — not 0.02 s longer — even though the three lengths differ. The choice reaches the device on the next silence run; the locked-screen copy below is rebuilt straight away.")
                        .font(.footnote)
                }

                Section {
                    // The same lock the home card shows, for the same reason:
                    // this is the one line that answers "will a Shortcut fired
                    // while the phone is in my pocket actually work".
                    Label {
                        Text(verbatim: cacheStateText)
                            .foregroundStyle(cacheStateColor)
                    } icon: {
                        Image(systemName: cacheSummary.isReady ? "lock.open.fill" : "lock.fill")
                    }
                    .font(.footnote)
                    Button {
                        browsingFolder = .cache
                    } label: {
                        Label("Browse silence cache folder", systemImage: "folder.badge.gearshape")
                    }
                    Button("Forget cached silence", role: .destructive) {
                        confirmingForget = true
                    }
                    .disabled(cacheSummary == .missing)
                    // An alert rather than a confirmation dialog: on a phone the
                    // dialog can present as a popover that drops its Cancel
                    // button, which left a destructive action one tap away with
                    // no way out. An alert always shows both buttons.
                    .alert(
                        "Forget the cached silence?",
                        isPresented: $confirmingForget
                    ) {
                        Button("Forget", role: .destructive) {
                            service.forgetSilenceCache()
                            cacheSummary = .missing
                        }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("A locked-screen Shortcut will have nothing to write until silence runs once with the screen unlocked. Clearing cannot be undone, but the copy is rebuilt from the tones on the device.")
                    }
                } header: {
                    Text("Quick mode")
                } footer: {
                    Text("The bytes that made this device silent, kept so a Shortcut can silence the tones while the screen is locked. It is rebuilt on the device whenever the length or the mode changes — no read and no tunnel — so quick mode keeps working; if a rebuild is not possible, the next unlocked run redoes it from the tones themselves. It sits in Application Support rather than in the backup folder: it is derived data, not a copy of the originals.")
                        .font(.footnote)
                }

                Section("Runtime Log") {
                    Button {
                        showingLog = true
                    } label: {
                        Label("View Log", systemImage: "text.alignleft")
                    }
                    Text("Read the log on the phone — no export, no other app. Each entry is a line; the newest one is at the bottom.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Toggle("Save log to disk", isOn: $diskLogging)
                        .onChange(of: diskLogging) { _, value in
                            ToneZeroLog.shared.diskLoggingEnabled = value
                            exportedLogURL = ToneZeroLog.shared.exportFile()
                        }
                    Text("Off by default: recent events stay in memory so you can still export them, but nothing is written to disk. A failed operation automatically saves the recent events for troubleshooting.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if let exportedLogURL {
                        ShareLink(item: exportedLogURL) {
                            Label("Export Log", systemImage: "square.and.arrow.up")
                        }
                    }
                    Button("Clear Log", role: .destructive) {
                        ToneZeroLog.shared.clear()
                        exportedLogURL = ToneZeroLog.shared.exportFile()
                        logCleared = true
                    }
                    .font(.footnote)
                    if logCleared {
                        Label("Log cleared", systemImage: "checkmark.circle.fill")
                            .font(.footnote)
                            .foregroundStyle(.green)
                    }
                }

                Section("System compatibility") {
                    LabeledContent("This device", value: SystemCompatibility.currentVersionDescription)
                    LabeledContent("Status") {
                        Text(SystemCompatibility.supportDescription)
                            .foregroundStyle(supportColor)
                    }
                    LabeledContent("Verified range", value: SystemCompatibility.supportedRangeDescription)
                    Text(
                        SystemCompatibility.blocksOperations
                            ? "Apple fixed the AirTraffic file channel in iOS 27.2. ToneZero will not touch the tone files on this release, because a read cannot be undone here."
                            : "An unverified version can still be tried from the home screen — the actual file read is the final test."
                    )
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    Text("Siri phrases and Shortcuts are unavailable inside LiveContainer: a guest app never registers with iOS. Install with SideStore or AltStore to use them.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .font(.footnote)

                Section("Locking") {
                    if composition.supportsLocking {
                        Toggle("Lock tone files", isOn: Binding(
                            get: { composition.lockEnabled },
                            set: { newValue in
                                if newValue {
                                    showingLockWarning = true
                                } else {
                                    composition.lockEnabled = false
                                    Task { await composition.unlockTones() }
                                }
                            }
                        ))
                        // The button stays tappable when files are locked:
                        // the use case unlocks before writing.
                        LabeledContent("Current state") {
                            Text(lockStateText)
                                .font(.footnote)
                                .foregroundStyle(lockedTones.isEmpty ? Color.secondary : Color.orange)
                        }
                        if !lockedTones.isEmpty {
                            Button {
                                Task {
                                    await composition.unlockTones()
                                    await refreshLockedTones()
                                    showingUnlockNotice = true
                                }
                            } label: {
                                Label("Unlock now", systemImage: "lock.open")
                            }
                            .tint(.orange)
                        }
                        Text("Locking is off by default. A locked file survives reinstall but blocks iOS from rebuilding the tone — if you uninstall while locked, come back and unlock first. ToneZero unlocks automatically before each write.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("The remembered channel does not support locking. This is a channel capability, not a setting — the paired channel has no file locks.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .alert("Unlock before uninstalling", isPresented: $showingLockWarning) {
                    Button("Cancel", role: .cancel) {}
                    Button("Enable locking") {
                        composition.lockEnabled = true
                        Task { await composition.lockTones() }
                    }
                } message: {
                    Text("Locking the tone files protects the silence from being reverted, but it also stops iOS rebuilding them. Before you uninstall or remove ToneZero, return here and unlock — otherwise the tones stay locked until a system language change.")
                }
                .alert("Files unlocked", isPresented: $showingUnlockNotice) {
                    Button("OK", role: .cancel) {}
                }
                .task { await refreshLockedTones() }

                // A shared IPA carries no README, so the attribution and the
                // two addresses have to live inside the app itself. Split into
                // four sections because one VStack of eight paragraphs and four
                // links read as a wall: version, then licence, then who is
                // credited, then where updates come from.
                Section("About & License") {
                    LabeledContent("Version", value: Revision.current)
                    // A test build says so here rather than only in the log, so
                    // what is installed on the phone is never in doubt.
                    if let beta = BuildChannel.betaLabel {
                        Label(
                            String(format: String(localized: "Local test build (%@) — not a published release. Behaviour may still change before it ships."), beta),
                            systemImage: "hammer.fill"
                        )
                        .font(.footnote)
                        .foregroundStyle(.orange)
                    }
                    // The dates are arguments, never part of the key. A key that
                    // changes with every release stops matching the translation
                    // and SwiftUI falls back to showing the English literal —
                    // which is exactly how v2.0.6 shipped an untranslated
                    // licence notice.
                    Text(String(
                        format: String(localized: "ToneZero is free software released under GPL-3.0. It incorporates the hotd0g disclosure-tone access shim (by way of Facet) and the AirCard / Airlift tunnel client; see Credits. © 2026 ToneZero contributors. First ToneZero change %@; this build is version %@."),
                        Revision.firstChange,
                        Revision.current
                    ))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                }

                Section("License") {
                    Text("This program comes with ABSOLUTELY NO WARRANTY. It is free software distributed under the GNU General Public License v3.0, and you may redistribute it under the same licence.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if let url = URL(string: licenseURL) {
                        Link("Read the GPL-3.0 licence", destination: url)
                            .font(.footnote)
                    }
                }

                Section("Credits") {
                    creditRow(
                        "The disclosure-tone access shim is Facet's implementation of hotd0g, both GPL-3.0. The full source and licence notices ship with the app.",
                        links: [
                            ("hotd0g reference", hotd0gURL),
                            ("Facet reference", facetURL),
                        ]
                    )
                    creditRow(
                        "The Airlift tunnel client is built from AirCard-iOS (MIT) through additive patches.",
                        links: [("AirCard-iOS reference", aircardURL)]
                    )
                    creditRow(
                        "Dynamic, on-device silence generation draws on the approach from ios-calltone-silence: it reads this device's original tone and makes a matching silent one.",
                        links: [("ios-calltone-silence reference", referenceURL)]
                    )
                    creditRow(
                        "AppIntents, the tonezero URL scheme and the pairing-code notification are adapted from AirliftSilence-iOS (MIT).",
                        links: [
                            ("AirliftSilence-iOS reference", automationReferenceURL),
                            ("AirliftSilence-iOS MIT license", automationLicenseURL),
                        ]
                    )
                }

                Section("Repository & Updates") {
                    if let url = URL(string: repositoryURL) {
                        Link(destination: url) {
                            Label("GitHub repository", systemImage: "chevron.left.forwardslash.chevron.right")
                        }
                        Text("Source code and releases. If you received this IPA from someone else, this is where updates come from.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("AltStore / SideStore source")
                        Text(sourceURL)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                            .foregroundStyle(.secondary)
                        Button {
                            UIPasteboard.general.string = sourceURL
                            sourceCopied = true
                        } label: {
                            Label(sourceCopied ? "Source URL copied" : "Copy source URL",
                                  systemImage: sourceCopied ? "checkmark.circle.fill" : "doc.on.doc")
                        }
                        .buttonStyle(.bordered)
                        .font(.footnote)
                        Text("Paste this URL into your sideloading app to add the source. If the source cannot be added in your region, download the IPA from Releases on the repository page instead.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .onAppear {
                exportedLogURL = ToneZeroLog.shared.exportFile()
                selectedMode = SilenceDuration.mode
                refreshPairingFile()
                // Opening Settings is also the moment to bring the cached copy
                // in line: the choice may have changed in a previous visit, and
                // a rebuild here means the row below is truthful and a Shortcut
                // works before the user tries one.
                cacheSummary = service.followSilenceSettings()
            }
            // A sheet does not make the parent reappear, so the share row would
            // keep saying "no pairing file yet" after a successful pairing.
            .onChange(of: showingAirliftSetup) { _, showing in
                if !showing { refreshPairingFile() }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
            .sheet(isPresented: $showingAdvanced) {
                ToneZeroAdvancedSettingsView()
            }
            .sheet(isPresented: $showingAirliftSetup) {
                ToneZeroAirliftSetupView()
            }
            .sheet(isPresented: $showingBackupFiles) {
                ToneZeroBackupView()
            }
            .sheet(item: $browsingFolder) { folder in
                ToneZeroFileBrowserView(folder: folder)
            }
            .sheet(isPresented: $showingOnboarding) {
                ToneZeroOnboardingView()
            }
            .sheet(isPresented: $showingLog) {
                ToneZeroLogView()
            }
        }
    }

    /// One credit: a bulleted sentence, then the link(s) that back it up.
    ///
    /// The links used to sit in the same flow as the prose, so eight paragraphs
    /// and four links ran together with nothing marking where one point ended.
    private var lockStateText: String {
        if lockedTones.isEmpty {
            return String(localized: "Not locked")
        }
        return String(
            format: String(localized: "Locked: %@"),
            lockedTones.joined(separator: ", ")
        )
    }

    private func refreshLockedTones() async {
        let paths = await composition.lockedPaths()
        await MainActor.run {
            lockedTones = paths
            // Locked files with locking switched off is a leftover state (an
            // earlier session locked them, or an update reset the toggle).
            // Surface it on launch rather than leaving a trap before uninstall.
            if !paths.isEmpty && !composition.lockEnabled {
                showingUnlockNotice = true
            }
        }
    }

    private func creditRow(
        _ text: LocalizedStringKey,
        links: [(title: LocalizedStringKey, url: String)]
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: "•")
                    .foregroundStyle(.tertiary)
                Text(text)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(links.enumerated()), id: \.offset) { _, link in
                if let url = URL(string: link.url) {
                    Link(link.title, destination: url)
                        .font(.footnote)
                        .padding(.leading, 16)
                }
            }
        }
    }
}

#Preview {
    ToneZeroAboutView()
}
