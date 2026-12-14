//
//  ToneDiagnostics.swift
//  ToneCore
//
//  Structured logging. An event is typed data; formatting is a consumer's job.
//  No file paths, user content or secrets are logged — only operation names,
//  routes, durations and structured causes.
//

import Foundation

public enum DiagnosticLevel: String, Sendable, Equatable {
    case debug
    case info
    case warning
    case error
}

public struct DiagnosticEvent: Sendable, Equatable {
    public let level: DiagnosticLevel
    public let operation: String
    public let route: AccessRoute?
    /// Structured cause, never a localized sentence.
    public let cause: String?
    public let durationMs: Int?

    public init(
        level: DiagnosticLevel,
        operation: String,
        route: AccessRoute? = nil,
        cause: String? = nil,
        durationMs: Int? = nil
    ) {
        self.level = level
        self.operation = operation
        self.route = route
        self.cause = cause
        self.durationMs = durationMs
    }
}

public protocol DiagnosticSink: Sendable {
    func emit(_ event: DiagnosticEvent)
}

/// In-memory sink for tests and the log view; the app writes the same events
/// to its on-disk journal through another sink.
public final class MemoryDiagnosticSink: DiagnosticSink, @unchecked Sendable {
    private let lock = NSLock()
    private var events: [DiagnosticEvent] = []

    public init() {}

    public func emit(_ event: DiagnosticEvent) {
        lock.lock()
        events.append(event)
        lock.unlock()
    }

    public func snapshot() -> [DiagnosticEvent] {
        lock.lock()
        let copy = events
        lock.unlock()
        return copy
    }
}
