//
//  AdvancedView.swift
//  ToneZero
//
//  Loopback diagnostics: a custom device IP and the live interface table.
//

import SwiftUI

struct AdvancedView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var customHost = TargetHostConfig.custom ?? ""
    @State private var validationError: String?
    @State private var savedNotice: String?
    @State private var interfaces: [NetworkStatus.Interface] = []

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Custom Device IP")
                            .font(.headline)
                        Text(String(format: String(localized: "The loopback connection dials this address. Leave it blank to use the built-in default (%@)."), TargetHostConfig.buildDefault))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    TextField("10.7.0.1", text: $customHost)
                        .keyboardType(.numbersAndPunctuation)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.body.monospaced())
                        .onChange(of: customHost) {
                            savedNotice = nil
                            validationError = TargetHostConfig.validate(customHost)
                        }
                    if let validationError {
                        Label(validationError, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(ToneDesign.danger)
                    }
                    HStack(spacing: 12) {
                        Button("Save") { save() }
                            .buttonStyle(.borderedProminent)
                            .disabled(validationError != nil || (customHost.isEmpty && !TargetHostConfig.isCustomized))
                        if TargetHostConfig.isCustomized {
                            Button("Reset to Default", role: .destructive) { reset() }
                                .buttonStyle(.bordered)
                        }
                    }
                    if let savedNotice {
                        Label(savedNotice, systemImage: "checkmark.circle.fill")
                            .font(.footnote)
                            .foregroundStyle(ToneDesign.signal)
                    }
                }

                Section("Current Connection") {
                    LabeledContent("Target", value: TargetHostConfig.effective)
                    LabeledContent("Wi-Fi", value: NetworkStatus.wifiActive
                        ? String(localized: "Connected")
                        : String(localized: "Not connected"))
                    LabeledContent("Tunnel", value: NetworkStatus.tunnelInterfaceAddress ?? String(localized: "Not connected"))
                }

                Section {
                    if interfaces.isEmpty {
                        Text("No interfaces reported.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(NetworkStatus.keyInterfaces(in: interfaces)) { iface in
                            interfaceRow(iface)
                        }
                        let others = NetworkStatus.otherInterfaces(in: interfaces)
                        if !others.isEmpty {
                            DisclosureGroup {
                                ForEach(others) { iface in
                                    interfaceRow(iface)
                                }
                            } label: {
                                Text(verbatim: String(
                                    format: String(localized: "Show all %d interfaces"),
                                    others.count
                                ))
                            }
                        }
                    }
                } header: {
                    Text("Network Interfaces")
                } footer: {
                    Text("Only the interfaces that carry traffic are listed. The rest belong to iOS — loopback, AirDrop, AirPlay, IPsec side channels, spare SIM planes.")
                        .font(.footnote)
                }
            }
            .scrollContentBackground(.hidden)
            .background(ToneBackdrop())
            .navigationTitle("Loopback Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                customHost = TargetHostConfig.custom ?? ""
                interfaces = NetworkStatus.interfaces()
                validationError = TargetHostConfig.validate(customHost)
            }
        }
    }

    private func interfaceRow(_ iface: NetworkStatus.Interface) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: iface.name)
                    .font(.body.monospaced())
                if let role = interfaceRole(iface) {
                    Text(role)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Text(verbatim: iface.ipv4 ?? iface.ipv6 ?? "—")
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
        }
    }

    private func interfaceRole(_ iface: NetworkStatus.Interface) -> String? {
        if NetworkStatus.isTunnelInterface(iface.name) { return String(localized: "Tunnel") }
        if iface.name == "en0" { return String(localized: "Wi-Fi") }
        return nil
    }

    private func save() {
        validationError = TargetHostConfig.validate(customHost)
        guard validationError == nil else { return }
        TargetHostConfig.custom = customHost
        NetworkStatus.syncTargetHostsToAirlift()
        savedNotice = String(localized: "Saved")
        interfaces = NetworkStatus.interfaces()
    }

    private func reset() {
        TargetHostConfig.custom = nil
        NetworkStatus.syncTargetHostsToAirlift()
        customHost = ""
        savedNotice = String(localized: "Reset to default")
        interfaces = NetworkStatus.interfaces()
    }
}

#Preview {
    AdvancedView()
}
