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
    /// Resolves the app-bundled fixed silence asset for a tone. Injected by the
    /// composition root because the package cannot reach the app's Bundle.
    private let bundled: @Sendable (ToneFile) -> Data?

    public init(bundled: @escaping @Sendable (ToneFile) -> Data? = { _ in nil }) {
        self.bundled = bundled
    }

    public func isSilent(_ data: Data, pathExtension: String) -> Bool {
        ToneSilence.isSilent(data, pathExtension: pathExtension)
    }

    public func peakLabel(_ data: Data, pathExtension: String) -> String? {
        ToneSilence.peakLabel(data, pathExtension: pathExtension)
    }

    public func peakDBFS(_ data: Data, pathExtension: String) -> Double? {
        ToneSilence.peakDBFS(data, pathExtension: pathExtension)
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

    public func bundledData(for file: ToneFile) -> Data? {
        bundled(file)
    }
}
