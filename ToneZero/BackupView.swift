//
//  BackupView.swift
//  ToneZero
//
//  Listen to the saved originals and to the tones currently installed on the
//  device. File management (export, import, delete, re-back up) lives in
//  FileBrowserView, reached from Settings › Manage backup files.
//

import SwiftUI
import ToneCore

struct BackupView: View {
    @EnvironmentObject private var model: ToneScreenModel
    @StateObject private var player = TonePreviewPlayer.shared
    @Environment(\.dismiss) private var dismiss

    @State private var backups: [StoredFile] = []
    @State private var systemTones: [StoredFile] = []
    @State private var systemData: [String: Data] = [:]
    @State private var loudness: [String: ToneSilenceMeasurement] = [:]
    @State private var reading = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if backups.isEmpty {
                        Text("No original tone backup found on this device.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(backups) { entry in
                            backupRow(entry)
                        }
                    }
                } header: {
                    Text("Saved originals")
                } footer: {
                    Text("Tap a row to listen. To export, import, delete or refresh these files, use Manage backup files in Settings.")
                        .font(.footnote)
                }

                Section {
                    if reading {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("Reading the tones on the device…")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    } else if systemTones.isEmpty {
                        Text("Tap the button to read the tones installed on the device now.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(systemTones) { item in
                            systemRow(item)
                        }
                    }
                    Button {
                        readSystemTones()
                    } label: {
                        Label(reading ? "Reading…" : "Read system tones", systemImage: "waveform")
                    }
                    .disabled(reading || model.isBusy)
                } header: {
                    Text("Tones on the device")
                } footer: {
                    Text("Reads the disclosure tones currently installed, so you can compare them with the saved originals.")
                        .font(.footnote)
                }
            }
            .scrollContentBackground(.hidden)
            .background(ToneBackdrop())
            .navigationTitle("Play tones")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear { reload() }
        }
    }

    // MARK: - Rows

    private func backupRow(_ entry: StoredFile) -> some View {
        Button {
            if entry.exists {
                player.toggle(id: "backup-\(entry.displayName)", fileURL: entry.url)
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: player.playingID == "backup-\(entry.displayName)" ? "stop.circle.fill" : "play.circle.fill")
                    .foregroundStyle(entry.exists ? ToneDesign.amber : ToneDesign.inkSecondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: entry.displayName)
                        .font(.subheadline)
                    Text(verbatim: detailText(for: "backup-\(entry.displayName)", fallback: entry.sizeText))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
        }
        .buttonStyle(.plain)
        .disabled(!entry.exists)
    }

    /// Reads the tones currently installed and lets the user play the copy,
    /// the same preview the saved-original rows offer, without placing a call.
    private func systemRow(_ item: StoredFile) -> some View {
        let id = "system-\(item.displayName)"
        let playable = systemData[item.displayName] != nil
        return Button {
            guard let data = systemData[item.displayName] else { return }
            player.toggle(
                id: id, data: data,
                pathExtension: (item.displayName as NSString).pathExtension
            )
        } label: {
            HStack(spacing: 10) {
                Image(systemName: player.playingID == id ? "stop.circle.fill" : "play.circle.fill")
                    .foregroundStyle(playable ? Color.accentColor : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: item.displayName)
                        .font(.subheadline)
                        .foregroundStyle(playable ? .primary : .secondary)
                    Text(verbatim: detailText(for: "system-\(item.displayName)", fallback: item.sizeText))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
        }
        .buttonStyle(.plain)
        .disabled(!playable)
    }

    /// Size plus the decoded waveform's length and peak, when measurable.
    private func detailText(for name: String, fallback: String) -> String {
        guard let measured = loudness[name] else { return fallback }
        let level = measured.isSilent ? String(localized: "silent") : measured.peakLabel
        return "\(fallback) · \(measured.durationLabel) · \(level)"
    }

    // MARK: - Actions

    private func reload() {
        let fm = FileManager.default
        backups = ToneFileCatalog.standard.map { file in
            StoredFile(
                url: TonePaths.backupDirectory.appending(path: file.backupName),
                displayName: file.name,
                fm: fm
            )
        }
        // Measure the saved copies so the row can show duration and peak,
        // not just a byte count. Decoding runs off the main thread.
        let targets: [(String, URL)] = ToneFileCatalog.standard.map { file in
            ("backup-\(file.name)", TonePaths.backupDirectory.appending(path: file.backupName))
        }
        Task {
            let measured = await Task.detached(priority: .utility) {
                Self.measure(targets)
            }.value
            loudness.merge(measured) { _, new in new }
        }
    }

    private func readSystemTones() {
        reading = true
        Task {
            let data = await model.readSystemTones()
            let outcome = await Task.detached(priority: .userInitiated) {
                measuredSystemTones(data)
            }.value
            systemTones = outcome.rows
            systemData = outcome.bytes
            loudness.merge(outcome.measured) { _, new in new }
            reading = false
        }
    }

    private nonisolated static func measure(_ targets: [(String, URL)]) -> [String: ToneSilenceMeasurement] {
        var measured: [String: ToneSilenceMeasurement] = [:]
        for (key, url) in targets {
            guard let data = try? Data(contentsOf: url),
                  let value = ToneSilence.measure(data, pathExtension: url.pathExtension) else { continue }
            measured[key] = value
        }
        return measured
    }
}

private struct SystemToneOutcome: Sendable {
    let rows: [StoredFile]
    let bytes: [String: Data]
    let measured: [String: ToneSilenceMeasurement]
}

private nonisolated func measuredSystemTones(_ data: [Data?]) -> SystemToneOutcome {
    var measured: [String: ToneSilenceMeasurement] = [:]
    var bytesByName: [String: Data] = [:]
    let rows = ToneFileCatalog.standard.enumerated().map { index, file -> StoredFile in
        let bytes = data.indices.contains(index) ? data[index] : nil
        if let bytes {
            bytesByName[file.name] = bytes
            measured["system-\(file.name)"] = ToneSilence.measure(
                bytes, pathExtension: file.originalExtension
            )
        }
        return StoredFile(
            url: URL(fileURLWithPath: file.systemPath),
            displayName: file.name,
            exists: bytes != nil,
            size: bytes?.count ?? 0,
            modified: nil
        )
    }
    return SystemToneOutcome(rows: rows, bytes: bytesByName, measured: measured)
}

#Preview {
    BackupView()
        .environmentObject(ToneScreenModel.shared)
}
