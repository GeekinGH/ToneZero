import SwiftUI
import UIKit

/// Lists the original-tone backup: the three files ToneZero copies off the
/// device before it replaces them.
///
/// The copy lives in the app sandbox, so deleting or reinstalling ToneZero
/// destroys it; losing it only means restoring the originals takes a system
/// language change instead of one tap. This screen exists so the backup can be
/// taken out first — played, read back, or exported as a ZIP (which also
/// carries the pairing file, so one archive can restore everything).
///
/// The pairing file itself is listed in the Airlift section of Settings, next
/// to the pairing that uses it, and the silence cache sits in the silence
/// section: all three are different kinds of data and reading them in one list
/// made them look interchangeable.
struct ToneZeroBackupView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var player = TonePreviewPlayer.shared

    @State private var entries: [BackupEntry] = []
    @State private var shareItems: [Any] = []
    @State private var showingShare = false
    @State private var notice: String?
    @State private var errorTitle = "Operation Failed"
    @State private var errorText: String?

    /// Tones read off the device on request. Empty until the user asks: the
    /// read moves each file out of place and back, so it never runs on appear.
    @State private var systemSamples: [SystemSample] = []
    @State private var isReadingSystem = false
    @State private var systemError: String?

    /// A backup file plus what it sounds like. Measuring here costs one decode
    /// per file and lets the row say "1.25 s · −12.3 dB" instead of only a size.
    private struct BackupEntry: Identifiable {
        let file: StoredFile
        let loudness: ToneLoudness?

        var id: String { file.displayName }
    }

    /// A tone read from the device, with its measurement.
    private struct SystemSample: Identifiable {
        let sample: CallRecordingToneService.ToneSample
        let loudness: ToneLoudness?

        var id: String { sample.name }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(entries) { entry in
                        backupRow(entry)
                    }
                    if entries.isEmpty {
                        Text("No original tone backup found on this device.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Original Tone Backup")
                } footer: {
                    Text("Three files: the start tone, the optional start tone and the stop tone. Tap a row to play the copy. This screen only reads.")
                        .font(.footnote)
                }

                Section {
                    ForEach(systemSamples) { item in
                        systemRow(item)
                    }
                    Button {
                        readSystemTones()
                    } label: {
                        Label {
                            Text(isReadingSystem ? "Reading…" : "Read system tones")
                        } icon: {
                            if isReadingSystem {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "waveform.badge.plus")
                            }
                        }
                    }
                    .disabled(isReadingSystem)
                    if let systemError {
                        Text(systemError)
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                    if let error = player.errorMessage {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                } header: {
                    Text("System Tones Now")
                } footer: {
                    Text("Reads the three files installed on this iPhone through the tunnel and plays the copy — no call needed. It needs Wi-Fi, LocalDevVPN and a pairing file, and takes a few seconds.")
                        .font(.footnote)
                }

                Section {
                    // The path comes from the live container, so it is right
                    // for a system install and for a LiveContainer guest
                    // alike — one line instead of describing both layouts.
                    VStack(alignment: .leading, spacing: 6) {
                        Text(verbatim: CallRecordingToneService.backupDirectoryURL.path)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                        Button {
                            UIPasteboard.general.string = CallRecordingToneService.backupDirectoryURL.path
                            notice = String(localized: "Path copied")
                        } label: {
                            Label("Copy path", systemImage: "doc.on.doc")
                                .font(.footnote)
                        }
                        .buttonStyle(.borderless)
                    }

                    Button {
                        exportArchive()
                    } label: {
                        Label("Export backup as ZIP", systemImage: "square.and.arrow.up")
                    }
                    .disabled(entries.isEmpty)

                    if let notice {
                        Label(notice, systemImage: "checkmark.circle.fill")
                            .font(.footnote)
                            .foregroundStyle(.green)
                    }
                } header: {
                    Text("Backup Folder")
                } footer: {
                    // The folder is browsable in the Files app — the bundle
                    // declares UIFileSharingEnabled and
                    // LSSupportsOpeningDocumentsInPlace — but the layer it
                    // appears under differs per install method. Printing the
                    // live path settles that in one line.
                    Text("Written by ToneZero itself. Uninstalling or reinstalling deletes it with the app, so export a ZIP to keep a copy elsewhere.")
                        .font(.footnote)
                }

                // The pairing file is not listed here: it belongs with the
                // pairing that uses it, in Settings › Airlift. The ZIP still
                // carries a copy, so one archive restores everything.

                // No Refresh button: the list reloads every time the sheet
                // opens, and nothing inside this screen can change what it
                // lists — export and share do not touch the files. A button
                // whose only possible outcome is "nothing happened" reads as
                // broken, which is exactly how it was reported.
            }
            .navigationTitle("Original Tone Backup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear(perform: reload)
            .onDisappear { player.stop() }
            .sheet(isPresented: $showingShare) {
                ActivitySheet(items: shareItems)
            }
            .alert(
                Text(errorTitle),
                isPresented: Binding(
                    get: { errorText != nil },
                    set: { if !$0 { errorText = nil } }
                )
            ) {
                Button("OK") { errorText = nil }
            } message: {
                Text(errorText ?? "")
            }
        }
    }

    /// Plain row for files that have no play control, such as the pairing file.
    /// A backup row is also the play control: tapping it plays the copy, so the
    /// user can hear whether the original was English or Chinese, or whether the
    /// stored copy is already silent.
    private func backupRow(_ entry: BackupEntry) -> some View {
        let id = "backup-\(entry.id)"
        let playing = player.playingID == id
        return Button {
            guard entry.file.exists else { return }
            player.toggle(id: id, fileURL: entry.file.url)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: playing ? "stop.circle.fill" : "play.circle.fill")
                    .font(.title3)
                    .foregroundStyle(entry.file.exists ? Color.accentColor : Color.secondary)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: entry.file.displayName)
                        .font(.subheadline.monospaced())
                        .foregroundStyle(.primary)
                    HStack(spacing: 5) {
                        Text(verbatim: entry.file.sizeText)
                        if let loudness = entry.loudness {
                            Text(verbatim: "·")
                            Text(verbatim: loudness.durationLabel)
                            Text(verbatim: "·")
                            Text(verbatim: loudness.isSilent
                                 ? String(localized: "silent")
                                 : loudness.peakLabel)
                        }
                        if let date = entry.file.modified {
                            Text(verbatim: "·")
                            Text(verbatim: Self.dateFormatter.string(from: date))
                        }
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
        }
        .buttonStyle(.plain)
        .disabled(!entry.file.exists)
    }

    private func systemRow(_ item: SystemSample) -> some View {
        let id = "system-\(item.id)"
        let playing = player.playingID == id
        let playable = item.sample.data != nil
        return Button {
            guard let data = item.sample.data else { return }
            player.toggle(id: id, data: data, pathExtension: item.sample.pathExtension)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: playing ? "stop.circle.fill" : "play.circle.fill")
                    .font(.title3)
                    .foregroundStyle(playable ? Color.accentColor : Color.secondary)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: item.sample.name)
                        .font(.subheadline.monospaced())
                        .foregroundStyle(playable ? .primary : .secondary)
                    if let note = item.sample.note {
                        Text(note)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if let loudness = item.loudness {
                        Text(verbatim: loudness.isSilent
                             ? "\(loudness.durationLabel) · \(String(localized: "silent"))"
                             : "\(loudness.durationLabel) · \(loudness.peakLabel)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .buttonStyle(.plain)
        .disabled(!playable)
    }

    // MARK: - Actions

    private func reload() {
        let fm = FileManager.default
        let dir = CallRecordingToneService.backupDirectoryURL

        let names = ["StartDisclosureWithTone.m4a", "StartDisclosure.caf", "StopDisclosure.caf"]
        entries = names.map { name in
            let url = dir.appending(path: name)
            let file = StoredFile(url: url, displayName: name, fm: fm)
            // Measuring needs the bytes once; the files are at most a few
            // hundred kilobytes, so doing it here beats a second pass on tap.
            let loudness = file.exists
                ? (try? Data(contentsOf: url)).flatMap {
                    ToneLoudnessMeter.measure($0, pathExtension: (name as NSString).pathExtension)
                  }
                : nil
            return BackupEntry(file: file, loudness: loudness)
        }
        notice = nil
    }

    /// Reads the files currently installed on the device. Manual on purpose:
    /// the read channel moves each file out of place and back, so it must not
    /// run just because this screen appeared.
    private func readSystemTones() {
        guard !isReadingSystem else { return }
        isReadingSystem = true
        systemError = nil
        systemSamples = []
        player.stop()
        Task {
            let readout = await CallRecordingToneService.shared.readTonesForPreview()
            systemSamples = readout.samples.map { sample in
                let loudness = sample.data.flatMap {
                    ToneLoudnessMeter.measure($0, pathExtension: sample.pathExtension)
                }
                return SystemSample(sample: sample, loudness: loudness)
            }
            systemError = readout.error
            isReadingSystem = false
        }
    }

    private func exportArchive() {
        do {
            let url = try BackupArchive.make()
            notice = String(localized: "Backup archive ready.")
            shareItems = [url]
            showingShare = true
        } catch {
            errorTitle = String(localized: "Export Failed")
            errorText = error.localizedDescription
        }
    }

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()
}

/// One file inside the app sandbox.
struct StoredFile: Identifiable {
    let url: URL
    let displayName: String
    let exists: Bool
    let size: Int
    let modified: Date?

    var id: String { displayName }

    var sizeText: String {
        guard exists else { return String(localized: "Missing") }
        return ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    }

    static let missing = StoredFile(url: URL(fileURLWithPath: "/"), displayName: "", exists: false, size: 0, modified: nil)

    init(url: URL, displayName: String, fm: FileManager) {
        self.url = url
        self.displayName = displayName
        let attrs = try? fm.attributesOfItem(atPath: url.path)
        self.exists = fm.fileExists(atPath: url.path)
        self.size = attrs?[.size] as? Int ?? 0
        self.modified = attrs?[.modificationDate] as? Date
    }

    init(url: URL, displayName: String, exists: Bool, size: Int, modified: Date?) {
        self.url = url
        self.displayName = displayName
        self.exists = exists
        self.size = size
        self.modified = modified
    }
}

/// Builds a single ZIP holding the original tones, the pairing file and a short
/// README, so one share action preserves everything needed for a reinstall.
enum BackupArchive {
    enum ArchiveError: LocalizedError {
        case nothingToExport
        case archiveFailed(String)

        var errorDescription: String? {
            switch self {
            case .nothingToExport:
                return String(localized: "There is nothing to export yet.")
            case .archiveFailed(let reason):
                return String(format: String(localized: "Could not create the archive: %@"), reason)
            }
        }
    }

    static func make() throws -> URL {
        let fm = FileManager.default
        let backupDir = CallRecordingToneService.backupDirectoryURL
        let pairingURL = URL(fileURLWithPath: PairingController.pairingFilePath())

        let hasBackup = fm.fileExists(atPath: backupDir.path)
        let hasPairing = fm.fileExists(atPath: pairingURL.path)
        guard hasBackup || hasPairing else { throw ArchiveError.nothingToExport }

        let stamp = timestamp()
        let staging = fm.temporaryDirectory
            .appending(path: "ToneZeroBackup-\(stamp)", directoryHint: .isDirectory)
        try? fm.removeItem(at: staging)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)

        if hasBackup {
            let originals = staging.appending(path: "OriginalTones", directoryHint: .isDirectory)
            try fm.copyItem(at: backupDir, to: originals)
        }
        if hasPairing {
            try? fm.copyItem(at: pairingURL, to: staging.appending(path: "aircard_pairing.plist"))
        }
        // The change journal is not needed to restore anything, but it is the
        // only record of when silence was applied, so it is worth keeping next
        // to the files it describes.
        try? fm.copyItem(
            at: ToneZeroStatusStore.fileURL,
            to: staging.appending(path: "ToneZeroStatus.json")
        )

        try readmeText().write(
            to: staging.appending(path: "README.txt"),
            atomically: true,
            encoding: .utf8
        )

        // `.forUploading` turns the staged folder into a ZIP on the fly; the
        // temporary URL it hands back only lives for the duration of the block,
        // so the archive must be copied out before returning.
        let coordinator = NSFileCoordinator()
        var coordinationError: NSError?
        var produced: URL?
        var copyError: Error?
        coordinator.coordinate(readingItemAt: staging, options: .forUploading, error: &coordinationError) { temporary in
            let destination = fm.temporaryDirectory.appending(path: "ToneZero-Backup-\(stamp).zip")
            try? fm.removeItem(at: destination)
            do {
                try fm.copyItem(at: temporary, to: destination)
                produced = destination
            } catch {
                copyError = error
            }
        }

        try? fm.removeItem(at: staging)

        if let coordinationError { throw coordinationError }
        if let copyError { throw copyError }
        guard let produced else {
            throw ArchiveError.archiveFailed("no archive was produced")
        }
        return produced
    }

    private static func timestamp() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone.current
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f.string(from: Date())
    }

    /// Written in both languages on purpose: this note is read on a computer
    /// after a reinstall, when the app itself may no longer be there to
    /// translate it.
    private static func readmeText() -> String {
        """
        ToneZero backup

        OriginalTones/         the system disclosure tones saved before the first change
        aircard_pairing.plist  the pairing record Airlift uses to reach the system volume
        ToneZeroStatus.json     when silence was applied, and what was checked since

        Keep the first two. Reinstalling ToneZero clears its Documents folder.
        OriginalTones gives you a one-tap restore; without it, change the system
        language once and iOS regenerates the tones.

        ---

        ToneZero 备份

        OriginalTones/         首次修改前保存的系统录音提示音原始文件
        aircard_pairing.plist  Airlift 访问系统卷所用的配对文件
        ToneZeroStatus.json     静音的应用时间与之后的检查记录

        前两项都要保留。重装 ToneZero 会清空其 Documents 目录。有 OriginalTones
        就能一键恢复；没有的话，更改一次系统语言，iOS 会重新生成原始提示音。
        """
    }
}

/// Minimal share sheet for exporting files.
struct ActivitySheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

#Preview {
    ToneZeroBackupView()
}
