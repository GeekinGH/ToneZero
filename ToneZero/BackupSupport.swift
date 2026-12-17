//
//  BackupSupport.swift
//  ToneZero
//
//  Shared support for the backup screen: a file row model, the ZIP exporter
//  and the share sheet. Rewritten for the 3.0 design.
//

import SwiftUI
import ToneCore
import ZIPFoundation

/// A plain-text note dropped into the backup folder so anyone browsing Files
/// sees why the originals must be kept. Named and written in the system
/// language: Chinese on a Chinese system, English otherwise.
nonisolated enum BackupFolderNotice {
    static let chineseName = "本目录文件别删除.txt"
    static let englishName = "DO-NOT-DELETE.txt"

    private static var isChineseSystem: Bool {
        let code = Locale.current.language.languageCode?.identifier ?? "en"
        return code.hasPrefix("zh")
    }

    static var fileName: String { isChineseSystem ? chineseName : englishName }

    private static var body: String {
        if isChineseSystem {
            return """
            这些文件是 ToneZero 首次静音前保存的原始录音提示音，是本机唯一的一份原件。

            请不要删除或移动它们：
            · 删除后，静音状态下既无法用 App 还原，也无法切换提示音长度。
            · 唯一补救办法是把系统语言切换一次，让 iOS 重新生成原始提示音，再回 App 备份。

            如需保留副本，请在 App 的「备份」页导出 ZIP；卸载 ToneZero 会连同本文件夹一起删除，重装后可在「备份」页导入 ZIP 恢复。

            本文件只是说明，可以忽略；上面的音频文件才必须保留。
            """
        }
        return """
        These are the original call-recording tones saved before ToneZero first silenced them. They are the only copy of the originals on this device.

        Do not delete or move them:
        · Once deleted, a silenced device can neither be restored nor switched to another silence length from the app.
        · The only recovery is to change the system language once so iOS regenerates the tones, then back them up again in the app.

        To keep a copy, export a ZIP from the Backup screen. Uninstalling ToneZero deletes this folder too; after reinstalling you can import that ZIP from the Backup screen.

        This note is informational and can be ignored; the audio files above are the ones you must keep.
        """
    }

    /// Writes the note if absent. Safe to call on every launch. If the system
    /// language changed, the old-language note is removed so only one remains.
    static func ensure(in directory: URL) {
        let fm = FileManager.default
        let wanted = directory.appending(path: fileName)
        let other = directory.appending(path: isChineseSystem ? englishName : chineseName)
        if fm.fileExists(atPath: other.path) && !fm.fileExists(atPath: wanted.path) {
            try? fm.removeItem(at: other)
        }
        guard !fm.fileExists(atPath: wanted.path) else { return }
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        try? body.write(to: wanted, atomically: true, encoding: .utf8)
        ToneStorage.protect(wanted)
    }
}

nonisolated struct StoredFile: Identifiable, Sendable {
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
nonisolated enum BackupArchive {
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
        let backupDir = TonePaths.backupDirectory
        let pairingURL = URL(fileURLWithPath: PairingController.pairingFilePath())

        let hasBackup = fm.fileExists(atPath: backupDir.path)
        let hasPairing = fm.fileExists(atPath: pairingURL.path)
        guard hasBackup || hasPairing else { throw ArchiveError.nothingToExport }

        let stamp = timestamp()
        let staging = fm.temporaryDirectory
            .appending(path: "ToneZeroBackup-\(stamp)", directoryHint: .isDirectory)
        try? fm.removeItem(at: staging)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        // Whatever happens below — including a failed copy — the staging folder
        // must not be left behind in tmp.
        defer { try? fm.removeItem(at: staging) }
        pruneOldArchives(in: fm, keeping: nil)

        if hasBackup {
            let originals = staging.appending(path: "OriginalTones", directoryHint: .isDirectory)
            try fm.copyItem(at: backupDir, to: originals)
        }
        if hasPairing {
            try? fm.copyItem(at: pairingURL, to: staging.appending(path: "aircard_pairing.plist"))
        }
        try? fm.copyItem(
            at: ToneZeroStatusStore.fileURL,
            to: staging.appending(path: "ToneZeroStatus.json")
        )
        try readmeText().write(
            to: staging.appending(path: "README.txt"),
            atomically: true,
            encoding: .utf8
        )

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

        if let coordinationError { throw coordinationError }
        if let copyError { throw copyError }
        guard let produced else {
            throw ArchiveError.archiveFailed("no archive was produced")
        }
        return produced
    }

    enum ImportError: LocalizedError {
        case unreadable
        case noOriginalTones
        case noCacheManifest

        var errorDescription: String? {
            switch self {
            case .unreadable:
                return String(localized: "That ZIP could not be opened as a backup.")
            case .noOriginalTones:
                return String(localized: "That ZIP has no original tones to restore.")
            case .noCacheManifest:
                return String(localized: "That ZIP is not a silence cache export.")
            }
        }
    }

    /// Restores the original-tone files from a ToneZero backup ZIP. Only files
    /// whose names match the known backup names are written, so a hand-edited
    /// archive cannot plant arbitrary files in the app's Documents folder. The
    /// pairing record and status journal are left alone: they belong to the
    /// current install and a stale copy can break it. Returns the restored
    /// tone names so the caller can report what came back.
    @discardableResult
    static func importOriginalTones(from zipURL: URL) throws -> [String] {
        let fm = FileManager.default
        let staging = fm.temporaryDirectory
            .appending(path: "ToneZeroImport-\(timestamp())", directoryHint: .isDirectory)
        try? fm.removeItem(at: staging)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }

        let archive: Archive
        do {
            archive = try Archive(url: zipURL, accessMode: .read)
        } catch {
            throw ImportError.unreadable
        }
        let allowed = Set(ToneFileCatalog.standard.map(\.backupName))
        let destination = TonePaths.backupDirectory
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)

        var restored: [String] = []
        for entry in archive {
            let name = (entry.path as NSString).lastPathComponent
            guard allowed.contains(name) else { continue }
            let extracted = staging.appending(path: name)
            do {
                _ = try archive.extract(entry, to: extracted)
                guard let data = try? Data(contentsOf: extracted), !data.isEmpty else { continue }
                try data.write(to: destination.appending(path: name), options: .atomic)
                ToneStorage.protect(destination.appending(path: name))
                restored.append(name)
            } catch {
                // One bad entry must not discard the other tones in the ZIP.
            }
        }
        guard !restored.isEmpty else { throw ImportError.noOriginalTones }
        return restored
    }

    /// Deletes one stored original. Used by the per-row delete button; the
    /// caller confirms first because losing the originals while silenced is
    /// what forces a system language change to recover.
    static func deleteOriginal(named name: String) {
        let url = TonePaths.backupDirectory.appending(path: name)
        try? FileManager.default.removeItem(at: url)
    }

    /// Deletes every stored original but leaves the DO-NOT-DELETE note in
    /// place, so the folder still explains itself after it is emptied.
    static func deleteAllOriginals() {
        for file in ToneFileCatalog.standard {
            deleteOriginal(named: file.backupName)
        }
    }

    /// Restores a silence-cache ZIP exported from Manage silence cache. Only
    /// `manifest.json` and the three known tone names are written, so a
    /// hand-edited archive cannot plant arbitrary files. The destination is
    /// the same folder the quick path reads. Crucially, the manifest carries
    /// its own OS/language/mode key and per-file hashes: after `refresh()` a
    /// cache from another device or an older system is reported stale and the
    /// quick path refuses it, rather than writing stale bytes to the device.
    /// Returns the number of files restored.
    @discardableResult
    static func importSilenceCache(from zipURL: URL) throws -> Int {
        let fm = FileManager.default
        let staging = fm.temporaryDirectory
            .appending(path: "ToneZeroCacheImport-\(timestamp())", directoryHint: .isDirectory)
        try? fm.removeItem(at: staging)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }

        let archive: Archive
        do {
            archive = try Archive(url: zipURL, accessMode: .read)
        } catch {
            throw ImportError.unreadable
        }
        // manifest.json plus the three tone names the cache can contain.
        let allowed = Set(ToneFileCatalog.standard.map(\.name) + ["manifest.json"])
        let destination = TonePaths.cacheDirectory
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)

        var restored: [String] = []
        for entry in archive {
            let name = (entry.path as NSString).lastPathComponent
            guard allowed.contains(name) else { continue }
            let extracted = staging.appending(path: name)
            do {
                _ = try archive.extract(entry, to: extracted)
                guard let data = try? Data(contentsOf: extracted) else { continue }
                try data.write(to: destination.appending(path: name), options: .atomic)
                restored.append(name)
            } catch {
                // One bad entry must not discard the other files in the ZIP.
            }
        }
        guard restored.contains("manifest.json") else { throw ImportError.noCacheManifest }
        return restored.count
    }

    /// A shared ZIP is copied out by the share sheet, so old temp copies can
    /// go. One hour is far longer than any sheet keeps using its URL.
    private static func pruneOldArchives(in fm: FileManager, keeping current: URL?) {
        let cutoff = Date().addingTimeInterval(-3600)
        guard let items = try? fm.contentsOfDirectory(
            at: fm.temporaryDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey]
        ) else { return }
        for item in items where item.lastPathComponent.hasPrefix("ToneZero-Backup-") {
            guard item != current else { continue }
            let values = try? item.resourceValues(forKeys: [.contentModificationDateKey])
            if let modified = values?.contentModificationDate, modified < cutoff {
                try? fm.removeItem(at: item)
            }
        }
    }

    private static func timestamp() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone.current
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f.string(from: Date())
    }

    private static func readmeText() -> String {
        """
        ToneZero backup

        OriginalTones/         the system disclosure tones saved before the first change
        aircard_pairing.plist  the pairing record Airlift uses to reach the system volume
        ToneZeroStatus.json     when silence was applied, and what was checked since

        Keep the first two. Uninstalling ToneZero deletes its private data.
        OriginalTones gives you a one-tap restore; without it, change the system
        language once and iOS regenerates the tones.

        ---

        ToneZero 备份

        OriginalTones/         首次修改前保存的系统录音提示音原始文件
        aircard_pairing.plist  Airlift 用来访问系统卷的配对记录
        ToneZeroStatus.json    静音何时应用、之后做过哪些检查

        请保留前两项。卸载 ToneZero 会删除它的私有数据。
        OriginalTones 提供一键还原；没有它，把系统语言改一次，iOS 会重新生成原始提示音。
        """
    }
}

/// Minimal share sheet for exporting files.
struct ActivitySheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
