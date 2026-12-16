import Foundation
import Combine
import AirliftFFI

/// Drives the RPPairing host: requests Local Network, keeps the app alive while
/// the user approves the PIN in Settings, advertises the service over Bonjour,
/// and runs `al_pairing_run_host` off the main thread.
@MainActor
final class PairingController: ObservableObject {

    static let shared = PairingController()

    private let hostName = "ToneZero"
    private let hostModel = "Mac17,7"   // device sees a Mac-like pairing host
    private let bindAddress = "0.0.0.0"

    private var netService: NetService?
    private let serviceLogger = NetServiceLogger()
    private let localNetwork = LocalNetworkAuthorization()

    @Published private(set) var running = false
    @Published var pairingStatus: String = "idle"
    @Published var pairingPIN: String? = nil

    /// Keeps the host identity stable across pairings so a device that has
    /// already paired recognises this host. A long-lived credential, so it
    /// lives in the Keychain instead of plain UserDefaults. The old key is
    /// migrated once and removed.
    nonisolated private static let altIRKKey = "aircardPairingHostAltIRK"
    nonisolated private static let altIRKAccount = "airliftPairingHostAltIRK"

    nonisolated private static var storedAltIRK: String {
        get {
            if let stored = KeychainStore.string(for: altIRKAccount) {
                if UserDefaults.standard.object(forKey: altIRKKey) != nil {
                    UserDefaults.standard.removeObject(forKey: altIRKKey)
                }
                return stored
            }
            let legacy = UserDefaults.standard.string(forKey: altIRKKey) ?? ""
            guard !legacy.isEmpty else { return "" }
            if KeychainStore.set(legacy, for: altIRKAccount) {
                UserDefaults.standard.removeObject(forKey: altIRKKey)
            }
            return legacy
        }
        set {
            if newValue.isEmpty {
                KeychainStore.delete(account: altIRKAccount)
                UserDefaults.standard.removeObject(forKey: altIRKKey)
            } else if !KeychainStore.set(newValue, for: altIRKAccount) {
                ToneZeroLog.shared.append("pairing: keychain write failed for host identity")
            }
        }
    }

    private var pairContinuation: CheckedContinuation<String, Error>?

    /// Incremented per pairing start/cancel. A delayed cleanup from an older
    /// run compares this so it cannot stop a newer run's keep-alive audio.
    private var session = 0

    // MARK: - Public API

    enum PairingError: LocalizedError {
        case busy
        case localNetworkDenied
        case zeroBytes
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .busy: return String(localized: "Pairing is already in progress.")
            case .localNetworkDenied: return String(localized: "Local Network permission is off. Enable it in Settings › ToneZero › Local Network.")
            case .zeroBytes: return String(localized: "Pairing produced an empty file. Approve the pairing request, then try again.")
            case let .failed(msg): return msg
            }
        }
    }

    /// Why an explicitly chosen pairing file was rejected. The importer only
    /// accepts a property-list dictionary carrying at least one data value —
    /// the shape of a pairing record — instead of trusting any file.
    nonisolated enum PairingImportError: LocalizedError {
        case unreadable
        case invalidFormat

        var errorDescription: String? {
            switch self {
            case .unreadable:
                return String(localized: "The pairing file could not be read.")
            case .invalidFormat:
                return String(localized: "That file is not a pairing record. Choose a pairing plist exported from a pairing tool.")
            }
        }
    }

    /// Mirrors a generated record to the canonical private path. Only called
    /// with a file this app's pairing host just produced or an explicitly
    /// imported, validated file — there is no directory scanning any more.
    @discardableResult
    static func syncCanonicalPairingFile(from sourcePath: String) -> String {
        let canonical = ToneStorage.pairingFileURL
        if sourcePath != canonical.path,
           let data = try? Data(contentsOf: URL(fileURLWithPath: sourcePath)), !data.isEmpty {
            try? FileManager.default.createDirectory(
                at: ToneStorage.directory, withIntermediateDirectories: true
            )
            try? data.write(to: canonical, options: .atomic)
            ToneStorage.prepare()
        }
        return canonical.path
    }

    /// Explicit user import: validates the chosen file and writes it to the
    /// canonical private path. Never scans Documents for candidates.
    @discardableResult
    nonisolated static func importPairingFile(from source: URL) throws -> String {
        guard let data = try? Data(contentsOf: source),
              !data.isEmpty, data.count <= 1_048_576 else {
            throw PairingImportError.unreadable
        }
        let plist = try? PropertyListSerialization.propertyList(
            from: data, options: [], format: nil
        )
        guard let dictionary = plist as? [String: Any], !dictionary.isEmpty,
              dictionary.values.contains(where: { $0 is Data }) else {
            throw PairingImportError.invalidFormat
        }
        let destination = ToneStorage.pairingFileURL
        try FileManager.default.createDirectory(
            at: ToneStorage.directory, withIntermediateDirectories: true
        )
        try data.write(to: destination, options: .atomic)
        ToneStorage.prepare()
        return destination.path
    }

    /// Path where the pairing file is written or read from. 3.0 keeps one
    /// canonical record under Application Support/ToneZero; 2.x files are
    /// moved there once by `ToneStorage.migrateLegacyLayoutIfNeeded()`.
    nonisolated static func pairingFilePath() -> String {
        ToneStorage.pairingFileURL.path
    }

    /// Start the host and resolve with the pairing-file path, or throw.
    func startAndWait() async throws -> String {
        // If already running, cancel previous to allow clean restart
        if running {
            softCancel()
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return try await withCheckedThrowingContinuation { cont in
            pairContinuation = cont
            start()
        }
    }

    func softCancel() {
        // Invalidate any delayed keep-alive cleanup from an earlier run.
        session &+= 1
        stopAdvertising()
        KeepAlive.shared.stopAll()
        ToneZeroPinNotifier.clear()
        running = false
        pairingPIN = nil
        pairingStatus = "Cancelled"
        resolve(.failure(CancellationError()))
    }

    private func resolve(_ result: Result<String, Error>) {
        guard let cont = pairContinuation else { return }
        pairContinuation = nil
        cont.resume(with: result)
    }

    func start() {
        // A new pairing owns the keep-alive from here on. Older sessions'
        // callbacks and delayed stops check this number and become no-ops.
        session &+= 1
        let current = session
        stopAdvertising()
        KeepAlive.shared.stopAll()
        ToneZeroPinNotifier.clear()
        ToneZeroPinNotifier.requestAuthorization()
        running = true
        pairingPIN = nil
        pairingStatus = "Starting local host…"

        Task {
            ToneZeroLog.shared.append("pairing: start requested; probing local network")
            _ = await localNetwork.request()
            guard running, session == current else { return }

            KeepAlive.shared.begin()
            ToneZeroLog.shared.append("pairing: keepAlive audio started (background audio mode)")
            pairingStatus = "Broadcasting… open Settings to pair"
            runHost()
        }
    }

    // MARK: - Private

    private func runHost() {
        let bind = bindAddress
        let name = hostName
        let model = hostModel
        let outPath = Self.pairingFilePath()
        let altIRK = Self.storedAltIRK
        nonisolated(unsafe) let ctx = UnsafeMutableRawPointer(
            Unmanaged.passRetained(self).toOpaque()
        )

        DispatchQueue.global(qos: .userInitiated).async {
            ToneZeroLog.shared.append(
                "pairing: host starting bind=\(bind) name=\(name) model=\(model) identity=\(altIRK.isEmpty ? "new" : "reused")"
            )
            var result = ALPairResult()
            let rc = bind.withCString { bindC in
                name.withCString { nameC in
                    model.withCString { modelC in
                        outPath.withCString { outC in
                            altIRK.withCString { irkC in
                                al_pairing_run_host(
                                    bindC, 0, nameC, modelC, outC, irkC,
                                    pairReadyCallback, pairPinCallback, ctx, &result)
                            }
                        }
                    }
                }
            }

            let outcome: Outcome
            if rc == 0 {
                let issued = cStr(result.host_alt_irk_hex)
                if !issued.isEmpty { Self.storedAltIRK = issued }
                let devName = cStr(result.device_name)
                let filePath = cStr(result.pairing_file_path)
                outcome = .success(
                    name: devName.isEmpty ? "iPhone" : devName,
                    path: filePath.isEmpty ? outPath : filePath
                )
            } else {
                let msg = cStr(result.error)
                outcome = .failure(msg.isEmpty ? "pairing failed (rc=\(rc))" : msg)
            }
            al_pairing_result_free(&result)

            switch outcome {
            case let .success(devName, path):
                ToneZeroLog.shared.append(
                    "pairing: host returned OK device=\(devName) file=\((path as NSString).lastPathComponent)"
                )
            case let .failure(message):
                ToneZeroLog.shared.append("pairing: host returned FAILURE rc=\(rc) msg=\(message)")
            }

            DispatchQueue.main.async {
                Unmanaged<PairingController>.fromOpaque(ctx).release()
                self.finish(outcome)
            }
        }
    }

    private enum Outcome {
        case success(name: String, path: String)
        case failure(String)
    }

    private func finish(_ outcome: Outcome) {
        let finishedSession = session
        ToneZeroLog.shared.append("pairing: finished, restoring idle state")
        stopAdvertising()
        ToneZeroPinNotifier.clear()
        // Keep background alive for 5s so iOS doesn't kill the app before user returns from Settings.
        // Only the run that owns the current session may drop its own holder;
        // a pairing started again within those 5s keeps its keep-alive.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) { [weak self] in
            guard let self, self.session == finishedSession, !self.running else { return }
            KeepAlive.shared.end()
        }
        running = false
        pairingPIN = nil

        switch outcome {
        case let .success(name, path):
            let canonical = Self.syncCanonicalPairingFile(from: path)
            let size = (try? FileManager.default.attributesOfItem(atPath: canonical)[.size] as? Int) ?? 0
            if size == 0 {
                pairingStatus = "Failed: empty pairing file"
                resolve(.failure(PairingError.zeroBytes))
            } else {
                pairingStatus = "Paired: \(name) (\(size)B)"
                resolve(.success(canonical))
            }
        case let .failure(message):
            pairingStatus = "Failed: \(message)"
            resolve(.failure(PairingError.failed(message)))
        }
    }


    // MARK: Bonjour advertising

    fileprivate func startAdvertising(serviceID: String, port: Int32, txt: [String: Data]) {
        stopAdvertising()
        let service = NetService(
            domain: "",
            type: "_remotepairing-pairable-host._tcp.",
            name: serviceID,
            port: port
        )
        service.setTXTRecord(NetService.data(fromTXTRecord: txt))
        service.delegate = serviceLogger
        service.publish()
        netService = service
        ToneZeroLog.shared.append(
            "pairing: advertising requested serviceID=\(serviceID) port=\(port) txtKeys=\(txt.keys.sorted())"
        )
        pairingStatus = "Advertising — open Settings › Privacy & Security › Developer Mode"
    }

    fileprivate func presentPin(_ pin: String) {
        pairingPIN = pin
        pairingStatus = "Enter PIN \(pin) in Settings › Privacy & Security › Developer Mode › Pair with ToneZero"
        // The user is in Settings entering this code, so the app screen is not
        // visible. Surface the PIN there too (regardless of notification
        // authorization, which may have been denied).
        ToneZeroPinNotifier.post(pin: pin)
        ToneZeroLog.shared.append(
            "pairing: PIN GENERATED (value withheld) — a client connected and the handshake reached the PIN stage"
        )
    }

    private func stopAdvertising() {
        netService?.stop()
        netService = nil
    }
}

// MARK: - C callbacks

private let pairReadyCallback: ALPairReadyCb = { ctx, serviceID, port, keys, vals, count in
    guard let ctx = ctx, let serviceID = serviceID else { return }
    let controller = Unmanaged<PairingController>.fromOpaque(ctx).takeUnretainedValue()
    let id = String(cString: serviceID)

    var txt: [String: Data] = [:]
    if let keys = keys, let vals = vals {
        for i in 0..<Int(count) {
            guard let k = keys[i], let v = vals[i] else { continue }
            txt[String(cString: k)] = Data(String(cString: v).utf8)
        }
    }
    DispatchQueue.main.async {
        guard controller.running else { return }
        ToneZeroLog.shared.append(
            "pairing: listener ready serviceID=\(id) port=\(port) txtKeys=\(txt.keys.sorted())"
        )
        controller.startAdvertising(serviceID: id, port: Int32(port), txt: txt)
    }
}

private let pairPinCallback: ALPairPinCb = { pin, ctx in
    guard let ctx = ctx, let pin = pin else { return }
    let controller = Unmanaged<PairingController>.fromOpaque(ctx).takeUnretainedValue()
    let pinString = String(cString: pin)
    // Log from the callback thread: the main queue may be suspended while the
    // user is in Settings, which is precisely when this fires.
    ToneZeroLog.shared.append("pairing: PIN callback fired on background thread (value withheld)")
    DispatchQueue.main.async {
        guard controller.running else { return }
        controller.presentPin(pinString)
    }
}

private func cStr(_ ptr: UnsafeMutablePointer<CChar>?) -> String {
    guard let ptr = ptr else { return "" }
    return String(cString: ptr)
}

/// Surfaces Bonjour publish failures that `NetService.publish()` swallows.
/// Without a delegate a denied Local Network permission looks identical to a
/// working broadcast, which is exactly the ambiguity we need to remove.
private final class NetServiceLogger: NSObject, NetServiceDelegate {
    func netServiceDidPublish(_ sender: NetService) {
        ToneZeroLog.shared.append(
            "pairing: bonjour PUBLISHED name=\(sender.name) port=\(sender.port)"
        )
    }

    func netService(_ sender: NetService, didNotPublish errorDict: [String: NSNumber]) {
        ToneZeroLog.shared.append(
            "pairing: bonjour PUBLISH FAILED \(errorDict)"
        )
    }

    func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        ToneZeroLog.shared.append(
            "pairing: bonjour RESOLVE FAILED \(errorDict)"
        )
    }

    func netServiceDidStop(_ sender: NetService) {
        ToneZeroLog.shared.append("pairing: bonjour stopped name=\(sender.name)")
    }
}
