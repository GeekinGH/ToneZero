//
//  ToneOperations.swift
//  ToneZero
//
//  The application façade the UI calls. Each method runs one use case against
//  the remembered route and returns a structured result; it never touches the
//  device directly, never probes, and never composes a localized sentence.
//  This is the seam that moves business execution off the legacy 2.1.6 service
//  and onto the tested use-case layer.
//

import Foundation
import ToneAccess
import ToneCore
import ToneUseCases

@MainActor
final class ToneOperations {
    private let accessProvider: RouteAccessProvider
    private let settings: CompositionSettings
    private let services: DomainSilenceService
    private let backup: AppBackupStore
    private let cache: AppSilenceCache
    private let status: AppStatusReporter
    /// Shares the coordinator's FIFO chain: a Shortcut, a home tap and a
    /// settings channel test must never interleave two tone sessions.
    private let serial: SerialExecutor
    /// Whether the paired channel's OS window is still open. Only the paired
    /// route consults it; the direct route is never gated by version.
    private let pairedChannelAvailable: @Sendable () -> Bool
    /// Whether the paired route's Wi-Fi + loopback tunnel are up. Without
    /// them the native dial spends its ~18 s budget before reporting
    /// `tunnelDown`, so every operation on that route fails fast instead.
    private let pairedTransportReady: @Sendable () -> Bool

    init(
        accessProvider: RouteAccessProvider,
        settings: CompositionSettings,
        services: DomainSilenceService,
        backup: AppBackupStore,
        cache: AppSilenceCache,
        status: AppStatusReporter,
        serial: SerialExecutor,
        pairedChannelAvailable: @escaping @Sendable () -> Bool = { true },
        pairedTransportReady: @escaping @Sendable () -> Bool = { true }
    ) {
        self.accessProvider = accessProvider
        self.settings = settings
        self.services = services
        self.backup = backup
        self.cache = cache
        self.status = status
        self.serial = serial
        self.pairedChannelAvailable = pairedChannelAvailable
        self.pairedTransportReady = pairedTransportReady
    }

    /// Runs one device operation on the shared serial chain.
    private func serialized(
        _ body: @escaping @MainActor () async -> UseCaseResult
    ) async -> UseCaseResult {
        do {
            return try await serial.run { await body() }
        } catch {
            diagnostics.record(.init(operation: "serial", detail: "\(error)"))
            return .failed("writeFailed")
        }
    }

    // MARK: - Business operations

    @discardableResult
    func backupOriginals() async -> UseCaseResult {
        guard let access = usableAccess() else { return .failed(routeFailureCode()) }
        return await serialized {
            await BackupOriginalTones().run(
                files: self.files, access: access, services: self.services,
                backup: self.backup, probe: self.snapshot, diagnostics: self.diagnostics
            )
        }
    }

    @discardableResult
    func applySilence() async -> UseCaseResult {
        guard let access = usableAccess() else { return .failed(routeFailureCode()) }
        return await serialized {
            await ApplySilence().run(
                files: self.files, access: access, services: self.services,
                backup: self.backup, cache: self.cache, settings: self.settings,
                status: self.status, probe: self.snapshot, diagnostics: self.diagnostics
            )
        }
    }

    /// Locked-screen fast path: one write from the cached silence, no read.
    /// Used by the background Shortcut; it never falls back to a full run.
    @discardableResult
    func applyCachedSilence() async -> UseCaseResult {
        guard let access = usableAccess() else { return .failed(routeFailureCode()) }
        return await serialized {
            await ApplyCachedSilence().run(
                files: self.files, access: access, backup: self.backup, cache: self.cache,
                settings: self.settings, status: self.status, probe: self.snapshot,
                diagnostics: self.diagnostics
            )
        }
    }

    @discardableResult
    func restoreOriginals() async -> UseCaseResult {
        guard let access = usableAccess() else { return .failed(routeFailureCode()) }
        return await serialized {
            await RestoreOriginal().run(
                files: self.files, access: access, services: self.services,
                backup: self.backup, settings: self.settings, status: self.status,
                probe: self.snapshot, diagnostics: self.diagnostics
            )
        }
    }

    @discardableResult
    func verifyStatus() async -> UseCaseResult {
        guard let access = usableAccess() else { return .failed(routeFailureCode()) }
        return await serialized {
            let verdict = await VerifyToneStatus().run(
                files: self.files, access: access, services: self.services,
                status: self.status, probe: self.snapshot, diagnostics: self.diagnostics
            )
            // The verdict updates the status journal; translate it to a result
            // the home card can show, carrying the measured peaks so the
            // readout can say how loud the loudest sample actually was.
            switch verdict.kind {
            case .silenced:
                return .performed(
                    "verifiedSilent", metrics: verdict.metrics,
                    loudestPeak: verdict.loudestPeak, checkedCount: verdict.filesChecked
                )
            case .audible:
                return .performed(
                    "foundAudible", affected: verdict.audibleFiles, metrics: verdict.metrics,
                    checkedCount: verdict.filesChecked
                )
            case .partial:
                return .performed(
                    "partialEvidence", affected: verdict.unmeasuredFiles, metrics: verdict.metrics,
                    checkedCount: verdict.filesChecked
                )
            case .unreadable: return .failed("probeUnavailable")
            }
        }
    }

    @discardableResult
    func repair(file: ToneFile) async -> UseCaseResult {
        guard let access = usableAccess() else { return .failed(routeFailureCode()) }
        let backedUp = backup.loadAll()
        guard let index = files.firstIndex(of: file), backedUp.indices.contains(index) else {
            return .failed("noBackup")
        }
        return await serialized {
            let outcome = await RepairTone().run(
                file: file, backedUpData: backedUp[index],
                settings: self.settings, access: access, probe: self.snapshot,
                diagnostics: self.diagnostics
            )
            switch outcome {
            case .restoredFromBackup: return .performed("repaired")
            case .noBackup: return .failed("noBackup")
            case .writeBackFailed: return .failed("writeFailed")
            }
        }
    }

    /// Bring the derived silence cache in line with the current settings.
    @discardableResult
    func followSettings() async -> UseCaseResult {
        await serialized {
            let result = FollowSilenceSettings().run(
                files: self.files, backup: self.backup, cache: self.cache,
                services: self.services, settings: self.settings, diagnostics: self.diagnostics
            )
            return .performed("followSettings:\(result.kind.rawValue)", affected: [result.reason])
        }
    }

    /// Reads the current system tones for the backup preview. One nil per slot
    /// that could not be read; the caller decides what to show.
    func readTones() async -> [Data?] {
        guard let access = usableAccess() else {
            return Array(repeating: nil, count: files.count)
        }
        let targetFiles = self.files
        do {
            return try await serial.run {
                let read = (try? await access.read(targetFiles)) ?? [:]
                return targetFiles.map { read[$0.name] }
            }
        } catch {
            return Array(repeating: nil, count: files.count)
        }
    }

    // MARK: - Helpers

    private var files: [ToneFile] { ToneFileCatalog.standard }
    private var snapshot: AccessSnapshot { accessProvider.snapshot() }

    /// The adapter for the remembered route, only when the snapshot is usable
    /// and the route is not blocked by the OS. A failed or closed route is a
    /// hard stop reported back, never a fallback to the other channel.
    private func usableAccess() -> (any ToneAccess)? {
        let snap = snapshot
        guard snap.isUsable else { return nil }
        if snap.route == .airlift, !pairedChannelAvailable() { return nil }
        if snap.route == .airlift, !pairedTransportReady() { return nil }
        return try? accessProvider.access(for: snap.route)
    }

    /// A stable code explaining why `usableAccess()` returned nil. The only
    /// route-blocked case is a paired route on an iOS release where Apple has
    /// closed AirTraffic; the direct route is decided by its own probe.
    private func routeFailureCode() -> String {
        let snap = snapshot
        if !snap.isUsable { return "routeUnavailable" }
        if snap.route == .airlift, !pairedChannelAvailable() { return "pairedChannelClosed" }
        if snap.route == .airlift, !pairedTransportReady() {
            diagnostics.record(.init(operation: "route", detail: "blocked:tunnelDown"))
            return "tunnelDown"
        }
        return "routeUnavailable"
    }

    private var diagnostics: CompositionDiagnostics { CompositionDiagnostics() }
}
