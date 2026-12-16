//
//  TendiesEngine.swift
//  ToneZero
//
//  Minimal Airlift bridge: device container lookup used for the pairing
//  page's connection check. Wallpaper-specific logic was removed.
//

import Foundation
import AirliftFFI

public final class TendiesEngine {
    public static let shared = TendiesEngine()

    private init() {}

    /// A real tunnel round trip against a system container with a hard
    /// deadline, used by the pairing page to prove the tunnel can reach the
    /// device. The FFI call itself cannot be cancelled — it runs on a GCD
    /// queue and resumes a continuation when it returns — so the caller waits
    /// for whichever comes first.
    public func detectPosterBoardContainer(pairingPath: String) async throws -> String {
        try await Self.findContainer(pairingPath: pairingPath)
    }

    private static func findContainer(pairingPath: String) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                var outContainer: UnsafeMutablePointer<CChar>? = nil
                var outError: UnsafeMutablePointer<CChar>? = nil

                let rc = "com.apple.PosterBoard".withCString { bundleC in
                    pairingPath.withCString { pairC in
                        al_find_app_container(pairC, bundleC, nil, nil, &outContainer, &outError)
                    }
                }

                if rc == 0, let p = outContainer {
                    let containerStr = String(cString: p)
                    al_string_free(p)
                    continuation.resume(returning: containerStr)
                } else {
                    let errStr = outError.flatMap { p in
                        let s = String(cString: p)
                        al_string_free(p)
                        return s
                    } ?? "Failed to find PosterBoard container"
                    continuation.resume(throwing: NSError(
                        domain: "TendiesEngine",
                        code: Int(rc),
                        userInfo: [NSLocalizedDescriptionKey: errStr]
                    ))
                }
            }
        }
    }
}
