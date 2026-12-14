//
//  SetupDesign.swift
//  ToneZero
//
//  The shared visual language for the setup and diagnostics screens. Before
//  this, each inherited screen used its own ad-hoc spacing, corner radii and
//  icon sizes — the residue of a different app's layout. Centralising those
//  values gives every step the same look and makes a future design change a
//  single edit rather than a hunt through three files.
//
//  These are presentation-only helpers: no device access, no state, no
//  business decisions.
//

import SwiftUI

enum SetupDesign {
    /// Generous outer padding used by full-screen steps.
    static let screenPadding: CGFloat = 24
    /// Space between the major blocks inside a step.
    static let blockSpacing: CGFloat = 20
    /// Radius for a grouped card.
    static let cardRadius: CGFloat = 16
    /// Radius for an inset row inside a card.
    static let rowRadius: CGFloat = 12

    /// The large leading icon used at the top of each step.
    static func stepIcon(_ name: String, tint: Color = .orange) -> some View {
        Image(systemName: name)
            .font(.system(size: 46, weight: .semibold))
            .foregroundStyle(tint)
            .accessibilityHidden(true)
    }

    /// The step's title, in one consistent place and size.
    static func stepTitle(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.largeTitle.bold())
    }

    /// A grouped card background applied to content blocks.
    static func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: cardRadius))
    }
}

/// A single labelled status row (icon + label + trailing value), used by the
/// Wi-Fi / tunnel diagnostic views. Replaces the previous per-screen copies.
struct SetupStatusRow: View {
    let symbol: String
    let label: LocalizedStringKey
    let value: String
    var valueIsGood = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .frame(width: 20)
                .foregroundStyle(valueIsGood ? Color.green : Color.secondary)
            Text(label)
            Spacer(minLength: 8)
            Text(verbatim: value)
                .font(.footnote.monospaced())
                .multilineTextAlignment(.trailing)
                .foregroundStyle(valueIsGood ? Color.green : Color.secondary)
        }
    }
}
