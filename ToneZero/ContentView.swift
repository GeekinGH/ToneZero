import SwiftUI
import ToneAccess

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

        // Migrate the old Documents layout (2.x and pre-build50 3.0 betas)
        // before anything reads the pairing record or status journal. The
        // original-tone backup stays in Documents/ToneZeroBackups and is what
        // exposes the app folder in Files for the direct channel's carrier.
        let migratedLegacyLayout = ToneStorage.migrateLegacyLayoutIfNeeded()
        ToneZeroOnboarding.noteLegacyDataMigrated(migratedLegacyLayout)
        ToneZeroLog.shared.append(
            "log: storage ready (private=\(ToneStorage.directory.path), backups=\(ToneStorage.backupDirectory.path)), "
                + "legacy layout \(migratedLegacyLayout ? "migrated" : "none"), guide=\(ToneZeroOnboarding.guideLabel)"
        )

        // Install before any Airlift call so the Rust side can explain what the
        // pairing host is doing — or why it never saw a connection.
        ToneZeroRustLog.install()
        AirliftDiagnostics.install { message in
            ToneZeroLog.shared.append(message)
        }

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
            tunnelActive: { NetworkStatus.loopbackTunnelActive },
            // The paired route is only usable while Wi-Fi and the loopback
            // tunnel are both up; the direct route never reads this.
            pairedTransportReady: {
                NetworkStatus.wifiActive && NetworkStatus.loopbackTunnelActive
            }
        )
    }

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environmentObject(ToneScreenModel.shared)
                // The app ships its night palette only; keep system chrome,
                // sheets and alerts dark even when the phone is in light mode.
                .preferredColorScheme(.dark)
        }
    }
}
