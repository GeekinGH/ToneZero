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

    var cause: String {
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

    // MARK: - Re-lengthing

    public enum RebuildOutcome: Equatable, Sendable {
        case notNeeded
        case rebuilt(files: Int)
        case failed(String)
    }

    /// Brings the cached bytes to the selected mode. Purely local: the
    /// generator uses its input only as a format template, never as samples.
    public func rebuildIfNeeded(
        bundledTones: [String: Data],
        fallbackOriginals: () -> [String: Double]
    ) -> RebuildOutcome {
        let manifestURL = directory.appendingPathComponent(Self.manifestName)
        guard let raw = try? Data(contentsOf: manifestURL) else { return .notNeeded }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let manifest = try? decoder.decode(SilenceCacheManifest.self, from: raw) else {
            return .failed("unreadable manifest")
        }
        guard manifest.format == Self.formatVersion,
              manifest.generatorVersion == Self.generatorVersion else {
            return .failed("generator changed")
        }
        guard manifest.osBuild == environment.build else { return .failed("system updated") }
        guard manifest.language == environment.language else { return .failed("language changed") }
        guard !manifest.entries.isEmpty else { return .notNeeded }

        let mode = configuration.mode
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
            try write(tones: rebuilt, mode: mode, createdAt: manifest.createdAt)
        } catch {
            return .failed(error.localizedDescription)
        }
        return .rebuilt(files: rebuilt.count)
    }

    private func duration(ofBytes data: Data, pathExtension ext: String) -> Double? {
        guard case .success(let spec) = SilenceGenerator.probe(data, pathExtension: ext),
              spec.duration > 0 else { return nil }
        return spec.duration
    }

    // MARK: - Reading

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

        guard manifest.format == Self.formatVersion,
              manifest.generatorVersion == Self.generatorVersion else {
            return .unusable(.environmentChanged("generatorChanged"))
        }
        if manifest.osBuild != environment.build {
            return .unusable(.environmentChanged("systemUpdated"))
        }
        if manifest.language != environment.language {
            return .unusable(.environmentChanged("languageChanged"))
        }
        guard let recorded = manifest.mode.flatMap(SilenceMode.init(rawValue:)),
              recorded == configuration.mode else {
            return .unusable(.environmentChanged("silenceSettingChanged"))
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

    public var directoryPath: String { directory.path }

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
        guard manifest.format == Self.formatVersion,
              manifest.generatorVersion == Self.generatorVersion else {
            return .stale("generatorChanged")
        }
        if manifest.osBuild != environment.build {
            return .stale("systemUpdated")
        }
        if manifest.language != environment.language {
            return .stale("languageChanged")
        }
        guard let recorded = manifest.mode.flatMap(SilenceMode.init(rawValue:)),
              recorded == configuration.mode else {
            return .stale("silenceSettingChanged")
        }
        return .ready(files: manifest.entries.count, createdAt: manifest.createdAt)
    }

    /// One log line with the cache's age and key.
    public func describe() -> String {
        let manifestURL = directory.appendingPathComponent(Self.manifestName)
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
