//
//  JournalView.swift
//  ToneZero
//
//  The change log: what ToneZero last knows about the device, as recorded
//  events. Reading it never touches the device.
//

import SwiftUI
import ToneCore

struct JournalView: View {
    @ObservedObject private var status = ToneZeroStatusStore.shared
    @Environment(\.dismiss) private var dismiss

    @State private var confirmingClear = false

    private var events: [ToneZeroStatusStore.Event] {
        status.record.events.reversed()
    }

    var body: some View {
        NavigationStack {
            List {
                if events.isEmpty {
                    Text("Nothing recorded yet.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(events) { event in
                        eventRow(event)
                    }
                }
                Section {
                    Button("Clear history", role: .destructive) {
                        confirmingClear = true
                    }
                    .disabled(events.isEmpty)
                } footer: {
                    Text("Clearing removes this history only. The backup and the tones on the device are untouched.")
                        .font(.footnote)
                }
            }
            .scrollContentBackground(.hidden)
            .background(ToneBackdrop())
            .navigationTitle("Change Log")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .alert("Clear the change log?", isPresented: $confirmingClear) {
                Button("Clear", role: .destructive) { status.clearEvents() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The current status stays as it is; only the history is removed.")
            }
        }
    }

    private func eventRow(_ event: ToneZeroStatusStore.Event) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol(for: event.kind))
                .foregroundStyle(tint(for: event.kind))
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                label(for: event.kind)
                    .font(.subheadline)
                Text(verbatim: ToneZeroStamp.short(event.at))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    private func label(for kind: ToneZeroStatusStore.Event.Kind) -> Text {
        switch kind {
        case .applied: return Text("Silence applied")
        case .restored: return Text("Original tones restored")
        case .verifiedSilent: return Text("Check: silenced")
        case .verifiedOriginal: return Text("Check: original tones")
        case .lost: return Text("Silence lost")
        case .reboot: return Text("Device restarted")
        case .environment: return Text("System environment changed")
        case .migrated: return Text("Upgraded · no earlier record")
        }
    }

    private func symbol(for kind: ToneZeroStatusStore.Event.Kind) -> String {
        switch kind {
        case .applied: return "speaker.slash.fill"
        case .restored: return "arrow.uturn.backward.circle.fill"
        case .verifiedSilent: return "checkmark.seal.fill"
        case .verifiedOriginal: return "checkmark.seal"
        case .lost: return "exclamationmark.triangle.fill"
        case .reboot: return "power"
        case .environment: return "gearshape"
        case .migrated: return "clock.arrow.circlepath"
        }
    }

    private func tint(for kind: ToneZeroStatusStore.Event.Kind) -> Color {
        switch kind {
        case .applied, .lost: return ToneDesign.amber
        case .restored, .verifiedSilent: return ToneDesign.signal
        default: return ToneDesign.inkSecondary
        }
    }
}

#Preview {
    JournalView()
}
