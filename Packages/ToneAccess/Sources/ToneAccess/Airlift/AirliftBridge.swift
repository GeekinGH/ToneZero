//
//  AirliftBridge.swift
//  ToneAccess
//
//  The seam around the Airlift native transport. The adapter talks only to
//  this protocol, so all FFI / dlsym / DispatchQueue detail stays in the iOS
//  implementation and the adapter is unit-testable on macOS.
//

import Foundation
import ToneCore

/// A snapshot of the two environment facts `probe()` depends on. The adapter
/// reads this snapshot; it never opens sockets or scans interfaces itself.
/// Production supplies live values; the wizard supplies what it just observed.
public struct AirliftEnvironment: Sendable, Equatable {
    public let pairingPath: String?
    public let tunnelActive: Bool

    public init(pairingPath: String?, tunnelActive: Bool) {
        self.pairingPath = pairingPath
        self.tunnelActive = tunnelActive
    }
}

protocol AirliftBridging: Sendable {
    /// Reads one absolute iOS path. Returns raw bytes or a typed failure.
    func read(path: String, pairingPath: String) async -> AirliftCallResult
    /// Reads several paths in one session. `nil` means the batch symbol is
    /// unavailable or the reply was malformed — the adapter falls back to
    /// single reads. Count and order match the input paths.
    func readBatch(paths: [String], pairingPath: String) async -> [AirliftCallResult]?
    /// Writes a set of named files into the target directory.
    func write(files: [(name: String, data: Data)], pairingPath: String) async -> AirliftCallResult
}

// MARK: - Live bridge (iOS only)

#if canImport(AirliftFFI)
import AirliftFFI

/// Self-contained native bridge. It loads the dlsym symbols itself rather
/// than reusing the app's 2.1.6 transport, so the package has no dependency
/// on app types. The target directory is Airlift's fixed disclosure-tone
/// folder — unchanged from 2.1.6.
struct LiveAirliftBridge: AirliftBridging {
    private static let targetDirectory = "/var/mobile/Library/CallServices/Greetings/default"

    private typealias ReadFileFn = @convention(c) (
        UnsafePointer<CChar>?, UnsafePointer<CChar>?,
        (@convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?) -> Void)?, UnsafeMutableRawPointer?,
        UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>?,
        UnsafeMutablePointer<Int>?,
        UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
    ) -> Int32

    private typealias ReadFilesFn = @convention(c) (
        UnsafePointer<CChar>?, UnsafePointer<CChar>?,
        (@convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?) -> Void)?, UnsafeMutableRawPointer?,
        UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?,
        UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
    ) -> Int32

    private typealias WriteDirFn = @convention(c) (
        UnsafePointer<CChar>?, UnsafePointer<CChar>?, UnsafePointer<CChar>?,
        (@convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?) -> Void)?, UnsafeMutableRawPointer?,
        UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
    ) -> Int32

    private typealias BytesFreeFn = @convention(c) (UnsafeMutablePointer<UInt8>?, Int) -> Void

    init() {}

    func read(path: String, pairingPath: String) async -> AirliftCallResult {
        guard let symbol = dlsym(Self.defaultHandle(), "al_exploit_read_file") else {
            return .failure(.environment(.channelPatched))
        }
        let readFile = unsafeBitCast(symbol, to: ReadFileFn.self)
        var output: UnsafeMutablePointer<UInt8>?
        var outputLength = 0
        var outputError: UnsafeMutablePointer<CChar>?
        let code = pairingPath.withCString { pairing in
            path.withCString { p in
                readFile(pairing, p, nil, nil,
                         &output, &outputLength, &outputError)
            }
        }
        let reason = outputError.map { String(cString: $0) }
        if let outputError { al_string_free(outputError) }
        guard code == 0, let output else {
            return .failure(AirliftCallResult.classify(reason: reason ?? "read failed"))
        }
        defer { Self.freeBytes(output, length: outputLength) }
        return .success(Data(bytes: output, count: outputLength))
    }

    func readBatch(paths: [String], pairingPath: String) async -> [AirliftCallResult]? {
        guard let symbol = dlsym(Self.defaultHandle(), "al_exploit_read_files") else { return nil }
        let readFiles = unsafeBitCast(symbol, to: ReadFilesFn.self)
        guard let pathsData = try? JSONSerialization.data(withJSONObject: paths),
              let pathsString = String(data: pathsData, encoding: .utf8) else { return nil }

        var outputJSON: UnsafeMutablePointer<CChar>?
        var outputError: UnsafeMutablePointer<CChar>?
        let code = pairingPath.withCString { pairing in
            pathsString.withCString { p in
                readFiles(pairing, p, nil, nil, &outputJSON, &outputError)
            }
        }
        if let outputError { al_string_free(outputError) }
        guard code == 0, let outputJSON else { return nil }
        let json = String(cString: outputJSON)
        al_string_free(outputJSON)
        guard let entries = AirliftBatchReply.decode(json, expectedCount: paths.count) else { return nil }

        return entries.map { entry in
            switch entry {
            case .data(let data): return .success(data)
            case .failure(let reason): return .entryFailure(reason: reason)
            }
        }
    }

    func write(
        files: [(name: String, data: Data)], pairingPath: String
    ) async -> AirliftCallResult {
        guard let symbol = dlsym(Self.defaultHandle(), "al_exploit_write_dir") else {
            return .failure(.environment(.channelPatched))
        }
        let writeDir = unsafeBitCast(symbol, to: WriteDirFn.self)

        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("ToneZero-Airlift-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        } catch {
            return .failure(.environment(.channelPatched))
        }
        defer { try? FileManager.default.removeItem(at: staging) }

        for file in files {
            guard let written = try? file.data.write(
                to: staging.appendingPathComponent(file.name), options: .atomic
            ) else {
                return .failure(.domain(.generationFailed))
            }
            _ = written
        }

        var outputError: UnsafeMutablePointer<CChar>?
        let code = pairingPath.withCString { pairing in
            staging.path.withCString { source in
                Self.targetDirectory.withCString { target in
                    writeDir(pairing, source, target, nil, nil, &outputError)
                }
            }
        }
        let reason = outputError.map { String(cString: $0) }
        if let outputError { al_string_free(outputError) }
        guard code == 0 else {
            return .failure(AirliftCallResult.classify(reason: reason ?? "write failed"))
        }
        return .success(Data())
    }

    // `RTLD_DEFAULT` is a C macro Swift cannot import; -2 is its stable value.
    private static func defaultHandle() -> UnsafeMutableRawPointer? {
        UnsafeMutableRawPointer(bitPattern: -2)
    }

    private static func freeBytes(_ pointer: UnsafeMutablePointer<UInt8>, length: Int) {
        guard let symbol = dlsym(defaultHandle(), "al_bytes_free") else { return }
        let free = unsafeBitCast(symbol, to: BytesFreeFn.self)
        free(pointer, length)
    }
}
#endif
