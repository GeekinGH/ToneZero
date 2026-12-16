//
//  LogView.swift
//  ToneZero
//
//  The runtime log, readable on the phone. Newest entry at the bottom.
//

import SwiftUI

struct LogView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var text = ""
    @State private var exportURL: URL?

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(verbatim: text)
                    .font(.caption.monospaced())
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(ToneDesign.cardPadding)
                    .textSelection(.enabled)
            }
            .background(ToneBackdrop())
            .navigationTitle("Runtime Log")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if let exportURL {
                        ShareLink(item: exportURL) {
                            Image(systemName: "square.and.arrow.up")
                        }
                        .accessibilityLabel("Export Log")
                    }
                }
            }
            .onAppear {
                text = ToneZeroLog.shared.exportText()
                exportURL = ToneZeroLog.shared.exportFile()
            }
        }
    }
}

#Preview {
    LogView()
}
