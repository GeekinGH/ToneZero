//
//  AirliftCallResult.swift
//  ToneAccess
//
//  Pure mapping between AirliftFFI's C results and the domain error model.
//  No FFI, no network — compiled and unit-tested on macOS. The native layer
//  returns either an int32 code plus a heap error string, or a JSON array for
//  batch reads; interpreting both here keeps classification in one place.
//

import Foundation
import ToneCore

/// Typed projection of one Airlift FFI call.
enum AirliftCallResult: Sendable, Equatable {
    case success(Data)
    /// A batch entry failed while its siblings succeeded: the adapter falls
    /// back to a single-file read for just this path.
    case entryFailure(reason: String)
    case failure(ToneError)

    /// Maps a non-zero FFI return code + its error string onto the domain.
    /// The native side uses 0 for success and 1 for every failure; the reason
    /// string is the only signal for tunnel vs. environment faults.
    static func from(code: Int32, reason: String?) -> AirliftCallResult {
        if code == 0 { return .success(Data()) }
        let text = reason?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return .failure(classify(reason: text))
    }

    /// Classifies a native error string. Kept deliberately string-based: the
    /// FFI exposes no typed codes, so this is the only available signal.
    static func classify(reason: String) -> ToneError {
        let lower = reason.lowercased()
        if lower.contains("pairing") || lower.contains("pair ") || lower.contains("not paired") {
            return .environment(.needsPairing)
        }
        if lower.contains("tunnel") || lower.contains("timeout") || lower.contains("timed out")
            || lower.contains("unreachable") || lower.contains("connection refused")
            || lower.contains("rsd") {
            return .transport(.tunnelDown)
        }
        if lower.contains("locked") || lower.contains("immutable") {
            return .domain(.fileLocked)
        }
        if lower.contains("no such file") || lower.contains("not found") || lower.contains("enoent") {
            return .domain(.originalMissing)
        }
        return .environment(.unrecognizedResponse)
    }
}

/// One entry of `al_exploit_read_files`'s JSON reply.
enum AirliftBatchEntry: Sendable, Equatable {
    case data(Data)
    case failure(String)

    init(_ dict: [String: Any]) {
        if let reason = dict["error"] as? String, !reason.isEmpty {
            self = .failure(reason)
        } else if let encoded = dict["ok"] as? String,
                  let data = Data(base64Encoded: encoded) {
            self = .data(data)
        } else {
            self = .failure("unknown batch read result")
        }
    }
}

/// Decodes the batch-read JSON array. Returns nil on a malformed reply so the
/// caller can fall back to one-at-a-time reads rather than losing all files.
enum AirliftBatchReply {
    static func decode(_ json: String, expectedCount: Int) -> [AirliftBatchEntry]? {
        guard let raw = json.data(using: .utf8),
              let array = try? JSONSerialization.jsonObject(with: raw) as? [[String: Any]],
              array.count == expectedCount else { return nil }
        return array.map { AirliftBatchEntry($0) }
    }
}
