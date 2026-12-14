//
//  DomainSilenceService.swift
//  ToneUseCases
//
//  Production binding of `SilenceServicing` to ToneCore's silence facade.
//  The application layer talks to the port; the concrete algorithms and their
//  internal types stay inside ToneCore. Tests use deterministic mocks instead.
//

import Foundation
import ToneCore

public struct DomainSilenceService: SilenceServicing, Sendable {
    public init() {}

    public func isSilent(_ data: Data, pathExtension: String) -> Bool {
        ToneSilence.isSilent(data, pathExtension: pathExtension)
    }

    public func generate(
        matching original: Data?,
        pathExtension: String,
        targetDuration: Double?
    ) throws -> Data? {
        try ToneSilence.generate(
            matching: original,
            pathExtension: pathExtension,
            targetDuration: targetDuration
        )
    }
}
