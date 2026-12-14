import SwiftUI

@main
struct ToneZeroApp: App {
    init() {
        // The very first line, so a log can prove it covers a whole process.
        // Without it a buffer cleared mid-session looks exactly like one whose
        // launch header never got written, and the two call for different
        // investigations. The pid tells a resumed process from a fresh one.
        ToneZeroLog.shared.append(
            "log: process start pid=\(ProcessInfo.processInfo.processIdentifier)"
                + " at \(ToneZeroLog.stamp())"
        )

        // Install before any Airlift call so the Rust side can explain what the
        // pairing host is doing — or why it never saw a connection.
        ToneZeroRustLog.install()

        // One line that identifies the build and the silence cache in an
        // exported log. A background run's outcome depends on both, and a log
        // without them cannot be diagnosed after the fact.
        ToneZeroLog.shared.append(
            "app: \(BuildChannel.logLabel), \(SilenceCache.describe())"
        )

        // Wire the 3.0 packages exactly once. The pairing path and tunnel
        // state are value reads supplied to the composition root; no tone-file
        // probe happens here — the wizard owns the one-time channel detection.
        AppComposition.shared = AppComposition(
            pairingPath: { PairingController.pairingFilePath() },
            tunnelActive: { NetworkStatus.loopbackTunnelActive }
        )
    }

    var body: some Scene {
        WindowGroup {
            ToneZeroRootView()
        }
    }
}
