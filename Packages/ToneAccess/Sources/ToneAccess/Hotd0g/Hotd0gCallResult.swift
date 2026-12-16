//
//  Hotd0gCallResult.swift
//  ToneAccess
//
//  Pure mapping between the C shim's untyped `NSDictionary` replies and the
//  domain's structured error model. No XPC, no private frameworks — this file
//  is compiled and unit-tested on macOS. The C shim returns
//  @{ ok, stage, detail, ... }; interpreting `stage` here keeps classification
//  rules in one place and lets the adapter stay free of stringly-typed logic.
//

import Foundation
import Darwin
import ToneCore

/// Interpreted reply from one shim call. The shim always returns a dictionary;
/// this value is its typed projection. Payload fields (`data`, `locked`,
/// `errnoValue`) are pulled out only when `ok` is true.
struct Hotd0gCallResult: Sendable, Equatable {
    let ok: Bool
    let stage: String
    let detail: String
    let data: Data?
    let errnoValue: Int32?
    let locked: Bool?
    /// Machine-readable failure reason returned by the shim when it knows the
    /// precise cause (signature mismatch, missing carrier, refused Library
    /// access, unavailable service...). English `detail` stays log-only.
    let reason: String?

    init(
        ok: Bool,
        stage: String,
        detail: String,
        data: Data? = nil,
        errnoValue: Int32? = nil,
        locked: Bool? = nil,
        reason: String? = nil
    ) {
        self.ok = ok
        self.stage = stage
        self.detail = detail
        self.data = data
        self.errnoValue = errnoValue
        self.locked = locked
        self.reason = reason
    }

    /// Projects an arbitrary shim dictionary onto typed fields. Unknown or
    /// malformed values degrade to safe defaults rather than trapping — the
    /// shim is external code and must never crash the host through a bad key.
    init(_ raw: [String: Any]) {
        self.ok = (raw["ok"] as? NSNumber)?.boolValue ?? false
        self.stage = raw["stage"] as? String ?? ""
        self.detail = raw["detail"] as? String ?? ""
        self.data = raw["data"] as? Data
        if let number = raw["errnoValue"] as? NSNumber {
            self.errnoValue = number.int32Value
        } else {
            self.errnoValue = nil
        }
        if let number = raw["locked"] as? NSNumber {
            self.locked = number.boolValue
        } else {
            self.locked = nil
        }
        self.reason = raw["reason"] as? String
    }

    /// Canonical probe/diagnostic failure code. The UI maps these to localized
    /// guidance; no layer parses the English `detail` for decisions except
    /// this single fallback for shim replies that predate the `reason` key.
    var failureReason: String {
        if ok { return "ready" }
        if let reason, !reason.isEmpty { return reason }
        switch stage {
        case "carrier":
            return "carrierMissing"
        case "connect", "interrupted", "timeout", "proxy":
            return "serviceUnavailable"
        case "grant":
            return "grantDenied"
        case "open", "read", "lstat":
            if errnoValue == ENOENT { return "originalMissing" }
            if errnoValue == EPERM || errnoValue == EACCES { return "libraryRefused" }
            return "readFailed"
        default:
            if detail.contains("4097") { return "serviceUnavailable" }
            return "readFailed"
        }
    }

    /// Maps a failed shim reply onto the three-way domain error model.
    ///
    /// - `connect` / `interrupted` / `timeout` are transport faults; a single
    ///   reconnect is legitimate (the shim already reconnects internally).
    /// - `write` on an immutable file is a domain invariant (`fileLocked`).
    /// - everything else (grant/open/lstat/chflags/verify/parent) is an
    ///   environment problem the UI must explain, not retry blindly.
    var error: ToneError {
        if ok { return .environment(.channelPatched) } // never thrown on success
        switch stage {
        case "connect", "interrupted", "timeout", "proxy":
            return .transport(.xpcInterrupted)
        case "write":
            // EPERM/EACCES on an in-place write almost always means the file
            // carries UF_IMMUTABLE (a lock), not a transient grant failure —
            // the shim already retries the grant on EACCES before returning.
            if errnoValue == EPERM || errnoValue == EACCES {
                return .domain(.fileLocked)
            }
            return .domain(.generationFailed)
        case "read", "open":
            if errnoValue == ENOENT {
                return .domain(.originalMissing)
            }
            return .environment(.channelPatched)
        default:
            // grant / path / lstat / chflags / verify are environment faults.
            return .environment(.channelPatched)
        }
    }
}

/// Signature facts read from `hd_signing_info`. The shim already computes
/// `bundleMismatch` by checking that `application-identifier` ends with
/// `.` + bundle id — the exact condition siriactionsd uses before returning
/// NSCocoaErrorDomain 4097 on the first message.
struct Hotd0gSigningInfo: Sendable, Equatable {
    let siriEntitlement: String
    let teamIdentifier: String
    let applicationIdentifier: String
    let signingIdentifier: String
    let bundleIdentifier: String
    /// What siriactionsd compares with the installed bundle id:
    /// application-identifier when present, else the signing identifier.
    let identifiesAs: String
    let bundleMismatch: Bool
    let profilePresent: Bool
    let profileHasSiri: Bool
    let summary: String

    init(_ raw: [String: Any]) {
        self.siriEntitlement = raw["siriEntitlement"] as? String ?? "unknown"
        self.teamIdentifier = raw["teamIdentifier"] as? String ?? ""
        self.applicationIdentifier = raw["applicationIdentifier"] as? String ?? ""
        self.signingIdentifier = raw["signingIdentifier"] as? String ?? ""
        self.bundleIdentifier = raw["bundleIdentifier"] as? String ?? ""
        self.identifiesAs = raw["identifiesAs"] as? String ?? ""
        self.bundleMismatch = (raw["bundleMismatch"] as? NSNumber)?.boolValue ?? false
        self.profilePresent = (raw["profilePresent"] as? NSNumber)?.boolValue ?? false
        self.profileHasSiri = (raw["profileHasSiri"] as? NSNumber)?.boolValue ?? false
        self.summary = raw["summary"] as? String ?? ""
    }

    init(
        siriEntitlement: String,
        teamIdentifier: String,
        applicationIdentifier: String,
        bundleMismatch: Bool,
        profilePresent: Bool,
        profileHasSiri: Bool,
        summary: String,
        signingIdentifier: String = "",
        bundleIdentifier: String = "",
        identifiesAs: String = ""
    ) {
        self.siriEntitlement = siriEntitlement
        self.teamIdentifier = teamIdentifier
        self.applicationIdentifier = applicationIdentifier
        self.signingIdentifier = signingIdentifier
        self.bundleIdentifier = bundleIdentifier
        self.identifiesAs = identifiesAs
        self.bundleMismatch = bundleMismatch
        self.profilePresent = profilePresent
        self.profileHasSiri = profileHasSiri
        self.summary = summary
    }
}
