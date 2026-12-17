//
//  ToneStorage.swift
//  ToneZero
//
//  3.0 storage layout.
//
//  The pairing record and the status journal are private: they live under
//  Application Support/ToneZero with file protection and backup exclusion.
//
//  The original-tone backup stays in Documents/ToneZeroBackups. It is just
//  copies of the system tones, and keeping it there also exposes the app's
//  Documents folder in Files (UIFileSharingEnabled), which gives hotd0g a
//  real LocalStorage FileProvider bookmark to use as its carrier when iCloud
//  Drive is off. The pairing record never sits in Documents.
//
//  Both 2.x and the pre-50 3.0 betas used the old Documents layout: pairing
//  and status in Documents, backups in Documents/ToneZeroBackups. The first
//  launch after this update migrates the private pair/status files once and
//  leaves the backup folder where it is.
//

import Foundation

nonisolated enum ToneStorage {
    static let directoryName = "ToneZero"
    static let backupFolderName = "ToneZeroBackups"
    private static let migrationMarkerName = ".layout-v3-migrated"

    /// Application Support/ToneZero — the one private data folder of the app.
    nonisolated static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appending(path: directoryName, directoryHint: .isDirectory)
    }

    /// The canonical pairing record. No second copy and no sibling name.
    nonisolated static var pairingFileURL: URL {
        directory.appending(path: "aircard_pairing.plist")
    }

    /// Backup of the original disclosure tones, visible in Files.
    nonisolated static var backupDirectory: URL {
        legacyDocumentsDirectory.appending(path: backupFolderName, directoryHint: .isDirectory)
    }

    /// Status journal (when silence was applied, what was checked since).
    nonisolated static var statusFileURL: URL {
        directory.appending(path: "ToneZeroStatus.json")
    }

    /// The app's Documents folder. Only ToneZeroBackups belongs here; the
    /// legacy migration also reads the old private records from it once.
    nonisolated static var legacyDocumentsDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    private nonisolated static var migrationMarkerURL: URL {
        directory.appending(path: migrationMarkerName)
    }

    // MARK: - Protection

    /// Creates the private folder and the visible backup folder, applies
    /// protection to both, and keeps the private folder out of device backups.
    /// Cheap and safe to call repeatedly.
    nonisolated static func prepare() {
        let fm = FileManager.default
        let dir = directory
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        protect(dir)
        excludeFromBackup(dir)
        let items = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        for item in items {
            protect(item)
            excludeFromBackup(item)
        }

        let backups = backupDirectory
        if !fm.fileExists(atPath: backups.path) {
            try? fm.createDirectory(at: backups, withIntermediateDirectories: true)
        }
        // Backups are user data: keep them protected but let device backups
        // include them so a restore can bring the originals back.
        protect(backups)
        // Leave a plain-language note in the folder people can see in Files,
        // explaining why the originals there must not be deleted or moved.
        BackupFolderNotice.ensure(in: backups)
        let backupItems = (try? fm.contentsOfDirectory(at: backups, includingPropertiesForKeys: nil)) ?? []
        for item in backupItems {
            protect(item)
        }
    }

    /// Data is only needed once the device has been unlocked after boot, which
    /// covers background operations while keeping it unreadable at rest.
    nonisolated static func protect(_ url: URL) {
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: url.path
        )
    }

    nonisolated static func excludeFromBackup(_ url: URL) {
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var mutable = url
        try? mutable.setResourceValues(values)
    }

    // MARK: - Legacy migration (2.x and pre-build50 3.0 betas)

    /// Migrates the old Documents layout: pairing records and the status
    /// journal move into the private folder; `Documents/ToneZeroBackups` stays
    /// in place.
    ///
    /// Returns true only on the first launch that actually found legacy data
    /// (a legacy record, or a pre-existing backup folder before the marker was
    /// written) so the app can offer the upgrade guide once. The marker lives
    /// in the private folder, separate from the onboarding flag, so an earlier
    /// 3.0 beta with onboarding already finished still gets its data migrated
    /// without being forced back through setup.
    @discardableResult
    nonisolated static func migrateLegacyLayoutIfNeeded() -> Bool {
        let fm = FileManager.default
        let docs = legacyDocumentsDirectory
        let alreadyMarked = fm.fileExists(atPath: migrationMarkerURL.path)
        // Capture this before prepare() creates the folder for a fresh install.
        let hadLegacyBackupFolder = fm.fileExists(atPath: backupDirectory.path)
        prepare()

        var migratedPrivateRecords = false

        // Old builds kept two names for the same record; keep one canonical
        // copy in the private folder and never delete a source before the
        // destination is safely there.
        for name in ["aircard_pairing.plist", "airlift_pairing.plist"] {
            let source = docs.appending(path: name)
            guard fm.fileExists(atPath: source.path) else { continue }
            if fm.fileExists(atPath: pairingFileURL.path) {
                try? fm.removeItem(at: source)
                migratedPrivateRecords = true
                continue
            }
            guard let data = try? Data(contentsOf: source), !data.isEmpty else { continue }
            do {
                try data.write(to: pairingFileURL, options: .atomic)
                try? fm.removeItem(at: source)
                migratedPrivateRecords = true
            } catch {
                // Leave the Documents copy for the next launch.
            }
        }

        // Old status journal.
        let legacyStatus = docs.appending(path: "ToneZeroStatus.json")
        if fm.fileExists(atPath: legacyStatus.path) {
            if !fm.fileExists(atPath: statusFileURL.path) {
                try? fm.moveItem(at: legacyStatus, to: statusFileURL)
            } else {
                try? fm.removeItem(at: legacyStatus)
            }
            if !fm.fileExists(atPath: legacyStatus.path) {
                migratedPrivateRecords = true
            }
        }

        let foundLegacy = !alreadyMarked && (migratedPrivateRecords || hadLegacyBackupFolder)
        if !alreadyMarked {
            // Creating the empty backup folder is harmless; the marker is what
            // stops the permanent Documents backup folder from looking like a
            // fresh legacy install on every later launch.
            try? Data("v3".utf8).write(to: migrationMarkerURL, options: .atomic)
            protect(migrationMarkerURL)
            excludeFromBackup(migrationMarkerURL)
        }

        // Directory attributes do not propagate to files moved in afterwards.
        if migratedPrivateRecords { prepare() }
        return foundLegacy
    }
}
