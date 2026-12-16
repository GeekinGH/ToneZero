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

    /// Display view for the Home and Settings rows. Validates the cached
    /// bytes as well as the manifest so the badge cannot read "ready" while
    /// the quick path (`AppSilenceCache.isReady`) would refuse, e.g. after a
    /// cached file was removed or damaged.
    static func summary() -> ToneCore.SilenceCacheSummary {
        let cache = ToneCore.SilenceCache(configuration: configuration)
        let required = ToneFileCatalog.standard.filter { !$0.optional }.map(\.name)
        let allowed = Set(ToneFileCatalog.standard.map(\.name))
        return cache.validatedSummary(requiredNames: required, allowedNames: allowed)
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
