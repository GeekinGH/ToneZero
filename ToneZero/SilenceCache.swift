//
//  SilenceCache.swift
//  ToneZero
//
//  A per-device cache of the silence this app already produced.
//
//  Why this exists: every device operation is a fresh lockdown session, and a
//  read is worse than a write because it moves the tone out of its folder and
//  has to put it back. A full silence run is therefore seven round trips
//  (probe + three reads + one write + three read-back reads), which is long
//  enough that the app had to run in the foreground — and a locked device
//  refuses to bring an app to the foreground.
//
//  The bytes do not change between runs. This cache keeps the exact three
//  files that made *this* device silent, so a later run can write them in one
//  round trip without reading anything. That is the only way the silence
//  action can finish inside a background budget.
//
//  It is deliberately not the fixed bundled file that tools of this kind used
//  to ship: silence has to match the original's codec, sample rate, channels
//  and duration, and a mismatched file can disable call recording. The cache
//  is per device and is invalidated whenever the device could have rebuilt its
//  tones underneath us.
//

import Foundation

/// One tone in the cache.
struct SilenceCacheEntry: Codable, Equatable {
    let name: String
    let silenceHash: String
    let silenceBytes: Int
    /// Hash of the original this silence replaced. Empty when the slot was
    /// already silent before the cache was written — then these bytes are
    /// simply "what works on this device", with no original to compare to.
    let sourceHash: String
    /// Length of the original this silence stands in for. The cache is
    /// re-lengthened on the device when the slider moves, and that needs each
    /// tone's own ceiling — no tone may be made longer than its original, and
    /// the original itself is not in the cache. Optional so a manifest written
    /// before the slider existed still decodes; a missing value falls back to
    /// the backup folder, and failing that to the cached file's own length.
    let originalSeconds: Double?
}

/// The manifest written next to the cached files.
struct SilenceCacheManifest: Codable, Equatable {
    let format: Int
    let createdAt: Date
    let osBuild: String
    let language: String
    let generatorVersion: Int
    /// Length the cached bytes were generated at. Optional so a manifest from
    /// before the slider existed still decodes; a missing value is treated as
    /// the shipped default.
    let silenceSeconds: Double?
    /// Whether these bytes are the fixed bundled shortest files rather than
    /// generated ones. Optional so an older manifest still decodes; a missing
    /// value means generated. Recorded because the two modes write different
    /// files: a locked run must never write bytes from the mode the user just
    /// switched away from, so a mismatch is rebuilt before the cache is read.
    let bundled: Bool?
    /// Which of the three lengths these bytes were written for. Optional so a
    /// manifest from a beta build (which had a slider and no mode) still
    /// decodes; a missing value makes the cache unusable rather than guessed at,
    /// because a 1 s file from the slider era is not "equal to the original".
    let mode: String?
    let entries: [SilenceCacheEntry]
}

/// A validated cache, ready to write.
struct SilenceCacheSnapshot {
    let tones: [AirliftToneFile]
    let createdAt: Date
}

/// Why the cache cannot be used. Every case maps to one sentence the Shortcut
/// result can carry, so a failed background run explains itself instead of
/// just saying "failed".
enum SilenceCacheFailure: Equatable {
    /// The app has never completed a silence run on this device.
    case missing
    /// iOS may have rebuilt the tones since the cache was written.
    case environmentChanged(String)
    /// A required tone has no cached file.
    case incomplete(String)
    /// The manifest or a cached file does not match its recorded hash.
    case damaged(String)

    var message: String {
        switch self {
        case .missing:
            return String(localized: "not generated yet")
        case .environmentChanged(let detail):
            return detail
        case .incomplete(let name):
            return String(format: String(localized: "missing %@"), name)
        case .damaged(let name):
            return String(format: String(localized: "damaged: %@"), name)
        }
    }
}

enum SilenceCacheState {
    case ready(SilenceCacheSnapshot)
    case unusable(SilenceCacheFailure)
}

/// What the app shows about the cache.
///
/// The UI needs a one-line answer to "can a locked-screen run work right now",
/// and until this existed the only way to find out was to run the action and
/// read the log — which is exactly what a user cannot do on a phone.
enum SilenceCacheSummary: Equatable {
    /// No run has ever completed on this device.
    case missing
    /// Usable, with the age of the bytes that would be written.
    case ready(files: Int, createdAt: Date)
    /// Present but unusable, with the reason in user-facing words.
    case stale(String)

    var isReady: Bool {
        if case .ready = self { return true }
        return false
    }
}

/// Files live in Application Support rather than Documents: they are derived
/// data, they must not show up next to the user's backups, and they must not
/// be mistaken for one.
enum SilenceCache {

    /// Bump when the generator's output for the same input changes. It is part
    /// of the validity key, so an old cache is never written by new code.
    /// v2: the generator accepts a target duration (the silence-length slider).
    /// v3: the manifest records which of the three lengths the bytes were built
    /// for; switching mode must invalidate a cache written for another one.
    static let generatorVersion = 3

    private static let formatVersion = 1
    private static let manifestName = "manifest.json"

    private static var directory: URL {
        let base = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        )[0]
        return base.appendingPathComponent("ToneZeroSilenceCache", isDirectory: true)
    }

    /// The two values that decide whether iOS could have rebuilt the tones
    /// since the cache was written: an OS update and a system language change
    /// both make iOS regenerate them. The app's own version is not part of the
    /// key — `generatorVersion` covers the code instead, so an ordinary app
    /// update does not force a foreground run.
    private static var currentEnvironment: (build: String, language: String) {
        let build = SystemCompatibility.currentBuild
            ?? SystemCompatibility.currentVersionDescription
        // `preferredLanguages` follows a per-app language override as well as
        // the system one. That can invalidate the cache without a rebuild;
        // the cost is one foreground run, so it errs on the safe side.
        let language = Locale.preferredLanguages.first ?? "en"
        return (build, language)
    }

    // MARK: - Writing

    /// Saves the silence that was just written to the device.
    ///
    /// `tones` is `(name, silence, sourceHash, originalSeconds)`; `sourceHash`
    /// is empty when the slot was already silent, because there is no original
    /// to compare against. The caller in `CallRecordingToneService` saves every
    /// slot or none, so a gap should never be written here — `load` still
    /// reports one as incomplete, because a cache left by an older build may
    /// have it.
    static func save(
        tones: [(name: String, silence: Data, sourceHash: String?, originalSeconds: Double?)]
    ) throws {
        guard !tones.isEmpty else { return }
        try write(
            tones: tones,
            mode: SilenceDuration.mode,
            createdAt: Date()
        )
    }

    /// Writes the files and the manifest. Shared by a full run (`save`) and by
    /// the on-device rebuild (`rebuildIfNeeded`), so both always produce a
    /// manifest that agrees with the bytes next to it.
    private static func write(
        tones: [(name: String, silence: Data, sourceHash: String?, originalSeconds: Double?)],
        mode: SilenceMode,
        createdAt: Date
    ) throws {
        guard !tones.isEmpty else { return }
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)

        let environment = currentEnvironment
        var entries: [SilenceCacheEntry] = []
        for tone in tones {
            let url = directory.appendingPathComponent(tone.name)
            try tone.silence.write(to: url, options: .atomic)
            entries.append(
                SilenceCacheEntry(
                    name: tone.name,
                    silenceHash: SilenceGenerator.sha256(tone.silence),
                    silenceBytes: tone.silence.count,
                    sourceHash: tone.sourceHash ?? "",
                    originalSeconds: tone.originalSeconds
                )
            )
        }

        let manifest = SilenceCacheManifest(
            format: formatVersion,
            createdAt: createdAt,
            osBuild: environment.build,
            language: environment.language,
            generatorVersion: generatorVersion,
            silenceSeconds: SilenceDuration.seconds,
            bundled: mode == .bundled,
            mode: mode.rawValue,
            entries: entries
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(manifest)
            .write(to: directory.appendingPathComponent(manifestName), options: .atomic)

        prune(keeping: Set(entries.map(\.name)))
    }

    /// Drops cached files the manifest no longer mentions, so a tone that
    /// stopped existing on a new iOS release cannot leave a stale file behind.
    private static func prune(keeping names: Set<String>) {
        let fm = FileManager.default
        guard let contents = try? fm.contentsOfDirectory(atPath: directory.path) else { return }
        for name in contents where name != manifestName && !names.contains(name) {
            try? fm.removeItem(at: directory.appendingPathComponent(name))
        }
    }

    // MARK: - Re-lengthing on the device

    /// What `rebuildIfNeeded` did.
    enum RebuildOutcome: Equatable {
        /// The cache already matches the selected settings, or none exists.
        case notNeeded
        /// The bytes were regenerated at the selected length or mode.
        case rebuilt(files: Int)
        /// The cache is there but could not follow the settings. The caller
        /// reports the reason; the next unlocked run rebuilds it from the
        /// device instead.
        case failed(String)
    }

    /// Brings the cached bytes to the settings the user has now.
    ///
    /// Why this exists: the cache is only usable while its recorded length
    /// matches the slider, so the old behaviour — invalidate on a length
    /// change — turned every slider move into "quick mode unavailable until you
    /// silence again with the screen unlocked". That is backwards: the phone
    /// holds three silent files whose codec, sample rate and channels are
    /// already known to be accepted, and only their length has to change.
    ///
    /// Regenerating from the cached file itself is enough *because the
    /// generator only uses its input as a format template* — every sample it
    /// encodes is zero. So this is a purely local operation: no device session,
    /// no read, no tunnel. It is the same work a full run does minus the round
    /// trips.
    ///
    /// `bundledTones` supplies the fixed bytes for the shortest mode. The
    /// per-tone ceiling comes from `originalSeconds` in the manifest; a cache
    /// written before that field existed borrows the lengths from
    /// `fallbackOriginals`, and if those are gone too it keeps the length it
    /// already has rather than guessing something longer.
    static func rebuildIfNeeded(
        mode: SilenceMode,
        bundledTones: [String: Data],
        fallbackOriginals: () -> [String: Double]
    ) -> RebuildOutcome {
        let manifestURL = directory.appendingPathComponent(manifestName)
        guard let raw = try? Data(contentsOf: manifestURL) else { return .notNeeded }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let manifest = try? decoder.decode(SilenceCacheManifest.self, from: raw) else {
            return .failed("unreadable manifest")
        }
        // A cache this build cannot trust must not be rewritten by guesswork:
        // after a system update the originals may have a new format, and only
        // a real read can learn it.
        guard manifest.format == formatVersion,
              manifest.generatorVersion == generatorVersion else {
            return .failed("generator changed")
        }
        let environment = currentEnvironment
        guard manifest.osBuild == environment.build else { return .failed("system updated") }
        guard manifest.language == environment.language else { return .failed("language changed") }
        guard !manifest.entries.isEmpty else { return .notNeeded }

        // A manifest from the slider builds records no mode. Its bytes were
        // generated at a slider value, so they are not a valid `original`
        // state even when the recorded length looks like it; rebuilding once
        // is what makes the migration land on the right bytes.
        let recorded = manifest.mode.flatMap(SilenceMode.init(rawValue:))
        if recorded == mode { return .notNeeded }

        var originals: [String: Double]?
        var rebuilt: [(name: String, silence: Data, sourceHash: String?, originalSeconds: Double?)] = []
        for entry in manifest.entries {
            let ext = (entry.name as NSString).pathExtension
            let target: Double?
            switch mode {
            case .bundled:
                target = nil
            case .generated:
                target = SilenceDuration.minimum
            case .original:
                // The original's own length, from the manifest when it was
                // recorded, else from the backup folder. With neither, the
                // cached file's length is *not* a safe stand-in: it may itself
                // be a 0.04 s file from the other mode, and regenerating from
                // it would "restore" the wrong length. Refusing leaves the old
                // cache intact and lets the next unlocked run read the tones.
                var known = entry.originalSeconds
                if known == nil {
                    if originals == nil { originals = fallbackOriginals() }
                    known = originals?[entry.name]
                }
                guard let known else {
                    return .failed("original length unknown for \(entry.name)")
                }
                target = known
            }

            let bytes: Data
            if mode == .bundled {
                guard let bundled = bundledTones[entry.name], !bundled.isEmpty else {
                    return .failed("bundled bytes missing for \(entry.name)")
                }
                bytes = bundled
            } else {
                guard let template = try? Data(
                    contentsOf: directory.appendingPathComponent(entry.name)
                ) else {
                    return .failed("missing \(entry.name)")
                }
                do {
                    bytes = try SilenceGenerator.generateSilence(
                        matching: template, pathExtension: ext, targetDuration: target)
                } catch {
                    return .failed("\(entry.name): \(error.localizedDescription)")
                }
                // The generator verifies format, rate and channels itself; a
                // length that overshot its own target would still be silent and
                // still write, so it is checked here before it is kept.
                if let target,
                   let produced = duration(ofBytes: bytes, pathExtension: ext),
                   abs(produced - target) > 0.15 {
                    return .failed(
                        "\(entry.name): \(String(format: "%.3f", produced)) s for "
                        + "\(String(format: "%.2f", target)) s"
                    )
                }
            }
            rebuilt.append((entry.name, bytes, entry.sourceHash, entry.originalSeconds))
        }

        do {
            // createdAt is kept: it dates the run that proved these settings
            // work on this device, which is what the age is read for.
            try write(
                tones: rebuilt, mode: mode,
                createdAt: manifest.createdAt)
        } catch {
            return .failed(error.localizedDescription)
        }
        return .rebuilt(files: rebuilt.count)
    }

    /// Length of a file in the cache, measured rather than assumed.
    private static func duration(of name: String) -> Double? {
        let url = directory.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path),
              case .success(let spec) = SilenceGenerator.probe(url: url),
              spec.duration > 0 else { return nil }
        return spec.duration
    }

    /// Length of a tone held in memory.
    private static func duration(ofBytes data: Data, pathExtension ext: String) -> Double? {
        guard case .success(let spec) = SilenceGenerator.probe(data, pathExtension: ext),
              spec.duration > 0 else { return nil }
        return spec.duration
    }

    // MARK: - Reading

    /// Loads and validates the cache.
    ///
    /// `requiredNames` are the tones without which a write must not happen;
    /// an optional tone may be absent. `allowedNames` keeps a manifest written
    /// by an older build from pushing a file name this build no longer manages
    /// into the system folder. The check is entirely local — three small files,
    /// three hashes — so it costs no device round trip.
    static func load(requiredNames: [String], allowedNames: Set<String>) -> SilenceCacheState {
        let fm = FileManager.default
        let manifestURL = directory.appendingPathComponent(manifestName)
        guard fm.fileExists(atPath: manifestURL.path) else {
            return .unusable(.missing)
        }

        let manifest: SilenceCacheManifest
        do {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            manifest = try decoder.decode(
                SilenceCacheManifest.self, from: Data(contentsOf: manifestURL)
            )
        } catch {
            return .unusable(.damaged(manifestName))
        }

        guard manifest.format == formatVersion,
              manifest.generatorVersion == generatorVersion else {
            return .unusable(.environmentChanged(String(localized: "the app's silence generator changed")))
        }

        let environment = currentEnvironment
        if manifest.osBuild != environment.build {
            return .unusable(.environmentChanged(String(localized: "the system was updated")))
        }
        if manifest.language != environment.language {
            return .unusable(.environmentChanged(String(localized: "the system language changed")))
        }
        // Which of the three lengths these bytes stand for. Comparing the mode
        // rather than a number covers all three at once, and a manifest from a
        // slider build records nothing here — those bytes were generated at a
        // slider value, so they match none of the three and must be rebuilt.
        guard let recorded = manifest.mode.flatMap(SilenceMode.init(rawValue:)),
              recorded == SilenceDuration.mode else {
            return .unusable(.environmentChanged(String(localized: "the silence setting changed")))
        }

        var byName: [String: SilenceCacheEntry] = [:]
        for entry in manifest.entries {
            byName[entry.name] = entry
        }

        // Every tone the manifest knows about is written, not just the required
        // ones: the full run wrote all of them, and a leftover audible tone is
        // exactly what this action exists to remove. A file that no longer
        // matches its hash is dropped when it is optional and fatal when it is
        // not — a partial silence reported as success would be a lie.
        var tones: [AirliftToneFile] = []
        for entry in manifest.entries {
            guard allowedNames.contains(entry.name) else { continue }
            guard let data = try? Data(contentsOf: directory.appendingPathComponent(entry.name)) else {
                if requiredNames.contains(entry.name) {
                    return .unusable(.incomplete(entry.name))
                }
                continue
            }
            guard data.count == entry.silenceBytes,
                  SilenceGenerator.sha256(data) == entry.silenceHash else {
                if requiredNames.contains(entry.name) {
                    return .unusable(.damaged(entry.name))
                }
                continue
            }
            tones.append(AirliftToneFile(name: entry.name, data: data))
        }
        for name in requiredNames where byName[name] == nil {
            return .unusable(.incomplete(name))
        }
        guard !tones.isEmpty else { return .unusable(.incomplete(requiredNames.first ?? "tones")) }

        return .ready(SilenceCacheSnapshot(tones: tones, createdAt: manifest.createdAt))
    }

    static func clear() {
        try? FileManager.default.removeItem(at: directory)
    }

    /// Exposed so the diagnostics screen can say where the bytes are. The
    /// folder is deliberately outside Documents: it is rebuilt data, not a
    /// user file, and it must never be mistaken for the original backup.
    static var directoryPath: String { directory.path }

    // MARK: - Status

    /// A display-only view of the cache.
    ///
    /// It reads the manifest and recomputes the environment key, but does not
    /// hash the tone files: the main screen calls this on every refresh, and
    /// hashing three files to draw one line would be wasteful. `load` remains
    /// the authority at write time, so this can only ever under-promise.
    static func summary() -> SilenceCacheSummary {
        let manifestURL = directory.appendingPathComponent(manifestName)
        guard let data = try? Data(contentsOf: manifestURL) else {
            return .missing
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let manifest = try? decoder.decode(SilenceCacheManifest.self, from: data) else {
            return .stale(String(localized: "unreadable"))
        }
        guard manifest.format == formatVersion,
              manifest.generatorVersion == generatorVersion else {
            return .stale(String(localized: "the app's silence generator changed"))
        }
        let environment = currentEnvironment
        if manifest.osBuild != environment.build {
            return .stale(String(localized: "the system was updated"))
        }
        if manifest.language != environment.language {
            return .stale(String(localized: "the system language changed"))
        }
        guard let recorded = manifest.mode.flatMap(SilenceMode.init(rawValue:)),
              recorded == SilenceDuration.mode else {
            return .stale(String(localized: "the silence setting changed"))
        }
        return .ready(files: manifest.entries.count, createdAt: manifest.createdAt)
    }

    // MARK: - Journal

    /// One log line with the cache's age and key, written on launch so an
    /// exported log explains why a background run did or did not use it.
    static func describe() -> String {
        let manifestURL = directory.appendingPathComponent(manifestName)
        guard let data = try? Data(contentsOf: manifestURL) else {
            return "silence cache: none"
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let manifest = try? decoder.decode(SilenceCacheManifest.self, from: data) else {
            return "silence cache: unreadable"
        }
        let age = Int(Date().timeIntervalSince(manifest.createdAt) / 60)
        let length = manifest.silenceSeconds.map { String(format: "%.2f", $0) } ?? "default"
        let mode = manifest.mode ?? "slider-era"
        return "silence cache: \(manifest.entries.count) tones, \(age) min old, "
            + "os=\(manifest.osBuild), lang=\(manifest.language), gen=\(manifest.generatorVersion), "
            + "mode=\(mode), length=\(length)s"
    }
}
