//
//  FileBrowserView.swift
//  ToneZero
//
//  Manages the two folders ToneZero owns: the original-tone backup in the
//  app's Documents folder (also the direct channel's carrier) and the derived
//  silence cache. Export, import, re-back up and delete live here; listening
//  and comparing live in BackupView. All files stay in the app container.
//

import SwiftUI
import UIKit
import UniformTypeIdentifiers
import ToneCore
import ToneUseCases

struct FileBrowserView: View {
    @EnvironmentObject private var model: ToneScreenModel
    @Environment(\.dismiss) private var dismiss

    enum Folder: String, Identifiable {
        case backup
        case cache

        var id: String { rawValue }

        var title: String {
            switch self {
            case .backup: return String(localized: "Manage backup files")
            case .cache: return String(localized: "Manage silence cache")
            }
        }

        var url: URL {
            switch self {
            case .backup: return TonePaths.backupDirectory
            case .cache: return TonePaths.cacheDirectory
            }
        }

        var emptyText: String {
            switch self {
            case .backup: return String(localized: "No original tone backup found on this device.")
            case .cache: return String(localized: "The silence cache has not been built yet.")
            }
        }
    }

    let folder: Folder

    @State private var files: [StoredFile] = []
    @State private var shareItems: [Any] = []
    @State private var showingShare = false
    @State private var notice: String?
    @State private var actionError: String?
    @State private var exporting = false
    @State private var backingUp = false
    @State private var showingImporter = false
    @State private var confirmingDeleteAll = false
    @State private var pendingDelete: StoredFile?

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    /// Only the three known original-tone files count as a backup. The
    /// DO-NOT-DELETE note and anything else do not, so export stays disabled
    /// when there is nothing worth restoring.
    private var hasOriginalBackups: Bool {
        let fm = FileManager.default
        return ToneFileCatalog.standard.contains { file in
            fm.fileExists(atPath: TonePaths.backupDirectory.appending(path: file.backupName).path)
        }
    }

    /// A cache is worth exporting only when the manifest is present. Without
    /// it the ZIP has no environment key or hashes and cannot be imported.
    private var hasCacheFiles: Bool {
        FileManager.default.fileExists(
            atPath: folder.url.appending(path: "manifest.json").path
        )
    }

    /// Both folders enable Export only when there is something worth keeping.
    private var canExport: Bool {
        folder == .backup ? hasOriginalBackups : hasCacheFiles
    }

    private var deletableNames: Set<String> {
        Set(ToneFileCatalog.standard.map(\.backupName))
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(verbatim: folder.url.path)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                        Button {
                            UIPasteboard.general.string = folder.url.path
                            notice = String(localized: "Path copied")
                        } label: {
                            Label("Copy path", systemImage: "doc.on.doc")
                                .font(.footnote)
                        }
                        .buttonStyle(.borderless)
                    }
                } header: {
                    Text("Folder path")
                } footer: {
                    Text("This is the folder ToneZero uses on this device. Its exact location differs between a normal install and a LiveContainer guest, so the path is shown as the live value rather than a fixed one.")
                        .font(.footnote)
                }

                Section {
                    if files.isEmpty {
                        Text(folder.emptyText)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(files) { file in
                            fileRow(file)
                        }
                    }
                } header: {
                    Text("Files")
                } footer: {
                    Text("Tap a file to share it. Deleting is permanent on this device, so export a copy first if you may need it again.")
                        .font(.footnote)
                }

                Section {
                    // Both folders expose the same four actions: back up,
                    // import, delete all, export. Only the underlying work
                    // differs: the backup holds the originals, the cache
                    // holds the derived silence bytes.
                    Button {
                        backUpNow()
                    } label: {
                        HStack(spacing: 8) {
                            if backingUp {
                                ProgressView()
                            } else {
                                Image(systemName: "arrow.clockwise.icloud")
                            }
                            Text(backingUp
                                 ? (folder == .backup ? "Backing up…" : "Rebuilding…")
                                 : (folder == .backup ? "Back up current originals" : "Rebuild cache by silencing"))
                        }
                    }
                    .disabled(backingUp || model.isBusy)

                    Button {
                        showingImporter = true
                    } label: {
                        Label(folder == .backup ? "Import backup ZIP" : "Import cache ZIP",
                              systemImage: "square.and.arrow.down")
                    }

                    if !files.isEmpty {
                        Button(role: .destructive) {
                            confirmingDeleteAll = true
                        } label: {
                            Label(folder == .backup ? "Delete all original backups" : "Clear all cached silence",
                                  systemImage: "trash")
                        }
                    }

                    Button {
                        exportArchive()
                    } label: {
                        HStack(spacing: 8) {
                            if exporting {
                                ProgressView()
                            } else {
                                Image(systemName: "square.and.arrow.up")
                            }
                            Text(exporting ? "Exporting…" : "Export as ZIP")
                        }
                    }
                    .disabled(exporting || !canExport)
                } header: {
                    Text("Actions")
                } footer: {
                    Text(folder == .backup
                         ? "Re-back up captures the current originals after a language change or system upgrade. Export keeps a copy outside the app; importing that ZIP restores the originals. Uninstalling deletes this folder."
                         : "Rebuilding runs silence once and saves the resulting bytes here. Export keeps a copy; importing restores one from another install. A cache from a different device or iOS build is detected and refused, so it is safe to import. Uninstalling deletes this folder.")
                        .font(.footnote)
                }

                if let notice {
                    Section {
                        Label(notice, systemImage: "checkmark.circle.fill")
                            .font(.footnote)
                            .foregroundStyle(ToneDesign.signal)
                    }
                }
                if let actionError {
                    Section {
                        Label(actionError, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(ToneDesign.amber)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(ToneBackdrop())
            .navigationTitle(folder.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear(perform: reload)
            .sheet(isPresented: $showingShare) {
                ActivitySheet(items: shareItems)
            }
            .sheet(isPresented: $showingImporter) {
                BackupZipPickerView { urls in
                    guard let url = urls.first else { return }
                    handleImport(url)
                }
            }
            .alert(folder == .backup ? "Delete all original backups?" : "Clear all cached silence?",
                   isPresented: $confirmingDeleteAll) {
                Button("Cancel", role: .cancel) {}
                Button(folder == .backup ? "Delete all" : "Clear all", role: .destructive) {
                    deleteAll()
                }
            } message: {
                if folder == .backup {
                    Text("This removes the saved originals from this device. While the tones are silenced, you will not be able to restore or switch length until you import a backup, re-back up from audible tones, or change the system language once. Export a ZIP first if you want a copy.")
                } else {
                    Text("A locked-screen Shortcut will have nothing to write until silence runs once with the screen unlocked. Clearing cannot be undone, but the copy is rebuilt from the tones on the device.")
                }
            }
            .alert("Delete this file?", isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            )) {
                Button("Cancel", role: .cancel) { pendingDelete = nil }
                Button("Delete", role: .destructive) {
                    if let pendingDelete {
                        deleteFile(pendingDelete)
                        self.pendingDelete = nil
                    }
                }
            } message: {
                if let pendingDelete {
                    Text(verbatim: pendingDelete.displayName)
                }
            }
        }
    }

    private func fileRow(_ file: StoredFile) -> some View {
        Button {
            shareItems = [file.url]
            showingShare = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "doc.fill")
                    .foregroundStyle(ToneDesign.signal)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: file.displayName)
                        .font(.subheadline.monospaced())
                        .foregroundStyle(.primary)
                    HStack(spacing: 5) {
                        Text(verbatim: file.sizeText)
                        if let date = file.modified {
                            Text(verbatim: "·")
                            Text(verbatim: Self.dateFormatter.string(from: date))
                        }
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "square.and.arrow.up")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if isDeletable(file) {
                Button(role: .destructive) {
                    pendingDelete = file
                } label: {
                    Label("Delete", systemImage: "trash")
                }
            }
        }
    }

    private func isDeletable(_ file: StoredFile) -> Bool {
        switch folder {
        case .backup: return deletableNames.contains(file.displayName)
        case .cache: return true
        }
    }

    private func deleteFile(_ file: StoredFile) {
        try? FileManager.default.removeItem(at: file.url)
        model.refresh()
        reload()
        notice = String(format: String(localized: "Deleted %@."), file.displayName)
    }

    private func reload() {
        let fm = FileManager.default
        let dir = folder.url
        let names = (try? fm.contentsOfDirectory(atPath: dir.path)) ?? []
        files = names.sorted().map { name in
            StoredFile(url: dir.appending(path: name), displayName: name, fm: fm)
        }
        notice = nil
    }

    // MARK: - Actions

    /// Back up the originals, or rebuild the cache by running silence once.
    /// In an already-silent device ApplySilence re-saves the installed bytes as
    /// the cache without a second device session; the user already verified
    /// this path. Both branches are the "back up" action of their folder.
    private func backUpNow() {
        guard !backingUp else { return }
        backingUp = true
        actionError = nil
        notice = nil
        Task {
            if folder == .backup {
                let result = await model.backupOriginals()
                backingUp = false
                model.refresh()
                reload()
                switch result.state {
                case .performed:
                    notice = String(localized: "Saved the current originals as the new backup.")
                case .skipped:
                    if result.code == "deviceAlreadySilent" {
                        actionError = String(localized: "The tones on the device are already silent, so there is no original to back up. Change the system language once to regenerate them, then back up again.")
                    } else {
                        notice = String(localized: "Nothing changed, so the backup was left as it is.")
                    }
                case .failed:
                    actionError = ToneScreenModel.errorText(result.code)
                }
            } else {
                let result = await model.applySilence()
                backingUp = false
                model.refresh()
                reload()
                switch result.state {
                case .performed, .skipped:
                    notice = String(localized: "Silence ran and the cache was rebuilt.")
                case .failed:
                    actionError = ToneScreenModel.errorText(result.code)
                }
            }
        }
    }

    private func deleteAll() {
        if folder == .backup {
            BackupArchive.deleteAllOriginals()
            model.refresh()
            reload()
            notice = String(localized: "Deleted the original backups. Restore and length switching need them; import a ZIP, re-back up while the tones are audible, or change the system language once.")
        } else {
            model.forgetSilenceCache()
            reload()
            notice = String(localized: "Cleared the silence cache. It rebuilds the next time silence runs while the screen is unlocked.")
        }
    }

    private func exportArchive() {
        guard !exporting else { return }
        exporting = true
        actionError = nil
        let source = folder.url
        Task {
            let result: (URL?, String?) = await Task.detached(priority: .userInitiated) {
                do {
                    if folder == .backup {
                        return (try BackupArchive.make(), nil as String?)
                    }
                    return (try Self.zipFolder(source), nil as String?)
                } catch {
                    return (nil, error.localizedDescription)
                }
            }.value
            exporting = false
            if let url = result.0 {
                shareItems = [url]
                showingShare = true
            } else {
                actionError = result.1 ?? String(localized: "There is nothing to export yet.")
            }
        }
    }

    private func handleImport(_ url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        do {
            if folder == .backup {
                let restored = try BackupArchive.importOriginalTones(from: url)
                model.refresh()
                reload()
                actionError = nil
                notice = String(
                    format: String(localized: "Restored %d original(s) from the backup. You can now restore or switch length."),
                    restored.count
                )
            } else {
                let restored = try BackupArchive.importSilenceCache(from: url)
                model.refresh()
                reload()
                actionError = nil
                if model.cacheSummary.isReady {
                    notice = String(
                        format: String(localized: "Restored %d file(s) from the silence cache. It is ready for locked-screen silence."),
                        restored
                    )
                } else {
                    // The manifest passed the whitelist but failed the device
                    // key (OS, language or mode). The bytes were imported but
                    // the quick path will refuse them until silence runs.
                    actionError = String(localized: "The imported cache is from a different device or iOS setting, so it will not be used until silence runs again.")
                }
            }
        } catch {
            actionError = error.localizedDescription
        }
    }

    /// Wraps one folder in a ZIP using the same upload coordination the backup
    /// archive uses, so the share sheet receives a normal file URL.
    private nonisolated static func zipFolder(_ dir: URL) throws -> URL {
        let fm = FileManager.default
        guard fm.fileExists(atPath: dir.path) || (try? fm.createDirectory(at: dir, withIntermediateDirectories: true)) != nil else {
            throw FolderError.empty
        }
        let stamp = Self.stamp()
        let destination = fm.temporaryDirectory.appending(path: "ToneZero-Cache-\(stamp).zip")
        try? fm.removeItem(at: destination)
        var coordinationError: NSError?
        var copyError: Error?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(readingItemAt: dir, options: .forUploading, error: &coordinationError) { temporary in
            do { try fm.copyItem(at: temporary, to: destination) } catch { copyError = error }
        }
        if let coordinationError { throw coordinationError }
        if let copyError { throw copyError }
        return destination
    }

    private enum FolderError: LocalizedError {
        case empty
        var errorDescription: String? {
            String(localized: "There is nothing to export yet.")
        }
    }

    private nonisolated static func stamp() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone.current
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f.string(from: Date())
    }
}

/// Document picker for importing a backup ZIP. Uses the same UIKit picker the
/// pairing import already relies on, which selects files normally in both a
/// standard install and a LiveContainer guest.
private struct BackupZipPickerView: UIViewControllerRepresentable {
    let onPick: ([URL]) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        var types: [UTType] = [.zip, .data]
        if let zip = UTType(filenameExtension: "zip") { types.append(zip) }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = false
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let parent: BackupZipPickerView
        init(_ parent: BackupZipPickerView) { self.parent = parent }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard !urls.isEmpty else { return }
            parent.onPick(urls)
            parent.dismiss()
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            parent.dismiss()
        }
    }
}

#Preview {
    FileBrowserView(folder: .backup)
        .environmentObject(ToneScreenModel.shared)
}
