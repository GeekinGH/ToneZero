//
//  VerifyToneStatus.swift
//  ToneUseCases
//
//  Manual read-and-measure. The verdict comes from the decoded waveform,
//  never from a byte comparison with generated silence. A partial read never
//  claims a verified silence.
//

import Foundation
import ToneCore

public struct ToneStatusVerdict: Sendable, Equatable {
    public enum Kind: String, Sendable, Equatable {
        case silenced
        case audible
        case partial
        case unreadable
    }

    public let kind: Kind
    /// Names of the audible tones, ordered by descending peak.
    public let audibleFiles: [String]
    /// Names of required tones that could not be measured.
    public let unmeasuredFiles: [String]
    public let filesChecked: Int
    /// Locale-independent peak labels keyed by file name, so the UI can show
    /// the measured waveform instead of only a verdict.
    public let metrics: [String: UseCaseResult.Metric]
    /// Loudest peak among all measured tones, including silent ones.
    public let loudestPeak: String?

    public init(
        kind: Kind,
        audibleFiles: [String] = [],
        unmeasuredFiles: [String] = [],
        filesChecked: Int = 0,
        metrics: [String: UseCaseResult.Metric] = [:],
        loudestPeak: String? = nil
    ) {
        self.kind = kind
        self.audibleFiles = audibleFiles
        self.unmeasuredFiles = unmeasuredFiles
        self.filesChecked = filesChecked
        self.metrics = metrics
        self.loudestPeak = loudestPeak
    }
}

public struct VerifyToneStatus: Sendable {

    public init() {}

    public func run(
        files: [ToneFile],
        access: any ToneAccess,
        services: SilenceServicing,
        status: StatusReporting,
        probe: AccessSnapshot,
        diagnostics: DiagnosticRecording
    ) async -> ToneStatusVerdict {
        guard probe.isUsable else {
            diagnostics.record(.init(operation: "verify", detail: probeCode(probe)))
            return ToneStatusVerdict(kind: .unreadable)
        }

        let read: [String: Data]
        do {
            read = try await access.read(files)
        } catch {
            diagnostics.record(.init(operation: "verify", detail: "readFailed"))
            return ToneStatusVerdict(kind: .unreadable)
        }
        let current = alignedRead(read, for: files)

        var audible: [(name: String, peak: Double)] = []
        var missingRequired: [String] = []
        var metrics: [String: UseCaseResult.Metric] = [:]
        var quietLoudest: (name: String, peak: Double)?
        var checked = 0

        for (index, file) in files.enumerated() {
            let data = current.indices.contains(index) ? current[index] : nil
            guard let data, !data.isEmpty else {
                if !file.optional { missingRequired.append(file.name) }
                continue
            }
            let dbfs = services.peakDBFS(data, pathExtension: file.originalExtension)
            let label = services.peakLabel(data, pathExtension: file.originalExtension)
            metrics[file.name] = UseCaseResult.Metric(peakLabel: label)
            // SilenceServicing returns false for undecodable data too, so an
            // unreadable file can never be counted as a quiet tone.
            if services.isSilent(data, pathExtension: file.originalExtension) {
                checked += 1
                if let dbfs, quietLoudest == nil || dbfs > quietLoudest!.peak {
                    quietLoudest = (file.name, dbfs)
                }
            } else if let dbfs {
                checked += 1
                audible.append((file.name, dbfs))
            } else {
                // Audible classification without a peak means undecodable
                // bytes: report it as unmeasured, never as a verified tone.
                if !file.optional { missingRequired.append(file.name) }
            }
        }

        guard checked > 0 else {
            return ToneStatusVerdict(kind: .unreadable, unmeasuredFiles: missingRequired)
        }
        if !audible.isEmpty {
            await status.noteVerified(silenced: false)
            let ordered = audible.sorted { $0.peak > $1.peak }.map(\.name)
            return ToneStatusVerdict(
                kind: .audible, audibleFiles: ordered, filesChecked: checked,
                metrics: metrics
            )
        }
        if !missingRequired.isEmpty {
            // Everything readable is quiet, but a required file is missing:
            // refuse to claim verified silence on partial evidence.
            return ToneStatusVerdict(
                kind: .partial, unmeasuredFiles: missingRequired, filesChecked: checked,
                metrics: metrics
            )
        }
        await status.noteVerified(silenced: true)
        let loudestLabel = quietLoudest.flatMap { metrics[$0.name]?.peakLabel }
        return ToneStatusVerdict(
            kind: .silenced, filesChecked: checked, metrics: metrics,
            loudestPeak: loudestLabel
        )
    }
}
