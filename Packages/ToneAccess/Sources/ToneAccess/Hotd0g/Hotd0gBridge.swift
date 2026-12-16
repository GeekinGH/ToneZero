//
//  Hotd0gBridge.swift
//  ToneAccess
//
//  A thin seam over the C shim. The adapter depends only on `Hotd0gBridging`,
//  so its orchestration (probe / backup-first / lock policy) is testable on
//  macOS with a fake. The real implementation is compiled only where the C
//  target is available (iOS); macOS builds skip it entirely.
//

import Foundation
import ToneCore

/// The six shim entry points ToneZero uses. Deliberately small: TrollStore
/// tokens, blobswap, directory walks and logger hookup are not part of this
/// app's needs and are not exposed through the port.
protocol Hotd0gBridging: Sendable {
    func connect() -> Hotd0gCallResult
    func readFile(_ path: String) -> Hotd0gCallResult
    func writeFile(_ path: String, _ data: Data) -> Hotd0gCallResult
    func fileFlags(_ path: String) -> Hotd0gCallResult
    func setFileLocked(_ path: String, _ locked: Bool) -> Hotd0gCallResult
    func signingInfo() -> Hotd0gSigningInfo
    /// Drops the cached carrier so an explicit re-probe searches again.
    func resetCarrier()
}

extension Hotd0gBridging {
    /// Fakes that do not model carrier caching need no reset work.
    func resetCarrier() {}
}

#if canImport(Hotd0gShimC)
import Hotd0gShimC

/// Production bridge. Every call is a direct C function from Hotd0gShim.h;
/// the shim's own dictionary replies are projected onto typed values here.
/// No gated XPC method is invoked — that rule lives in the shim's hd_connect.
struct LiveHotd0gBridge: Hotd0gBridging, Sendable {
    func connect() -> Hotd0gCallResult {
        Hotd0gCallResult(dict(hd_connect()))
    }

    func readFile(_ path: String) -> Hotd0gCallResult {
        Hotd0gCallResult(dict(hd_read_file(path)))
    }

    func writeFile(_ path: String, _ data: Data) -> Hotd0gCallResult {
        Hotd0gCallResult(dict(hd_write_file(path, data)))
    }

    func fileFlags(_ path: String) -> Hotd0gCallResult {
        Hotd0gCallResult(dict(hd_file_flags(path)))
    }

    func setFileLocked(_ path: String, _ locked: Bool) -> Hotd0gCallResult {
        Hotd0gCallResult(dict(hd_set_file_locked(path, locked)))
    }

    func signingInfo() -> Hotd0gSigningInfo {
        Hotd0gSigningInfo(dict(hd_signing_info()))
    }

    func resetCarrier() {
        hd_reset_carrier()
    }

    /// NSDictionary bridges to [String: Any] when the C header declares
    /// `NSDictionary<NSString *, id> *`; normalize both bridge shapes here so
    /// the typed projection always receives a plain Swift dictionary.
    private func dict(_ value: Any?) -> [String: Any] {
        if let swift = value as? [String: Any] { return swift }
        if let ns = value as? NSDictionary {
            var out: [String: Any] = [:]
            for (key, val) in ns {
                if let key = key as? String { out[key] = val }
            }
            return out
        }
        return [:]
    }
}
#endif
