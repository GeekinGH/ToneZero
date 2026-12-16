//
//  AboutView.swift
//  ToneZero
//
//  Version, licence, third-party credits and update source. Rewritten for the
//  3.0 design; no dependency on the legacy service.
//

import SwiftUI
import UIKit

struct AboutView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var sourceCopied = false

    private let repositoryURL = "https://github.com/GeekinGH/ToneZero"
    private let sourceURL = "https://raw.githubusercontent.com/GeekinGH/ToneZero/main/altstore-source.json"
    private let licenseURL = "https://github.com/GeekinGH/ToneZero/blob/main/LICENSE"
    private let airbeepURL = "https://github.com/LinkPass888/AirBeep"
    private let referenceURL = "https://github.com/jiutinglifeng/ios-calltone-silence"
    private let automationReferenceURL = "https://github.com/YiHoooong/AirliftSilence-iOS"
    private let automationLicenseURL = "https://github.com/YiHoooong/AirliftSilence-iOS/blob/main/LICENSE"
    private let hotd0gURL = "https://github.com/lostfnm/hotd0g"
    private let facetURL = "https://github.com/huami1314/Facet"
    private let aircardURL = "https://github.com/mak5er/AirCard-iOS"

    private static let firstChange = "2026-11-28"

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: ToneDesign.sectionSpacing) {
                    versionCard
                    licenseCard
                    creditsCard
                    repositoryCard
                }
                .padding(.horizontal, ToneDesign.pagePadding)
                .frame(maxWidth: 720, alignment: .leading)
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
            .background(ToneBackdrop())
            .navigationTitle("About & License")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    // MARK: - Version

    private var versionCard: some View {
        ToneCard {
            VStack(alignment: .leading, spacing: 8) {
                Label("About & License", systemImage: "info.circle")
                    .font(.headline)
                LabeledContent("Version", value: BuildChannel.displayVersion)
                if let beta = BuildChannel.betaLabel {
                    Label(
                        String(format: String(localized: "Local test build (%@) — not a published release. Behaviour may still change before it ships."), beta),
                        systemImage: "hammer.fill"
                    )
                    .font(.footnote)
                    .foregroundStyle(ToneDesign.amber)
                }
                Text(String(
                    format: String(localized: "ToneZero is free software released under GPL-3.0. It incorporates the hotd0g disclosure-tone access shim (by way of Facet) and the AirCard / Airlift tunnel client; see Credits. © 2026 ToneZero contributors. First ToneZero change %@; this build is version %@."),
                    Self.firstChange,
                    BuildChannel.displayVersion
                ))
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Licence

    private var licenseCard: some View {
        ToneCard {
            VStack(alignment: .leading, spacing: 8) {
                Label("License", systemImage: "doc.text")
                    .font(.headline)
                Text("This program comes with ABSOLUTELY NO WARRANTY. It is free software distributed under the GNU General Public License v3.0, and you may redistribute it under the same licence.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if let url = URL(string: licenseURL) {
                    Link("Read the GPL-3.0 licence", destination: url)
                        .font(.footnote)
                }
            }
        }
    }

    // MARK: - Credits

    private var creditsCard: some View {
        ToneCard {
            VStack(alignment: .leading, spacing: 12) {
                Label("Credits", systemImage: "heart")
                    .font(.headline)
                creditRow(
                    "ToneZero began as a rework of AirBeep (GPL-3.0). It keeps AirBeep's pairing, loopback tunnel and container-access pipeline, but replaces the fixed bundled silence with silence generated from this device's own tone — the fixed files could stop call recording. ToneZero is a separate project, not an AirBeep release.",
                    links: [("AirBeep reference", airbeepURL)]
                )
                creditRow(
                    "The disclosure-tone access shim is Facet's implementation of hotd0g, both GPL-3.0. The full source and licence notices ship with the app.",
                    links: [
                        ("hotd0g reference", hotd0gURL),
                        ("Facet reference", facetURL),
                    ]
                )
                creditRow(
                    "The Airlift tunnel client is built from AirCard-iOS (MIT) through additive patches.",
                    links: [("AirCard-iOS reference", aircardURL)]
                )
                creditRow(
                    "Dynamic, on-device silence generation draws on the approach from ios-calltone-silence: it reads this device's original tone and makes a matching silent one.",
                    links: [("ios-calltone-silence reference", referenceURL)]
                )
                creditRow(
                    "AppIntents, the tonezero URL scheme and the pairing-code notification are adapted from AirliftSilence-iOS (MIT).",
                    links: [
                        ("AirliftSilence-iOS reference", automationReferenceURL),
                        ("AirliftSilence-iOS MIT license", automationLicenseURL),
                    ]
                )
            }
        }
    }

    private func creditRow(
        _ text: LocalizedStringKey,
        links: [(title: LocalizedStringKey, url: String)]
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: "•")
                    .foregroundStyle(Color.secondary)
                Text(text)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(links.enumerated()), id: \.offset) { _, link in
                if let url = URL(string: link.url) {
                    Link(link.title, destination: url)
                        .font(.footnote)
                        .padding(.leading, 16)
                }
            }
        }
    }

    // MARK: - Repository

    private var repositoryCard: some View {
        ToneCard {
            VStack(alignment: .leading, spacing: 8) {
                Label("Repository & Updates", systemImage: "arrow.down.circle")
                    .font(.headline)
                if let url = URL(string: repositoryURL) {
                    Link(destination: url) {
                        Label("GitHub repository", systemImage: "chevron.left.forwardslash.chevron.right")
                    }
                    Text("Source code and releases. If you received this IPA from someone else, this is where updates come from.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("AltStore / SideStore source")
                        .font(.subheadline.weight(.medium))
                    Text(sourceURL)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .foregroundStyle(.secondary)
                    Button {
                        UIPasteboard.general.string = sourceURL
                        sourceCopied = true
                    } label: {
                        Label(
                            sourceCopied ? "Source URL copied" : "Copy source URL",
                            systemImage: sourceCopied ? "checkmark.circle.fill" : "doc.on.doc"
                        )
                        .font(.footnote)
                    }
                    .buttonStyle(.bordered)
                    Text("Paste this URL into your sideloading app to add the source. If the source cannot be added in your region, download the IPA from Releases on the repository page instead.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

#Preview {
    AboutView()
}
