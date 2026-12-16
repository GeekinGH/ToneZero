//
//  Support.swift
//  ToneUseCases
//
//  Pure helpers shared by the cases. Not a use case itself — no case imports
//  another case; they all use these free functions instead.
//

import Foundation
import ToneCore

/// Turns a write error into a short, stable diagnostic code. The UI still
/// shows the generic "could not be written" message, but the log now records
/// which layer failed — essential for classifying a paired-channel write
/// failure from the device log alone.
func writeFailureCode(_ error: Error) -> String {
    if let tone = error as? ToneError {
        switch tone {
        case .transport(let reason): return "writeFailed:transport:\(reason.rawValue)"
        case .domain(let reason): return "writeFailed:domain:\(reason.rawValue)"
        case .environment(let reason): return "writeFailed:environment:\(reason.rawValue)"
        }
    }
    if let lock = error as? LockTransactionError {
        switch lock {
        case .relockFailed(let paths): return "relockFailed:\(paths.count)"
        }
    }
    if let capability = error as? CapabilityError {
        switch capability {
        case .lockingUnsupported: return "writeFailed:capability:lockingUnsupported"
        }
    }
    let described = String(describing: error)
    return "writeFailed:other:\(described.prefix(60))"
}

/// Aligns a `name → data` read result to the file list. Missing or empty
/// entries become `nil`, so a partial read can never look like a full one.
func alignedRead(_ result: [String: Data], for files: [ToneFile]) -> [Data?] {
    files.map { file in
        guard let data = result[file.name], !data.isEmpty else { return nil }
        return data
    }
}

/// Builds write instructions from tone bytes. `nil` slots are skipped: a tone
/// that could not be read is never overwritten with empty data.
func writePayload(_ tones: [Data?], for files: [ToneFile]) -> [ToneWrite] {
    zip(files, tones).compactMap { file, data in
        guard let data else { return nil }
        return ToneWrite(
            name: file.name,
            path: file.systemPath,
            data: data,
            backupBeforeOverwrite: false
        )
    }
}

/// Structured reason for a non-usable snapshot, for diagnostics only.
func probeCode(_ snapshot: AccessSnapshot) -> String {
    switch snapshot.lastProbe {
    case .ready: return "probeReady"
    case .unavailable(let reason): return "probeUnavailable:\(reason)"
    case .signatureMismatch: return "signatureMismatch"
    case .needsPairing: return "needsPairing"
    case .tunnelDown: return "tunnelDown"
    }
}

/// True when every required tone is present and quiet. Optional tones that
/// were not read do not block the decision.
func allRequiredSilent(
    _ tones: [Data?],
    for files: [ToneFile],
    using services: SilenceServicing
) -> Bool {
    guard tones.count == files.count else { return false }
    for (index, file) in files.enumerated() {
        let data = tones.indices.contains(index) ? tones[index] : nil
        guard let data, !data.isEmpty else {
            if !file.optional { return false }
            continue
        }
        if !services.isSilent(data, pathExtension: file.originalExtension) { return false }
    }
    return true
}

/// True when every required tone was read with bytes. Used before generation:
/// silence must match a real original's format or call recording can break.
func allRequiredReadable(_ tones: [Data?], for files: [ToneFile]) -> Bool {
    guard tones.count == files.count else { return false }
    for (index, file) in files.enumerated() where !file.optional {
        guard let data = tones.indices.contains(index) ? tones[index] : nil,
              !data.isEmpty else { return false }
    }
    return true
}

/// Element-wise equality. `nil` is never equal, so a missing file errs on the
/// side of writing rather than reporting "already in place".
func tonesEqual(_ lhs: [Data?], _ rhs: [Data?]) -> Bool {
    guard lhs.count == rhs.count else { return false }
    for (l, r) in zip(lhs, rhs) {
        guard let l, let r, l == r else { return false }
    }
    return true
}
