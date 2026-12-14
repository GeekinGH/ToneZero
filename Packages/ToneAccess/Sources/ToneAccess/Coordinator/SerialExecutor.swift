//
//  SerialExecutor.swift
//  ToneAccess
//
//  One FIFO chain for every operation that touches system tone files. Two
//  simultaneous reads can move the same file twice and strand it in Media, so
//  requests are queued rather than dropped. This is the shared form of the
//  2.1.6 ToneOperationQueue: an actor, so callers await it from any isolation
//  context instead of being main-actor bound.
//

import Foundation

public actor SerialExecutor {
    private var tail: Task<Void, Never>?

    public init() {}

    /// Runs operations one at a time, in enqueue order. A thrown error is
    /// carried back to its own caller without breaking the chain: the next
    /// operation still runs after cleanup.
    public func run<T: Sendable>(
        _ operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        let previous = tail
        let current = Task { () -> Result<T, Error> in
            await previous?.value
            do {
                return .success(try await operation())
            } catch {
                return .failure(error)
            }
        }
        tail = Task { _ = await current.value }
        return try await current.value.get()
    }
}
