//
//  BackupSupport.swift
//  ToneZero
//
//  Shared support for the backup screen: a file row model, the ZIP exporter
//  and the share sheet. Rewritten for the 3.0 design.
//

import SwiftUI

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
