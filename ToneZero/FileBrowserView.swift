//
//  FileBrowserView.swift
//  ToneZero
//
//  Direct view of the two folders ToneZero owns: the original-tone backup in
//  the private Application Support folder (3.0 layout; 2.x kept it in
//  Documents) and the derived silence cache. Both live inside the app
//  container, so no third-party file tool is needed.
//

import SwiftUI
import UIKit

struct FileBrowserView: View {
    @Environment(\.dismiss) private var dismiss

    enum Folder: String, Identifiable {
        case backup
        case cache

        var id: String { rawValue }

        var title: String {
            switch self {
            case .backup: return String(localized: "Backup folder")
            case .cache: return String(localized: "Silence cache folder")
            }
        }

        var url: URL {
            switch self {
            case .backup: return TonePaths.backupDirectory
            case .cache: return TonePaths.cacheDirectory
            }
        }

        var emptyText: String {
            switch self {
            case .backup: return String(localized: "No original tone backup found on this device.")
            case .cache: return String(localized: "The silence cache has not been built yet.")
            }
        }
    }

    let folder: Folder

    @State private var files: [StoredFile] = []
    @State private var shareItems: [Any] = []
    @State private var showingShare = false
    @State private var notice: String?

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(verbatim: folder.url.path)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                        Button {
                            UIPasteboard.general.string = folder.url.path
                            notice = String(localized: "Path copied")
                        } label: {
                            Label("Copy path", systemImage: "doc.on.doc")
                                .font(.footnote)
                        }
                        .buttonStyle(.borderless)
                    }
                } header: {
                    Text("Folder path")
                } footer: {
                    Text("This is the folder ToneZero uses on this device. Its exact location differs between a normal install and a LiveContainer guest, so the path is shown as the live value rather than a fixed one.")
                        .font(.footnote)
                }

                Section {
                    if files.isEmpty {
                        Text(folder.emptyText)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(files) { file in
                            fileRow(file)
                        }
                    }
                } header: {
                    Text("Files")
                } footer: {
                    Text("Tap a file to share it. These are the bytes on this device; exporting keeps a copy before a reinstall clears them.")
                        .font(.footnote)
                }

                if let notice {
                    Section {
                        Label(notice, systemImage: "checkmark.circle.fill")
                            .font(.footnote)
                            .foregroundStyle(ToneDesign.signal)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(ToneBackdrop())
            .navigationTitle(folder.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear(perform: reload)
            .sheet(isPresented: $showingShare) {
                ActivitySheet(items: shareItems)
            }
        }
    }

    private func fileRow(_ file: StoredFile) -> some View {
        Button {
            shareItems = [file.url]
            showingShare = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "doc.fill")
                    .foregroundStyle(ToneDesign.signal)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: file.displayName)
                        .font(.subheadline.monospaced())
                        .foregroundStyle(.primary)
                    HStack(spacing: 5) {
                        Text(verbatim: file.sizeText)
                        if let date = file.modified {
                            Text(verbatim: "·")
                            Text(verbatim: Self.dateFormatter.string(from: date))
                        }
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "square.and.arrow.up")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
    }

    private func reload() {
        let fm = FileManager.default
        let dir = folder.url
        let names = (try? fm.contentsOfDirectory(atPath: dir.path)) ?? []
        files = names.sorted().map { name in
            StoredFile(url: dir.appending(path: name), displayName: name, fm: fm)
        }
        notice = nil
    }
}

#Preview {
    FileBrowserView(folder: .backup)
}
