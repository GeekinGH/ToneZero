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

/// A tiny log seam for the live bridge. The app installs a sink that writes
/// into the same exported ToneZero log, so native failure strings from the
/// Rust core survive in the log instead of being flattened into a generic
/// "readFailed" before anyone can read them.
public enum AirliftDiagnostics: Sendable {
    private final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var sink: (@Sendable (String) -> Void)?

        func set(_ newValue: (@Sendable (String) -> Void)?) {
            lock.lock(); defer { lock.unlock() }
            sink = newValue
        }

        func log(_ message: String) {
            let current: (@Sendable (String) -> Void)?
            lock.lock()
            current = sink
            lock.unlock()
            current?(message)
        }
    }

    private static let box = Box()

    public static func install(_ sink: @escaping @Sendable (String) -> Void) {
        box.set(sink)
    }

    static func log(_ message: String) { box.log(message) }
}

/// The two environment facts `probe()` depends on, supplied as live readers
/// rather than a frozen snapshot. The adapter asks for the current value on
/// every probe/read/write, so turning the loopback tunnel on or importing a
/// pairing file takes effect immediately — no re-launch and no re-detection.
/// Tests inject constant readers; production injects the app's live accessors.
public struct AirliftEnvironment: Sendable {
    private let pairingReader: @Sendable () -> String?
    private let tunnelReader: @Sendable () -> Bool

    public init(
        pairingPath: @escaping @Sendable () -> String?,
        tunnelActive: @escaping @Sendable () -> Bool
    ) {
        self.pairingReader = pairingPath
        self.tunnelReader = tunnelActive
    }

    /// Constant-snapshot convenience for tests and previews.
    public init(pairingPath: String?, tunnelActive: Bool) {
        self.init(pairingPath: { pairingPath }, tunnelActive: { tunnelActive })
    }

    /// Current pairing-file path, read fresh at the point of use.
    public var pairingPath: String? { pairingReader() }
    /// Current loopback-tunnel state, read fresh at the point of use.
    public var tunnelActive: Bool { tunnelReader() }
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
            let text = reason ?? "read failed"
            AirliftDiagnostics.log("airlift: read \((path as NSString).lastPathComponent) failed (code \(code)): \(text)")
            return .failure(AirliftCallResult.classify(reason: text))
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
        let batchReason = outputError.map { String(cString: $0) }
        if let outputError { al_string_free(outputError) }
        guard code == 0, let outputJSON else {
            AirliftDiagnostics.log("airlift: read batch failed (code \(code)): \(batchReason ?? "no error text")")
            return nil
        }
        let json = String(cString: outputJSON)
        al_string_free(outputJSON)
        guard let entries = AirliftBatchReply.decode(json, expectedCount: paths.count) else {
            AirliftDiagnostics.log("airlift: read batch reply could not be decoded (\(json.prefix(120)))")
            return nil
        }

        return entries.map { entry in
            switch entry {
            case .data(let data): return .success(data)
            case .failure(let reason):
                AirliftDiagnostics.log("airlift: read batch entry failed: \(reason)")
                return .entryFailure(reason: reason)
            }
        }
    }

    func write(
        files: [(name: String, data: Data)], pairingPath: String
    ) async -> AirliftCallResult {
        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("ToneZero-Airlift-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        } catch {
            return .failure(.environment(.channelPatched))
        }
        defer { try? FileManager.default.removeItem(at: staging) }

        for file in files {
            guard (try? file.data.write(
                to: staging.appendingPathComponent(file.name), options: .atomic
            )) != nil else {
                return .failure(.domain(.generationFailed))
            }
        }

        var outputError: UnsafeMutablePointer<CChar>?
        // Called directly, not via dlsym: a dlsym-only reference is invisible
        // to the linker, so the symbol was dead-stripped from the app binary
        // and every paired-channel write failed with `channelPatched` before
        // the FFI was ever entered. The header declares this function, so a
        // direct call keeps the symbol linked.
        let code = pairingPath.withCString { pairing in
            staging.path.withCString { source in
                Self.targetDirectory.withCString { target in
                    al_exploit_write_dir(pairing, source, target, nil, nil, &outputError)
                }
            }
        }
        let reason = outputError.map { String(cString: $0) }
        if let outputError { al_string_free(outputError) }
        guard code == 0 else {
            let text = reason ?? "write failed"
            AirliftDiagnostics.log("airlift: write failed (code \(code)): \(text)")
            return .failure(AirliftCallResult.classify(reason: text))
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
