import Combine
import Network
import SwiftUI
import UniformTypeIdentifiers
import UIKit

/// Completes the two prerequisites used by the AirLift backend:
/// an on-device pairing record and the LocalDevVPN loopback connection.
struct ToneZeroAirliftSetupView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var pairing = PairingController.shared
    @StateObject private var wifiMonitor = AirliftWiFiMonitor()

    /// A pairing that exists but is empty is not usable, and treating it as
    /// paired would show "Check and enter" against a record that cannot dial.
    @State private var paired = {
        let path = PairingController.pairingFilePath()
        let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int) ?? 0
        return size > 0
    }()
    @State private var connected = false
    @State private var checking = false
    @State private var pairingError: String?
    @State private var connectionError: String?
    @State private var isImportingPairingFile = false
    @State private var pendingAction: PairingAction?

    var body: some View {
        NavigationStack {
            Group {
                switch wifiMonitor.status {
                case .checking:
                    AirliftWiFiCheckingView()
                case .disconnected:
                    AirliftWiFiRequiredView()
                case .connected:
                    if connected {
                        readyView
                    } else if paired {
                        AirliftVPNView(
                            connectionError: connectionError,
                            checking: checking,
                            onCheck: checkConnection,
                            onPairAgain: requestRepair
                        )
                    } else {
                        AirliftPairingView(
                            running: pairing.running,
                            pin: pairing.pairingPIN,
                            error: pairingError,
                            onStart: requestStart,
                            onImportPairingFile: {
                                isImportingPairingFile = true
                            },
                            onDevicePairingSupported: SystemCompatibility.supportsOnDevicePairing
                        )
                    }
                }
            }
            .navigationTitle("Airlift Setup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        pairing.softCancel()
                        dismiss()
                    }
                }
                // A second copy of the share action, next to the pairing that
                // reads the file. The visible row lives in Settings › Airlift;
                // this is the shortcut for someone already on this screen.
                ToolbarItem(placement: .confirmationAction) {
                    if let url = pairingFileURL {
                        ShareLink(item: url) {
                            Label("Share pairing file", systemImage: "square.and.arrow.up")
                        }
                    }
                }
            }
            .sheet(isPresented: $isImportingPairingFile) {
                PairingFilePickerView { urls in
                    if let url = urls.first {
                        importPairingFile(from: url)
                    }
                }
            }
            .alert(
                "Replace the pairing file?",
                isPresented: Binding(
                    get: { pendingAction != nil },
                    set: { if !$0 { pendingAction = nil } }
                )
            ) {
                Button("Cancel", role: .cancel) { pendingAction = nil }
                Button("Continue", role: .destructive) { performPendingAction() }
            } message: {
                Text("Pairing writes a new record over the current pairing file. If reading or changing the tones already works on this device, export the pairing file first (the share button on this screen).")
            }
        }
    }

    /// The pairing record, when it exists and is non-empty. Non-empty matters:
    /// an empty record cannot dial, and offering to share it would suggest it
    /// is worth keeping.
    private var pairingFileURL: URL? {
        let path = PairingController.pairingFilePath()
        let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int) ?? 0
        guard size > 0 else { return nil }
        return URL(fileURLWithPath: path)
    }

    /// Identifies which action was waiting for the overwrite confirmation.
    private enum PairingAction: Int, Identifiable {
        case repair
        case start

        var id: Int { rawValue }
    }

    private func requestRepair() {
        // Re-pairing keeps the existing file until the new pairing succeeds,
        // but it can still be overwritten or left half-written, so warn first.
        pendingAction = .repair
    }

    private func requestStart() {
        if existingPairingFileSize() > 0 {
            pendingAction = .start
        } else {
            beginPairing()
        }
    }

    private func performPendingAction() {
        guard let action = pendingAction else { return }
        pendingAction = nil
        switch action {
        case .repair:
            paired = false
            pairingError = nil
            connectionError = nil
        case .start:
            beginPairing()
        }
    }

    private func existingPairingFileSize() -> Int {
        let path = PairingController.pairingFilePath()
        let attrs = try? FileManager.default.attributesOfItem(atPath: path)
        return attrs?[.size] as? Int ?? 0
    }

    private func importPairingFile(from url: URL) {
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if accessing {
                url.stopAccessingSecurityScopedResource()
            }
        }
        guard let data = try? Data(contentsOf: url), !data.isEmpty else {
            pairingError = "The selected file is empty or could not be read."
            return
        }
        let adopted = PairingController.syncCanonicalPairingFile(from: url.path)
        ToneZeroLog.shared.append("imported pairing file: \(url.path)")
        if FileManager.default.fileExists(atPath: adopted) {
            paired = true
            pairingError = nil
        } else {
            pairingError = "The pairing file could not be adopted."
        }
    }

    private var readyView: some View {
        VStack(spacing: SetupDesign.blockSpacing) {
            Spacer()
            SetupDesign.stepIcon("checkmark.circle.fill", tint: .green)
            SetupDesign.stepTitle("Airlift Ready")
            SetupDesign.card {
                Text("Pairing and LocalDevVPN are ready. Return to ToneZero to read or change the recording tones.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
            Spacer()
            Button("Done") {
                dismiss()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .frame(maxWidth: .infinity)
        }
        .padding(SetupDesign.screenPadding)
    }

    private func beginPairing() {
        guard !pairing.running else { return }
        pairingError = nil

        let fm = FileManager.default
        let target = URL(fileURLWithPath: PairingController.pairingFilePath())
        // Kept in a subfolder so the "any plist in Documents" adoption scan
        // never mistakes this safety copy for the real pairing record.
        let safetyDirectory = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appending(path: "PairingSafety", directoryHint: .isDirectory)
        let safety = safetyDirectory.appending(path: "aircard_pairing.plist")
        let hadExisting = existingPairingFileSize() > 0
        if hadExisting {
            try? fm.createDirectory(at: safetyDirectory, withIntermediateDirectories: true)
            try? fm.removeItem(at: safety)
            try? fm.copyItem(at: target, to: safety)
            ToneZeroLog.shared.append("pairing: saved pre-pairing safety copy")
        }

        Task {
            do {
                _ = try await pairing.startAndWait()
                paired = true
                try? fm.removeItem(at: safety)
            } catch {
                // A failed pairing must never cost a pairing record that was
                // already usable, so put the previous one back.
                if hadExisting, fm.fileExists(atPath: safety.path) {
                    try? fm.removeItem(at: target)
                    try? fm.copyItem(at: safety, to: target)
                    ToneZeroLog.shared.append("pairing: restored previous pairing file after failure")
                }
                pairingError = error.localizedDescription
            }
        }
    }

    private func checkConnection() {
        guard !checking else { return }
        checking = true
        connectionError = nil
        Task {
            defer { checking = false }
            do {
                _ = try await TendiesEngine.shared.detectPosterBoardContainer(
                    pairingPath: PairingController.pairingFilePath()
                )
                connected = true
            } catch {
                connectionError = error.localizedDescription
            }
        }
    }
}

/// UIDocumentPicker wrapper for importing an on-device pairing plist.
/// Uses `asCopy: true` (same approach as AirCard) so iOS copies the file into
/// the app sandbox, avoiding security-scoped read failures on in-place URLs.
struct PairingFilePickerView: UIViewControllerRepresentable {
    let onPick: ([URL]) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        var contentTypes: [UTType] = []
        contentTypes.append(.propertyList)
        if let plistType = UTType(filenameExtension: "plist") {
            contentTypes.append(plistType)
        }
        contentTypes.append(.data)

        let picker = UIDocumentPickerViewController(forOpeningContentTypes: contentTypes, asCopy: true)
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = false
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let parent: PairingFilePickerView

        init(_ parent: PairingFilePickerView) {
            self.parent = parent
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard !urls.isEmpty else { return }
            parent.onPick(urls)
            parent.dismiss()
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            parent.dismiss()
        }
    }
}

#Preview {
    ToneZeroAirliftSetupView()
}
