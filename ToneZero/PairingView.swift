//
//  PairingView.swift
//  ToneZero
//
//  The paired-channel setup: Wi-Fi, pairing file, and the loopback tunnel.
//  Fresh design; the pairing mechanics reuse PairingController unchanged.
//

import SwiftUI
import UniformTypeIdentifiers

struct PairingView: View {
    @StateObject private var pairing = PairingController.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    @State private var wifiUp = false
    @State private var tunnelUp = false
    @State private var pairingError: String?
    @State private var checking = false
    @State private var connectionError: String?
    @State private var connected = false
    @State private var showingImporter = false
    @State private var pairingFileURL: URL?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: ToneDesign.sectionSpacing) {
                    header
                    wifiCard
                    pairingCard
                    vpnCard
                }
                .padding(ToneDesign.pagePadding)
                .frame(maxWidth: 680, alignment: .leading)
            }
            .background(ToneBackdrop())
            .navigationTitle("Pairing Setup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        if pairing.running { pairing.softCancel() }
                        dismiss()
                    }
                }
            }
            .sheet(isPresented: $showingImporter) {
                PairingFilePickerView { urls in
                    if let url = urls.first {
                        importPairingFile(from: url)
                    }
                }
            }
            .onAppear { refresh() }
            .onChange(of: scenePhase) { _, phase in
                // Coming back from LocalDevVPN must flip the tunnel rows and
                // re-enable Check connection without leaving the sheet.
                if phase == .active { refresh() }
            }
            .onDisappear {
                // Leaving the page ends the pairing host: no Bonjour
                // broadcast and no keep-alive audio should outlive the sheet.
                if pairing.running { pairing.softCancel() }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: "link.badge.plus")
                .font(.system(size: 40, weight: .semibold))
                .foregroundStyle(ToneDesign.amber)
            Text("Pair this iPhone")
                .font(.title3.bold())
            Text("Pairing lets ToneZero reach the system tone files through the paired channel.")
                .font(.body)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Wi-Fi

    private var wifiCard: some View {
        ToneCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("Connection")
                    .font(.headline)
                ToneStatusRow(symbol: "wifi", label: "Wi-Fi",
                              value: wifiUp ? String(localized: "Connected") : String(localized: "Not connected"),
                              valueIsGood: wifiUp)
                ToneStatusRow(symbol: "network", label: "Loopback tunnel",
                              value: tunnelUp ? String(localized: "Connected") : String(localized: "Not connected"),
                              valueIsGood: tunnelUp)
                Text("LocalDevVPN does not work over cellular — connect to Wi-Fi first.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Pairing

    private var pairingCard: some View {
        ToneCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("Pairing file")
                    .font(.headline)
                if let url = pairingFileURL {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(ToneDesign.signal)
                        Text("Pairing file found")
                        Spacer()
                        ShareLink(item: url) {
                            Image(systemName: "square.and.arrow.up")
                        }
                        .accessibilityLabel("Share pairing file")
                    }
                    .font(.subheadline)
                } else {
                    Text("No pairing file yet")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if pairing.running {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Waiting for pairing…")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                if let pin = pairing.pairingPIN {
                    Text(pin)
                        .font(.largeTitle.monospacedDigit())
                        .frame(maxWidth: .infinity)
                }
                if let pairingError {
                    Text(pairingError)
                        .font(.footnote)
                        .foregroundStyle(ToneDesign.danger)
                }
                Button {
                    beginPairing()
                } label: {
                    Label(pairing.running ? "Waiting for pairing…" : "Start pairing",
                          systemImage: "link")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(ToneDesign.amber)
                .controlSize(.large)
                .disabled(pairing.running)

                if pairing.running {
                    Button(role: .destructive) {
                        pairCancel()
                    } label: {
                        Label("Cancel pairing", systemImage: "xmark.circle")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                }

                Button {
                    showingImporter = true
                } label: {
                    Label("Import pairing file", systemImage: "square.and.arrow.down")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)

                Text("On iOS 27+ you can pair on the device itself: Settings › Privacy & Security › Developer Mode › Pair with ToneZero. The six-dot screen wants your unlock passcode, not the pairing code.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - VPN

    private var vpnCard: some View {
        ToneCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("Loopback tunnel")
                    .font(.headline)
                Text("Open LocalDevVPN, tap Connect, then return to ToneZero.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Button {
                    openLocalDevVPN()
                } label: {
                    Label("Open LocalDevVPN", systemImage: "network")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                if let connectionError {
                    Text(connectionError)
                        .font(.footnote)
                        .foregroundStyle(ToneDesign.danger)
                }
                if connected {
                    Label("Connection works", systemImage: "checkmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(ToneDesign.signal)
                }
                Button {
                    checkConnection()
                } label: {
                    if checking {
                        ProgressView("Checking connection…")
                            .frame(maxWidth: .infinity)
                    } else {
                        Text("Check connection")
                            .frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(ToneDesign.amber)
                .controlSize(.large)
                .disabled(checking || !wifiUp || !tunnelUp)
            }
        }
    }

    // MARK: - Actions

    private func refresh() {
        wifiUp = NetworkStatus.wifiActive
        tunnelUp = NetworkStatus.loopbackTunnelActive
        let path = PairingController.pairingFilePath()
        let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int) ?? 0
        pairingFileURL = size > 0 ? URL(fileURLWithPath: path) : nil
    }

    private func beginPairing() {
        guard !pairing.running else { return }
        pairingError = nil
        Task {
            do {
                _ = try await pairing.startAndWait()
                refresh()
            } catch is CancellationError {
                // User cancelled from this page: not an error.
            } catch {
                pairingError = error.localizedDescription
            }
        }
    }

    private func pairCancel() {
        pairingError = nil
        pairing.softCancel()
        refresh()
    }

    private func checkConnection() {
        guard !checking else { return }
        // A tunnel-off check used to sit in the native dial for ~18 s. Name
        // the missing piece immediately instead, and let the button stay
        // disabled until the rows turn green.
        refresh()
        guard wifiUp else {
            connectionError = String(localized: "ToneZero reaches the system tone files through the LocalDevVPN tunnel, and that tunnel does not work over cellular. Connect to Wi-Fi and try again.")
            return
        }
        guard tunnelUp else {
            connectionError = String(localized: "Wi-Fi is connected, but the loopback tunnel is not. Open LocalDevVPN, tap Connect, then return to ToneZero.")
            return
        }
        checking = true
        connectionError = nil
        connected = false
        Task {
            defer { checking = false }
            do {
                NetworkStatus.syncTargetHostsToAirlift()
                _ = try await TendiesEngine.shared.detectPosterBoardContainer(
                    pairingPath: PairingController.pairingFilePath()
                )
                connected = true
            } catch {
                connectionError = error.localizedDescription
            }
        }
    }

    private func importPairingFile(from url: URL) {
        pairingError = nil
        do {
            let path = try PairingController.importPairingFile(from: url)
            ToneZeroLog.shared.append("pairing: imported \(url.lastPathComponent) → \(path)")
            refresh()
        } catch {
            pairingError = error.localizedDescription
        }
    }

    private func openLocalDevVPN() {
        let appURL = URL(string: "localdevvpn://")!
        let storeURL = URL(string: "https://apps.apple.com/app/id6755608044")!
        UIApplication.shared.open(appURL) { opened in
            guard !opened else { return }
            DispatchQueue.main.async {
                UIApplication.shared.open(storeURL)
            }
        }
    }
}

/// Document picker for importing a pairing plist (copied into the sandbox).
struct PairingFilePickerView: UIViewControllerRepresentable {
    let onPick: ([URL]) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        var contentTypes: [UTType] = [.propertyList, .data]
        if let plist = UTType(filenameExtension: "plist") {
            contentTypes.append(plist)
        }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: contentTypes, asCopy: true)
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = false
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let parent: PairingFilePickerView
        init(_ parent: PairingFilePickerView) { self.parent = parent }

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
    PairingView()
}
