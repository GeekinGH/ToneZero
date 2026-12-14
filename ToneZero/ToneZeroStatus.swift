import Combine
import Darwin
import Foundation
import ToneUseCases

/// What ToneZero last *knows* about the device's tone state.
///
/// The app is not always running, so it can only observe when it is open. This
/// type therefore describes the last recorded conclusion, never a live reading —
/// which is why every case carries the moment it was recorded.
enum ToneZeroDisplayState: Equatable {
    /// Nothing was ever applied and there is no backup to reason from.
    case untouched
    /// Silence was written and read back successfully.
    case silencedVerified(Date)
    /// Silence was written, but nothing confirmed it afterwards.
    case silencedUnverified(Date)
    /// Same, and the device has restarted since the write.
    case silencedAfterRestart(Date)
    /// Backup exists from a version that did not keep a journal.
    case silencedLegacy
    /// Original tones are in place — either restored on purpose, or never changed.
    case originalVerified(Date?)
    /// Silence was applied, then a check found the original tones back.
    case lost(appliedAt: Date, foundAt: Date)

    var isLost: Bool {
        if case .lost = self { return true }
        return false
    }

    /// Silence was written at some point, even if it has not been confirmed
    /// since. Used by the home screen's three-step strip.
    var isSilenced: Bool {
        switch self {
        case .silencedVerified, .silencedUnverified, .silencedAfterRestart, .silencedLegacy:
            return true
        default:
            return false
        }
    }

    /// Silence was written, but the phone has restarted since, and iOS puts the
    /// default greetings back on boot. The tones are probably audible again, so
    /// this must not be presented as a finished state.
    var needsRecheck: Bool {
        if case .silencedAfterRestart = self { return true }
        return false
    }

    /// A check has actually read the tone back and found it silent.
    var isConfirmedSilent: Bool {
        if case .silencedVerified = self { return true }
        return false
    }

    /// Translate the journal's state into the presentation layer's locale-free
    /// kind. Pure mapping — no decision is made here; the presenter owns the
    /// display logic and the view only renders its output.
    var presentationKind: ToneStateKind {
        switch self {
        case .untouched: return .untouched
        case .silencedVerified: return .silencedVerified
        case .silencedUnverified: return .silencedUnverified
        case .silencedAfterRestart: return .silencedAfterRestart
        case .silencedLegacy: return .silencedLegacy
        case .originalVerified: return .original
        case .lost: return .lost
        }
    }
}

/// Localized, timestamped record of what happened to the tones.
///
/// Two rules keep it useful rather than noisy, and both matter more than the
/// size limit:
///
/// * only *transitions* are appended — a check that finds the same state again
///   just moves a field, it does not add a line;
/// * a restart is recorded once per boot, keyed by the kernel boot time, so
///   opening the app ten times after one reboot leaves one line.
///
/// With those rules the file stays at a few hundred bytes in normal use. The
/// cap is a backstop, not the mechanism.
@MainActor
final class ToneZeroStatusStore: ObservableObject {
    static let shared = ToneZeroStatusStore()

    /// A line is roughly 90 bytes, so 50 entries stay under 5 KB forever.
    static let maxEvents = 50

    enum Verdict: String, Codable {
        case silenced
        case original
    }

    struct Event: Codable, Identifiable, Equatable {
        enum Kind: String, Codable {
            case applied
            case restored
            case verifiedSilent
            case verifiedOriginal
            case lost
            case reboot
            case environment
            case migrated
        }

        var id = UUID()
        var at: Date
        var kind: Kind
    }

    struct Record: Codable {
        var lastAppliedAt: Date?
        var lastRestoredAt: Date?
        var lastVerifiedAt: Date?
        var lastVerdict: Verdict?
        /// Set once for installs that predate the journal, so an existing user
        /// is not misreported as "never changed".
        var legacyAt: Date?
        /// Boot time at the last time we looked, used to detect a restart.
        var bootAtLastLook: Date?
        /// OS version plus preferred language. iOS regenerates the disclosure
        /// tones when either changes, so a change invalidates a verified state.
        var environment: String?
        var events: [Event] = []
    }

    @Published private(set) var record = Record()

    /// Kept in Documents so it travels with the tone backup and can be exported.
    nonisolated static var fileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appending(path: "ToneZeroStatus.json")
    }

    private init() {
        load()
    }

    // MARK: - Reading

    /// The state to show right now. `backupReady` is passed in because the
    /// "upgraded from a version without a journal" case is inferred from the
    /// backup folder rather than from a recorded event.
    func displayState(backupReady: Bool) -> ToneZeroDisplayState {
        let boot = Self.bootTime()

        if let verdict = record.lastVerdict {
            let verifiedAt = record.lastVerifiedAt ?? Date()
            switch verdict {
            case .silenced:
                // A restart invalidates a *previous* confirmation: iOS
                // re-installs the default disclosure greetings on boot —
                // verified on iOS 27, where all three files came back at their
                // original sizes and peaks, one byte-identical to the backup.
                // But a check made *after* this boot is direct evidence and
                // must win. Ignoring it meant Check could never clear the
                // restart warning and only re-applying silence changed the
                // state, contradicting the on-screen "Tap Check to confirm".
                if let boot, let verified = record.lastVerifiedAt,
                   verified.timeIntervalSince(boot) > 30 {
                    return .silencedVerified(verified)
                }
                let reference = record.lastAppliedAt ?? record.lastVerifiedAt
                if let boot, let reference, boot.timeIntervalSince(reference) > 30 {
                    return .silencedAfterRestart(reference)
                }
                return .silencedVerified(verifiedAt)
            case .original:
                if let applied = record.lastAppliedAt {
                    return .lost(appliedAt: applied, foundAt: verifiedAt)
                }
                return .originalVerified(record.lastVerifiedAt)
            }
        }

        if let applied = record.lastAppliedAt {
            if let boot, boot.timeIntervalSince(applied) > 30 {
                return .silencedAfterRestart(applied)
            }
            return .silencedUnverified(applied)
        }

        if record.legacyAt != nil, backupReady {
            return .silencedLegacy
        }
        return .untouched
    }

    // MARK: - Recording

    /// Called on every appearance. Detects the two things that can silently
    /// invalidate the recorded state without touching the device: a restart and
    /// a change in the system environment.
    func sync(backupReady: Bool) {
        var changed = false
        let boot = Self.bootTime()

        if record.bootAtLastLook == nil {
            // First run: adopt the current boot time as the baseline. No event —
            // we cannot tell whether a restart happened before the journal existed.
            record.bootAtLastLook = boot
            // Only counts as a change when the probe actually returned something,
            // otherwise every launch would rewrite the file for nothing.
            changed = boot != nil
        } else if let boot, let stored = record.bootAtLastLook,
                  boot.timeIntervalSince(stored) > 30 {
            record.bootAtLastLook = boot
            append(.reboot, at: boot)
            changed = true
        }

        let environment = Self.environmentFingerprint()
        if record.environment == nil {
            record.environment = environment
            changed = true
        } else if record.environment != environment {
            record.environment = environment
            // The system may have regenerated the tones, so a previous
            // verification no longer describes this device.
            record.lastVerdict = nil
            record.lastVerifiedAt = nil
            append(.environment)
            changed = true
        }

        // Installs that predate the journal have a backup but no events. Say so
        // instead of showing "never changed".
        if record.legacyAt == nil,
           record.lastAppliedAt == nil,
           record.lastVerdict == nil,
           backupReady {
            record.legacyAt = Date()
            append(.migrated)
            changed = true
        }

        if changed { save() }
    }

    /// Records a write of the silent tones. `readBack` is true when the write
    /// channel's own re-read confirmed the result.
    func noteApplied(at date: Date = Date(), readBack: Bool) {
        let wasSilenced = record.lastVerdict == .silenced
        record.lastAppliedAt = date
        record.lastRestoredAt = nil
        if readBack {
            record.lastVerifiedAt = date
            record.lastVerdict = .silenced
        } else {
            record.lastVerifiedAt = nil
            record.lastVerdict = nil
        }
        if !wasSilenced {
            append(.applied, at: date)
        }
        save()
    }

    func noteRestored(at date: Date = Date()) {
        let wasOriginal = record.lastVerdict == .original
        record.lastAppliedAt = nil
        record.lastRestoredAt = date
        record.lastVerifiedAt = date
        record.lastVerdict = .original
        if !wasOriginal {
            append(.restored, at: date)
        }
        save()
    }

    func noteVerified(silenced: Bool, at date: Date = Date()) {
        let previous = record.lastVerdict
        record.lastVerifiedAt = date
        record.lastVerdict = silenced ? .silenced : .original
        if silenced {
            if previous != .silenced {
                append(.verifiedSilent, at: date)
            }
        } else if previous != .original {
            // Distinguish "we silenced it and it came back" from a plain check
            // on a device that was never changed.
            append(record.lastAppliedAt == nil ? .verifiedOriginal : .lost, at: date)
        }
        save()
    }

    func clearEvents() {
        record.events.removeAll()
        save()
    }

    /// Removes the journal entirely; used together with a fresh backup.
    func reset() {
        record = Record()
        try? FileManager.default.removeItem(at: Self.fileURL)
    }

    // MARK: - Persistence

    private func append(_ kind: Event.Kind, at date: Date = Date()) {
        record.events.append(Event(at: date, kind: kind))
        if record.events.count > Self.maxEvents {
            record.events.removeFirst(record.events.count - Self.maxEvents)
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: Self.fileURL),
              let decoded = try? Self.decoder.decode(Record.self, from: data) else {
            return
        }
        record = decoded
    }

    private func save() {
        // A failed journal write silently disabled restart detection and the
        // event history. Keep the in-memory state either way, but leave a
        // trace so a broken Documents folder is visible in the exported log.
        do {
            let data = try Self.encoder.encode(record)
            try data.write(to: Self.fileURL, options: .atomic)
        } catch {
            ToneZeroLog.shared.append("status: could not save journal — \(error.localizedDescription)")
        }
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    // MARK: - Environment probes

    /// Kernel boot time. A single cheap syscall: no device access, no tunnel.
    nonisolated static func bootTime() -> Date? {
        var tv = timeval()
        var size = MemoryLayout<timeval>.size
        var mib: [Int32] = [CTL_KERN, KERN_BOOTTIME]
        let result = sysctl(&mib, u_int(mib.count), &tv, &size, nil, 0)
        guard result == 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(tv.tv_sec) + TimeInterval(tv.tv_usec) / 1_000_000)
    }

    nonisolated private static func environmentFingerprint() -> String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let language = Locale.preferredLanguages.first ?? ""
        return "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)|\(language)"
    }
}

/// Compact timestamp used by the status line and the journal rows.
enum ToneZeroStamp {
    private static let timeOnly: DateFormatter = {
        let f = DateFormatter()
        f.locale = .current
        f.setLocalizedDateFormatFromTemplate("Hm")
        return f
    }()

    private static let withDay: DateFormatter = {
        let f = DateFormatter()
        f.locale = .current
        f.setLocalizedDateFormatFromTemplate("MdHm")
        return f
    }()

    /// `11:20` today, `11-27 20:10` on any other day.
    static func short(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) {
            return timeOnly.string(from: date)
        }
        return withDay.string(from: date)
    }
}
