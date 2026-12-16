//
//  SilenceCache.swift
//  ToneZero
//
//  Read-only facade over the domain silence cache.
//
//  The cache itself — writing the manifest, rebuilding for a new mode or
//  environment, validating the bytes — lives in `ToneCore.SilenceCache`.
//  This file only supplies the app's directory/environment and exposes the
//  three things the UI still needs: a summary badge, clearing, and the launch
//  log line. It used to carry a second, full copy of the cache implementation
//  (save/rebuild/load) that nothing called — a second write path waiting to
//  drift from the domain one.
//

import Foundation
import ToneCore

enum SilenceCache {
    /// Files live in Application Support rather than Documents: they are
    /// derived data and must not sit next to the user's backups.
    private static var directory: URL {
        let base = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        )[0]
        return base.appendingPathComponent("ToneZeroSilenceCache", isDirectory: true)
    }

    /// The single configuration every cache consumer shares — the use-case
    /// port and this summary facade must point at the same folder/key.
    static var configuration: SilenceCacheConfiguration {
        let build = SystemCompatibility.currentBuild
            ?? SystemCompatibility.currentVersionDescription
        let language = Locale.preferredLanguages.first ?? "en"
        return SilenceCacheConfiguration(
            directory: directory,
            environment: SilenceCacheEnvironment(build: build, language: language),
            mode: SilenceDuration.mode,
            modeSeconds: SilenceDuration.seconds
        )
    }

    private static var cache: ToneCore.SilenceCache {
        ToneCore.SilenceCache(configuration: configuration)
    }

    /// Display-only view for the Settings badge. Never hashes the tone files.
    static func summary() -> ToneCore.SilenceCacheSummary {
        cache.summary()
    }

    static func clear() {
        cache.clear()
    }

    /// One log line written on launch so an exported log explains why a
    /// locked-screen run did or did not reuse the cache.
    static func describe() -> String {
        cache.describe()
    }
}
