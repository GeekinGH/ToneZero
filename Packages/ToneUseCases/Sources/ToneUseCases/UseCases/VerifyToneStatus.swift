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

    public init(
        kind: Kind,
        audibleFiles: [String] = [],
        unmeasuredFiles: [String] = [],
        filesChecked: Int = 0
    ) {
        self.kind = kind
        self.audibleFiles = audibleFiles
        self.unmeasuredFiles = unmeasuredFiles
        self.filesChecked = filesChecked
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

        var audible: [String] = []
        var missingRequired: [String] = []
        var checked = 0

        for (index, file) in files.enumerated() {
            let data = current.indices.contains(index) ? current[index] : nil
            guard let data, !data.isEmpty else {
                if !file.optional { missingRequired.append(file.name) }
                continue
            }
            checked += 1
            // SilenceServicing returns false for undecodable data too, so an
            // unreadable file can never be counted as a quiet tone.
            if !services.isSilent(data, pathExtension: file.originalExtension) {
                audible.append(file.name)
            }
        }

        guard checked > 0 else {
            return ToneStatusVerdict(kind: .unreadable, unmeasuredFiles: missingRequired)
        }
        if !audible.isEmpty {
            status.noteVerified(silenced: false)
            return ToneStatusVerdict(
                kind: .audible, audibleFiles: audible, filesChecked: checked
            )
        }
        if !missingRequired.isEmpty {
            // Everything readable is quiet, but a required file is missing:
            // refuse to claim verified silence on partial evidence.
            return ToneStatusVerdict(
                kind: .partial, unmeasuredFiles: missingRequired, filesChecked: checked
            )
        }
        status.noteVerified(silenced: true)
        return ToneStatusVerdict(kind: .silenced, filesChecked: checked)
    }
}
