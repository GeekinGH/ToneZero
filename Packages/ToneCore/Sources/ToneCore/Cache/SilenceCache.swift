//
//  SilenceCache.swift
//  ToneCore
//
//  A per-device cache of the silence this app already produced.
//
//  Why this exists: every device operation is a fresh lockdown session, and a
//  read is worse than a write because it moves the tone out of its folder and
//  has to put it back. A full silence run is seven round trips, which is long
//  enough that the app had to run in the foreground — and a locked device
//  refuses to bring an app to the foreground.
//
//  The bytes do not change between runs. This cache keeps the exact three
//  files that made *this* device silent, so a later run can write them in one
//  round trip without reading anything. That is the only way the silence
//  action can finish inside a background budget.
//
//  Domain layer: the cache logic is pure Foundation over injected values.
//  Directory, OS environment and selected mode come from the platform layer,
//  so nothing here imports UIKit or reads UserDefaults.
//

import Foundation

/// A cached tone, decoupled from the Airlift transport type.
public struct SilenceCacheTone: Sendable, Equatable {
    public let name: String
    public let data: Data

    public init(name: String, data: Data) {
        self.name = name
        self.data = data
    }
}

/// The two values that decide whether iOS could have rebuilt the tones since
/// the cache was written: an OS update and a system language change.
public struct SilenceCacheEnvironment: Sendable, Equatable {
    public let build: String
    public let language: String

    public init(build: String, language: String) {
        self.build = build
        self.language = language
    }
}

/// Platform-provided values the cache needs. Constructed by the app layer;
/// the domain never reaches for a preference, a device or a system path.
public struct SilenceCacheConfiguration: Sendable {
    public let directory: URL
    public let environment: SilenceCacheEnvironment
    public let mode: SilenceMode
    /// Length label for the current mode (from `SilenceDuration.seconds`).
    public let modeSeconds: Double

    public init(
        directory: URL,
        environment: SilenceCacheEnvironment,
        mode: SilenceMode,
        modeSeconds: Double
    ) {
        self.directory = directory
        self.environment = environment
        self.mode = mode
        self.modeSeconds = modeSeconds
    }
}

/// One tone in the cache.
public struct SilenceCacheEntry: Codable, Equatable, Sendable {
    public let name: String
    public let silenceHash: String
    public let silenceBytes: Int
    /// Hash of the original this silence replaced. Empty when the slot was
    /// already silent before the cache was written.
    public let sourceHash: String
    /// Length of the original this silence stands in for.
    public let originalSeconds: Double?

    public init(
        name: String,
        silenceHash: String,
        silenceBytes: Int,
        sourceHash: String,
        originalSeconds: Double?
    ) {
        self.name = name
        self.silenceHash = silenceHash
        self.silenceBytes = silenceBytes
        self.sourceHash = sourceHash
        self.originalSeconds = originalSeconds
    }
}

/// The manifest written next to the cached files.
public struct SilenceCacheManifest: Codable, Equatable, Sendable {
    public let format: Int
    public let createdAt: Date
    public let osBuild: String
    public let language: String
    public let generatorVersion: Int
    public let silenceSeconds: Double?
    public let bundled: Bool?
    /// Which of the three lengths these bytes were written for. A missing
    /// value means a slider-era manifest, which must be rebuilt rather than
    /// guessed at.
    public let mode: String?
    public let entries: [SilenceCacheEntry]

    public init(
        format: Int,
        createdAt: Date,
        osBuild: String,
        language: String,
        generatorVersion: Int,
        silenceSeconds: Double?,
        bundled: Bool?,
        mode: String?,
        entries: [SilenceCacheEntry]
    ) {
        self.format = format
        self.createdAt = createdAt
        self.osBuild = osBuild
        self.language = language
        self.generatorVersion = generatorVersion
        self.silenceSeconds = silenceSeconds
        self.bundled = bundled
        self.mode = mode
        self.entries = entries
    }
}

/// A validated cache, ready to write.
public struct SilenceCacheSnapshot: Sendable {
    public let tones: [SilenceCacheTone]
    public let createdAt: Date

    public init(tones: [SilenceCacheTone], createdAt: Date) {
        self.tones = tones
        self.createdAt = createdAt
    }
}

/// Why the cache cannot be used. Structured causes; the UI localizes them.
public enum SilenceCacheFailure: Equatable, Sendable {
    case missing
    case environmentChanged(String)
    case incomplete(String)
    case damaged(String)

    public var cause: String {
        switch self {
        case .missing: return "notGenerated"
        case .environmentChanged(let detail): return detail
        case .incomplete(let name): return "missing:\(name)"
        case .damaged(let name): return "damaged:\(name)"
        }
    }
}

public enum SilenceCacheState: Sendable {
    case ready(SilenceCacheSnapshot)
    case unusable(SilenceCacheFailure)
}

/// What the app shows about the cache.
public enum SilenceCacheSummary: Equatable, Sendable {
    case missing
    case ready(files: Int, createdAt: Date)
    case stale(String)

    public var isReady: Bool {
        if case .ready = self { return true }
        return false
    }
}

public struct SilenceCache: Sendable {
    /// Bump when the generator's output for the same input changes.
    /// v2: the generator accepts a target duration.
    /// v3: the manifest records which of the three lengths the bytes were built for.
    public static let generatorVersion = 3

    private static let formatVersion = 1
    private static let manifestName = "manifest.json"

    public let configuration: SilenceCacheConfiguration

    public init(configuration: SilenceCacheConfiguration) {
        self.configuration = configuration
    }

    private var directory: URL { configuration.directory }
    private var environment: SilenceCacheEnvironment { configuration.environment }

    // MARK: - Writing

    /// Saves the silence that was just written to the device.
    public func save(
        tones: [(name: String, silence: Data, sourceHash: String?, originalSeconds: Double?)]
    ) throws {
        guard !tones.isEmpty else { return }
        try write(
            tones: tones,
            mode: configuration.mode,
            createdAt: Date()
        )
    }

    private func write(
        tones: [(name: String, silence: Data, sourceHash: String?, originalSeconds: Double?)],
        mode: SilenceMode,
        createdAt: Date
    ) throws {
        guard !tones.isEmpty else { return }
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)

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
            format: Self.formatVersion,
            createdAt: createdAt,
            osBuild: environment.build,
            language: environment.language,
            generatorVersion: Self.generatorVersion,
            silenceSeconds: configuration.modeSeconds,
            bundled: mode == .bundled,
            mode: mode.rawValue,
            entries: entries
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(manifest)
            .write(to: directory.appendingPathComponent(Self.manifestName), options: .atomic)

        prune(keeping: Set(entries.map(\.name)))
    }

    /// Drops cached files the manifest no longer mentions.
    private func prune(keeping names: Set<String>) {
        let fm = FileManager.default
        guard let contents = try? fm.contentsOfDirectory(atPath: directory.path) else { return }
        for name in contents where name != Self.manifestName && !names.contains(name) {
            try? fm.removeItem(at: directory.appendingPathComponent(name))
        }
    }

    // MARK: - Reading

    /// Why a manifest cannot be used in this configuration, ignoring the
    /// cached tone bytes themselves. Returns nil when format, generator,
    /// system build, language and selected mode all agree.
    private func manifestMismatch(_ manifest: SilenceCacheManifest) -> String? {
        guard manifest.format == Self.formatVersion,
              manifest.generatorVersion == Self.generatorVersion else {
            return "generatorChanged"
        }
        if manifest.osBuild != environment.build { return "systemUpdated" }
        if manifest.language != environment.language { return "languageChanged" }
        guard let recorded = manifest.mode.flatMap(SilenceMode.init(rawValue:)),
              recorded == configuration.mode else {
            return "silenceSettingChanged"
        }
        return nil
    }

    /// Loads and validates the cache. Pure hash and manifest checks; no device
    /// session, no XPC, no tunnel.
    public func load(requiredNames: [String], allowedNames: Set<String>) -> SilenceCacheState {
        let fm = FileManager.default
        let manifestURL = directory.appendingPathComponent(Self.manifestName)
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
            return .unusable(.damaged(Self.manifestName))
        }

        if let mismatch = manifestMismatch(manifest) {
            return .unusable(.environmentChanged(mismatch))
        }

        var byName: [String: SilenceCacheEntry] = [:]
        for entry in manifest.entries {
            byName[entry.name] = entry
        }

        var tones: [SilenceCacheTone] = []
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
            tones.append(SilenceCacheTone(name: entry.name, data: data))
        }
        for name in requiredNames where byName[name] == nil {
            return .unusable(.incomplete(name))
        }
        guard !tones.isEmpty else { return .unusable(.incomplete(requiredNames.first ?? "tones")) }

        return .ready(SilenceCacheSnapshot(tones: tones, createdAt: manifest.createdAt))
    }

    public func clear() {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: - Status

    /// Display-only view. Reads the manifest and recomputes the environment key
    /// but does not hash the tone files — that stays the authority of `load`.
    public func summary() -> SilenceCacheSummary {
        let manifestURL = directory.appendingPathComponent(Self.manifestName)
        guard let data = try? Data(contentsOf: manifestURL) else {
            return .missing
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let manifest = try? decoder.decode(SilenceCacheManifest.self, from: data) else {
            return .stale("unreadable")
        }
        if let mismatch = manifestMismatch(manifest) {
            return .stale(mismatch)
        }
        return .ready(files: manifest.entries.count, createdAt: manifest.createdAt)
    }

    /// Display summary that also checks the cached files, so a display state
    /// cannot claim "ready" when the quick path (`load`) would refuse.
    public func validatedSummary(
        requiredNames: [String],
        allowedNames: Set<String>
    ) -> SilenceCacheSummary {
        switch load(requiredNames: requiredNames, allowedNames: allowedNames) {
        case .ready(let snapshot):
            return .ready(files: snapshot.tones.count, createdAt: snapshot.createdAt)
        case .unusable(.missing):
            return .missing
        case .unusable(let failure):
            return .stale(failure.cause)
        }
    }

    /// One log line with the cache's age, key and whether it currently passes
    /// the manifest checks for the selected setting. `selected=` is the live
    /// mode; when it differs from `mode=` a quick run will refuse with
    /// `silenceSettingChanged`, which used to be impossible to tell apart from
    /// a missing or damaged cache in the exported log.
    public func describe() -> String {
        let selected = configuration.mode.rawValue
        let manifestURL = directory.appendingPathComponent(Self.manifestName)
        guard let data = try? Data(contentsOf: manifestURL) else {
            return "silence cache: none, selected=\(selected)"
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let manifest = try? decoder.decode(SilenceCacheManifest.self, from: data) else {
            return "silence cache: unreadable, selected=\(selected)"
        }
        let age = Int(Date().timeIntervalSince(manifest.createdAt) / 60)
        let length = manifest.silenceSeconds.map { String(format: "%.2f", $0) } ?? "default"
        let mode = manifest.mode ?? "slider-era"
        let key = manifestMismatch(manifest) ?? "ok"
        return "silence cache: \(manifest.entries.count) tones, \(age) min old, "
            + "os=\(manifest.osBuild), lang=\(manifest.language), gen=\(manifest.generatorVersion), "
            + "mode=\(mode), length=\(length)s, selected=\(selected), key=\(key)"
    }
}
