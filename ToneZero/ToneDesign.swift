//
//  ToneDesign.swift
//  ToneZero
//
//  The shared visual language for every screen: a palette drawn from the app
//  icon — deep navy surfaces, an electric azure signal that runs into cyan,
//  amber cautions — rounded typography, hairline panels and press-responsive
//  controls. The night palette is always on: it is the app's identity, in
//  both system appearances. One set of tokens and components keeps every
//  screen coherent and makes a style change a single edit.
//

import SwiftUI
import UIKit

enum ToneDesign {
    static let pagePadding: CGFloat = 20
    static let cardPadding: CGFloat = 18
    static let cardRadius: CGFloat = 24
    static let rowRadius: CGFloat = 16
    static let sectionSpacing: CGFloat = 18

    // MARK: Palette

    /// The brand colour taken from the icon's waveform: deep electric blue on
    /// paper, luminous cyan-blue at night. It marks "silent / confirmed"
    /// states and primary actions.
    static let signal = dynamic(light: 0x155EEF, dark: 0x5FC9FF)
    /// The cyan end of the icon gradient, used to finish primary fills.
    static let signalBright = dynamic(light: 0x1FA8FF, dark: 0x8FE7FF)
    /// Text and glyphs drawn on top of the signal fill.
    static let onSignal = dynamic(light: 0xFFFFFF, dark: 0x04142E)
    static let accent: Color = signal

    /// Screen background: cool paper by day, the icon's deep navy by night.
    static let canvas = dynamic(light: 0xEEF3FB, dark: 0x040A18)
    /// Panel fill, one step above the canvas.
    static let surface = dynamic(light: 0xFFFFFF, dark: 0x0C1730)
    /// Recessed rows and controls inside a panel.
    static let surfaceRaised = dynamic(light: 0xE4ECF8, dark: 0x142342)

    static let ink = dynamic(light: 0x0B1B3A, dark: 0xEAF3FF)
    static let inkSecondary = dynamic(light: 0x4E6182, dark: 0x9AB0D2)
    static let inkTertiary = dynamic(light: 0x8496B4, dark: 0x5D7196)
    static let line = dynamic(light: 0x0B1B3A, dark: 0xFFFFFF, lightAlpha: 0.10, darkAlpha: 0.10)

    static let amber = dynamic(light: 0xA86400, dark: 0xFFC266)
    static let danger = dynamic(light: 0xBE3A34, dark: 0xFF8A80)
    /// The paired (Airlift) route uses an indigo violet so it stays distinct
    /// from the azure direct route without reading as a warning.
    static let paired = dynamic(light: 0x5A46D6, dark: 0xB4A4FF)

    // MARK: Typography

    static let display = Font.system(size: 28, weight: .heavy, design: .rounded)
    static let title = Font.system(size: 21, weight: .bold, design: .rounded)
    static let headline = Font.system(size: 17, weight: .bold, design: .rounded)
    static let rowTitle = Font.system(size: 16, weight: .semibold, design: .rounded)
    static let label = Font.system(size: 11, weight: .bold, design: .rounded)
    static let button = Font.system(size: 17, weight: .bold, design: .rounded)
    static let mono = Font.system(.footnote, design: .monospaced)

    /// The app always uses its night palette — "dark mode" is the designed
    /// identity, not an optional theme. The light parameters stay in the
    /// token list only so the palette remains easy to extend; both system
    /// appearances resolve to the dark values (the Info.plist key
    /// `UIUserInterfaceStyle` = Dark and the root `.preferredColorScheme(.dark)`
    /// make system chrome and sheets match too).
    static func dynamic(
        light: UInt32,
        dark: UInt32,
        lightAlpha: CGFloat = 1,
        darkAlpha: CGFloat = 1
    ) -> Color {
        Color(uiColor: UIColor(hex: dark, alpha: darkAlpha))
    }
}

private extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha
        )
    }
}

/// The full-screen backdrop: a soft azure-to-cyan glow at the top, drawn from
/// the icon's light on the always-dark canvas. No strokes or arcs — a plain
/// gradient never competes with content or reads as an artefact. The glow
/// breathes very slowly, like light moving through deep water; Reduce Motion
/// keeps it still at full strength.
struct ToneBackdrop: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var glow = true

    var body: some View {
        ZStack {
            ToneDesign.canvas
            GeometryReader { proxy in
                ZStack {
                    RadialGradient(
                        colors: [
                            ToneDesign.signal.opacity(0.24),
                            .clear
                        ],
                        center: UnitPoint(x: 0.22, y: 0.0),
                        startRadius: 0,
                        endRadius: proxy.size.width * 1.0
                    )
                    RadialGradient(
                        colors: [
                            ToneDesign.signalBright.opacity(0.16),
                            .clear
                        ],
                        center: UnitPoint(x: 0.86, y: 0.06),
                        startRadius: 0,
                        endRadius: proxy.size.width * 0.85
                    )
                }
                .opacity(glow ? 1.0 : 0.70)
            }
        }
        .ignoresSafeArea()
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 6.5).repeatForever(autoreverses: true)) {
                glow = false
            }
        }
    }
}

// MARK: - Brand motion

/// The TONEZERO wordmark, sized for the page header instead of the navigation
/// bar. It stays compact (27 pt) and carries three quiet motions so the mark
/// reads as alive: a soft signal-coloured bloom breathes behind the glyphs
/// (4 s), a soft ripple of light (three thin cyan-edged crests in a seamlessly
/// repeating pattern) washes across the whole word — including the final O —
/// about every 5.2 s, and the leading dot sends out an expanding ring every
/// 2.4 s like a beacon in deep water. Reduce Motion freezes all three, leaving
/// a still mark.
///
/// The ripple is driven frame by frame by `TimelineView` and masked by the
/// wordmark text at a fixed width: masking the moving gradient directly (as
/// builds 57–58 did) centred the mask over the moving band instead of over
/// the word, so the light only seemed to reach the middle letters.
struct ToneWordmark: View {
    var size: CGFloat = 27
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulsing = false
    @State private var glowing = false
    @State private var startedAt = Date()

    var body: some View {
        HStack(spacing: 8) {
            dot
            letters
                .overlay { ripple }
        }
        .onAppear {
            startedAt = Date()
            guard !reduceMotion else { return }
            withAnimation(.easeOut(duration: 2.4).repeatForever(autoreverses: false)) {
                pulsing = true
            }
            withAnimation(.easeInOut(duration: 4.0).repeatForever(autoreverses: true)) {
                glowing = true
            }
        }
    }

    /// A solid signal dot with a ring that expands and fades, repeated.
    private var dot: some View {
        ZStack {
            Circle()
                .stroke(ToneDesign.signalBright.opacity(0.72), lineWidth: 1.4)
                .frame(width: 18, height: 18)
                .scaleEffect(pulsing ? 1.9 : 0.65)
                .opacity(pulsing ? 0 : 0.9)
            Circle()
                .fill(ToneDesign.signal)
                .frame(width: 8, height: 8)
                .shadow(color: ToneDesign.signal.opacity(0.95), radius: 7)
        }
        .frame(width: 20, height: 20)
    }

    private var letters: some View {
        Text(verbatim: "TONEZERO")
            .font(.system(size: size, weight: .black, design: .rounded))
            .tracking(size * 0.16)
            .foregroundStyle(
                // Slightly dimmer than pure ink so the passing ripple crests
                // clearly light sections of the word instead of adding white
                // to already-white letters.
                LinearGradient(
                    colors: [ToneDesign.ink.opacity(0.66), ToneDesign.ink.opacity(0.40)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .background {
                // Bloom behind the glyphs: same text, blurred, breathing on
                // a 4 s cycle so the mark glows like something under water.
                Text(verbatim: "TONEZERO")
                    .font(.system(size: size, weight: .black, design: .rounded))
                    .tracking(size * 0.16)
                    .foregroundStyle(ToneDesign.signal)
                    .blur(radius: 9)
                    .opacity(glowing ? 0.60 : 0.24)
                    .blendMode(.plusLighter)
            }
            .accessibilityLabel("ToneZero")
    }

    private var ripple: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let height = proxy.size.height
            if reduceMotion {
                Color.clear
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                    let cycle = 5.2
                    let elapsed = timeline.date.timeIntervalSince(startedAt)
                    let progress = CGFloat((elapsed / cycle).truncatingRemainder(dividingBy: 1))
                    let patternWidth = width * 1.25
                    ZStack(alignment: .topLeading) {
                        HStack(spacing: 0) {
                            ripplePattern(width: patternWidth, height: height)
                            ripplePattern(width: patternWidth, height: height)
                        }
                        .offset(x: -progress * patternWidth)
                    }
                    .frame(width: width, height: height, alignment: .topLeading)
                    .clipped()
                }
                .mask(alignment: .leading) {
                    // Mask at the word's own fixed width, outside the moving
                    // pattern, so the crests light every letter all the way to
                    // the final O.
                    Text(verbatim: "TONEZERO")
                        .font(.system(size: size, weight: .black, design: .rounded))
                        .tracking(size * 0.16)
                        .frame(width: width, alignment: .leading)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// One repeating tile of the ripple: three soft crests spaced evenly, with
    /// clear water at both ends so the tile wraps without a visible seam.
    private func ripplePattern(width: CGFloat, height: CGFloat) -> some View {
        LinearGradient(
            stops: [
                .init(color: .clear, location: 0.00),
                .init(color: ToneDesign.signalBright.opacity(0.0), location: 0.07),
                .init(color: ToneDesign.signalBright.opacity(0.66), location: 0.11),
                .init(color: Color.white.opacity(0.98), location: 0.16),
                .init(color: ToneDesign.signalBright.opacity(0.66), location: 0.21),
                .init(color: ToneDesign.signalBright.opacity(0.0), location: 0.25),
                .init(color: ToneDesign.signalBright.opacity(0.0), location: 0.36),
                .init(color: ToneDesign.signalBright.opacity(0.50), location: 0.40),
                .init(color: Color.white.opacity(0.88), location: 0.44),
                .init(color: ToneDesign.signalBright.opacity(0.50), location: 0.48),
                .init(color: ToneDesign.signalBright.opacity(0.0), location: 0.52),
                .init(color: ToneDesign.signalBright.opacity(0.0), location: 0.63),
                .init(color: ToneDesign.signalBright.opacity(0.66), location: 0.67),
                .init(color: Color.white.opacity(0.98), location: 0.72),
                .init(color: ToneDesign.signalBright.opacity(0.66), location: 0.77),
                .init(color: ToneDesign.signalBright.opacity(0.0), location: 0.81),
                .init(color: .clear, location: 1.00)
            ],
            startPoint: .leading,
            endPoint: .trailing
        )
        .frame(width: width, height: height + 8)
        .blendMode(.plusLighter)
    }
}

// MARK: - Scenario scenes

/// One-shot decorative scenes tied to real success moments:
///
/// - `silence`: when silence has been written, two cyan ripples leave the
///   status dial and a small shoal of fireflies drifts upward with a gentle
///   sway — "the deep sea going quiet".
/// - `lock` / `unlock`: amber fireflies spiral inward to the lock glyph and a
///   ring closes around it; unlocking releases cyan fireflies outward with a
///   ring expanding from the lock.
///
/// Purely decorative: it never intercepts touches, the canvas only renders
/// while a scene is playing, and with Reduce Motion it does nothing at all
/// (the toast already confirms the action).
struct ToneFireflyRitual: View {
    enum Mode {
        case silence
        case lockToggle
    }

    enum Kind {
        case silence
        case lock
        case unlock
    }

    let mode: Mode
    let cue: ToneMotionCue?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var active: Kind?
    @State private var startedAt: Date?
    @State private var playTask: Task<Void, Never>?

    private var duration: Double {
        switch active {
        case .silence: return 2.6
        case .lock, .unlock: return 1.6
        case nil: return 0
        }
    }

    var body: some View {
        Group {
            if let active, let startedAt, !reduceMotion {
                TimelineView(.animation) { timeline in
                    let elapsed = timeline.date.timeIntervalSince(startedAt)
                    Canvas { context, size in
                        guard elapsed >= 0, elapsed <= duration else { return }
                        draw(&context, size: size, kind: active, t: elapsed)
                    }
                }
            }
        }
        .frame(width: 380, height: 380)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: cue) { _, newCue in
            guard let newCue, matches(newCue.kind) else { return }
            play(newCue.kind)
        }
        .onDisappear {
            playTask?.cancel()
            playTask = nil
        }
    }

    private func matches(_ kind: ToneMotionCue.Kind) -> Bool {
        switch mode {
        case .silence:
            return kind == .silence
        case .lockToggle:
            return kind == .lock || kind == .unlock
        }
    }

    private func play(_ kind: ToneMotionCue.Kind) {
        playTask?.cancel()
        let scene: Kind
        switch kind {
        case .silence: scene = .silence
        case .lock: scene = .lock
        case .unlock: scene = .unlock
        }
        active = scene
        startedAt = Date()
        let life = (scene == .silence ? 2.6 : 1.6) + 0.25
        playTask = Task {
            try? await Task.sleep(for: .seconds(life))
            guard !Task.isCancelled else { return }
            active = nil
            startedAt = nil
        }
    }

    // MARK: Drawing

    private func draw(_ context: inout GraphicsContext, size: CGSize, kind: Kind, t: Double) {
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        switch kind {
        case .silence:
            drawSilence(&context, center: center, t: t)
        case .lock:
            drawLock(&context, center: center, t: t)
        case .unlock:
            drawUnlock(&context, center: center, t: t)
        }
    }

    /// Deterministic pseudo-random in 0..<1 so every frame of a scene uses the
    /// same particle parameters without storing an array in state.
    private func rnd(_ index: Int, _ salt: Int) -> Double {
        let value = sin(Double(index) * 12.9898 + Double(salt) * 78.233) * 43758.5453
        return value - floor(value)
    }

    private func clamp01(_ value: Double) -> Double {
        min(max(value, 0), 1)
    }

    private func easeOutCubic(_ p: Double) -> Double {
        1 - pow(1 - p, 3)
    }

    private func easeInCubic(_ p: Double) -> Double {
        p * p * p
    }

    private func drawFirefly(
        _ context: inout GraphicsContext,
        at point: CGPoint,
        radius: CGFloat,
        color: Color,
        opacity: Double
    ) {
        guard opacity > 0.01 else { return }
        let glowRadius = radius * 2.4
        let glowRect = CGRect(
            x: point.x - glowRadius,
            y: point.y - glowRadius,
            width: glowRadius * 2,
            height: glowRadius * 2
        )
        var glow = context
        glow.addFilter(.blur(radius: radius * 1.4))
        glow.fill(Path(ellipseIn: glowRect), with: .color(color.opacity(opacity * 0.6)))
        let coreRect = CGRect(
            x: point.x - radius,
            y: point.y - radius,
            width: radius * 2,
            height: radius * 2
        )
        context.fill(Path(ellipseIn: coreRect), with: .color(Color.white.opacity(opacity * 0.92)))
    }

    private func drawSilence(_ context: inout GraphicsContext, center: CGPoint, t: Double) {
        // Two ripples leaving the dial.
        for ripple in 0..<2 {
            let delay = Double(ripple) * 0.22
            let p = (t - delay) / 1.05
            guard p > 0, p < 1 else { continue }
            let radius = 54 + CGFloat(easeOutCubic(p)) * 128
            let opacity = (1 - p) * (1 - p) * 0.78
            context.stroke(
                Path(ellipseIn: CGRect(
                    x: center.x - radius,
                    y: center.y - radius,
                    width: radius * 2,
                    height: radius * 2
                )),
                with: .color(ToneDesign.signalBright.opacity(opacity)),
                lineWidth: 2.2 * (1 - CGFloat(p) * 0.55)
            )
        }
        // Fireflies rise from the ring around the dial, sway and dim out.
        let count = 12
        for i in 0..<count {
            let delay = rnd(i, 1) * 0.55
            let p = (t - delay) / (1.55 + rnd(i, 2) * 0.6)
            guard p > 0, p < 1 else { continue }
            let angle = rnd(i, 3) * .pi * 2
            let startRadius = 34 + rnd(i, 4) * 34
            let rise = 100 + rnd(i, 5) * 90
            let sway = 6 + rnd(i, 6) * 10
            let swayFrequency = 1.4 + rnd(i, 7) * 1.2
            let phase = rnd(i, 8) * 6
            let x = center.x + CGFloat(
                cos(angle) * startRadius
                    + sin(p * .pi * 2 * swayFrequency + phase) * sway * (0.4 + p)
            )
            let y = center.y + CGFloat(sin(angle) * startRadius * 0.7 - rise * easeOutCubic(p)) - CGFloat(p * 26)
            let fadeIn = clamp01(p / 0.18)
            let fadeOut = clamp01((1 - p) / 0.42)
            let radius = 1.8 + rnd(i, 9) * 2.2
            let tint = i % 3 == 0 ? ToneDesign.signal : ToneDesign.signalBright
            drawFirefly(
                &context,
                at: CGPoint(x: x, y: y),
                radius: CGFloat(radius),
                color: tint,
                opacity: fadeIn * fadeOut
            )
        }
    }

    private func drawLock(_ context: inout GraphicsContext, center: CGPoint, t: Double) {
        // A ring closing around the lock.
        let ringP = clamp01(t / 1.15)
        let ringRadius = 132 - CGFloat(easeOutCubic(ringP)) * 96
        let ringOpacity = (1 - ringP) * 0.6
        if ringOpacity > 0.01 {
            context.stroke(
                Path(ellipseIn: CGRect(
                    x: center.x - ringRadius,
                    y: center.y - ringRadius,
                    width: ringRadius * 2,
                    height: ringRadius * 2
                )),
                with: .color(ToneDesign.amber.opacity(ringOpacity)),
                lineWidth: 1.8
            )
        }
        // Amber fireflies spiral inward and gather at the lock.
        let count = 12
        for i in 0..<count {
            let delay = rnd(i, 1) * 0.25
            let p = clamp01((t - delay) / 1.25)
            guard p > 0 else { continue }
            let startAngle = rnd(i, 2) * .pi * 2
            let startRadius = 86 + rnd(i, 3) * 56
            let swirl = (0.28 + rnd(i, 4) * 0.55) * (1 - p)
            let angle = startAngle + swirl
            let r = startRadius * (1 - easeInCubic(p))
            let fadeIn = clamp01(p / 0.15)
            let fadeOut = clamp01((1 - p) / 0.18)
            let radius = 1.8 + rnd(i, 5) * 2.0
            drawFirefly(
                &context,
                at: CGPoint(
                    x: center.x + CGFloat(cos(angle) * r),
                    y: center.y + CGFloat(sin(angle) * r)
                ),
                radius: CGFloat(radius),
                color: ToneDesign.amber,
                opacity: fadeIn * fadeOut
            )
        }
        // A short amber flash when they arrive.
        let flashP = clamp01((t - 1.05) / 0.5)
        if flashP > 0, flashP < 1 {
            drawFirefly(
                &context,
                at: center,
                radius: CGFloat(8 + flashP * 16),
                color: ToneDesign.amber,
                opacity: (1 - flashP) * 0.9
            )
        }
    }

    private func drawUnlock(_ context: inout GraphicsContext, center: CGPoint, t: Double) {
        // A ring opening from the lock.
        let ringP = clamp01(t / 1.2)
        let ringRadius = 30 + CGFloat(easeOutCubic(ringP)) * 118
        let ringOpacity = (1 - ringP) * 0.65
        if ringOpacity > 0.01 {
            context.stroke(
                Path(ellipseIn: CGRect(
                    x: center.x - ringRadius,
                    y: center.y - ringRadius,
                    width: ringRadius * 2,
                    height: ringRadius * 2
                )),
                with: .color(ToneDesign.signalBright.opacity(ringOpacity)),
                lineWidth: 1.8
            )
        }
        // Cyan fireflies scatter outward from the lock and fade.
        let count = 12
        for i in 0..<count {
            let delay = rnd(i, 1) * 0.12
            let p = clamp01((t - delay) / 1.3)
            guard p > 0 else { continue }
            let baseAngle = rnd(i, 2) * .pi * 2
            let startRadius = 6 + rnd(i, 3) * 10
            let endRadius = 82 + rnd(i, 4) * 70
            let swirl = (0.25 + rnd(i, 5) * 0.5) * easeOutCubic(p)
            let r = startRadius + (endRadius - startRadius) * easeOutCubic(p)
            let angle = baseAngle + swirl
            let fadeIn = clamp01(p / 0.12)
            let fadeOut = clamp01((1 - p) / 0.45)
            let radius = 1.8 + rnd(i, 6) * 2.2
            let tint = i % 3 == 0 ? ToneDesign.signal : ToneDesign.signalBright
            drawFirefly(
                &context,
                at: CGPoint(
                    x: center.x + CGFloat(cos(angle) * r),
                    y: center.y + CGFloat(sin(angle) * r)
                ),
                radius: CGFloat(radius),
                color: tint,
                opacity: fadeIn * fadeOut
            )
        }
    }
}

// MARK: - Surfaces

/// A hairline-bordered panel used for every content block.
struct ToneCard<Content: View>: View {
    private let content: Content
    private let padding: CGFloat

    init(padding: CGFloat = ToneDesign.cardPadding, @ViewBuilder content: () -> Content) {
        self.content = content()
        self.padding = padding
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(padding)
            .background {
                RoundedRectangle(cornerRadius: ToneDesign.cardRadius, style: .continuous)
                    .fill(ToneDesign.surface)
                    .overlay {
                        RoundedRectangle(cornerRadius: ToneDesign.cardRadius, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.06), .clear],
                                    startPoint: .top,
                                    endPoint: .center
                                )
                            )
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: ToneDesign.cardRadius, style: .continuous)
                            .strokeBorder(ToneDesign.line, lineWidth: 1)
                    }
                    .shadow(color: Color.black.opacity(0.18), radius: 20, x: 0, y: 10)
            }
    }
}

/// A hairline divider that follows the theme.
struct ToneDivider: View {
    var body: some View {
        Rectangle()
            .fill(ToneDesign.line)
            .frame(height: 1)
    }
}

/// A small uppercase section label with a signal glyph.
struct ToneSectionLabel: View {
    let title: LocalizedStringKey
    let symbol: String

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(ToneDesign.signal)
            Text(title)
                .font(ToneDesign.label)
                .textCase(.uppercase)
                .tracking(1.4)
                .foregroundStyle(ToneDesign.inkSecondary)
        }
    }
}

/// A tinted rounded square holding a glyph — the app's repeating icon motif.
struct ToneIconTile: View {
    let symbol: String
    var tint: Color = ToneDesign.signal
    var size: CGFloat = 34

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(
                tint.opacity(0.14),
                in: RoundedRectangle(cornerRadius: size * 0.31, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: size * 0.31, style: .continuous)
                    .strokeBorder(tint.opacity(0.22), lineWidth: 1)
            }
    }
}

/// A large stage glyph for the wizard headers.
struct ToneStageIcon: View {
    let symbol: String
    var tint: Color = ToneDesign.signal

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 26, weight: .semibold))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(tint)
            .frame(width: 58, height: 58)
            .background(
                tint.opacity(0.14),
                in: RoundedRectangle(cornerRadius: 19, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 19, style: .continuous)
                    .strokeBorder(tint.opacity(0.26), lineWidth: 1)
            }
    }
}

// MARK: - Text & hints

/// A footnote with a small leading icon. Icons make the notes scannable
/// instead of a wall of grey text.
struct ToneHint: View {
    let symbol: String
    let message: String
    var tint: Color = ToneDesign.inkSecondary

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 16, alignment: .center)
                .padding(.top, 1)
            Text(message)
                .font(.footnote)
                .foregroundStyle(ToneDesign.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A tinted notice with an icon tile, a title and a body.
struct ToneBanner: View {
    let symbol: String
    let title: LocalizedStringKey
    let message: String
    var tint: Color = ToneDesign.amber

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ToneIconTile(symbol: symbol, tint: tint)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(ToneDesign.headline)
                    .foregroundStyle(ToneDesign.ink)
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(ToneDesign.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            tint.opacity(0.10),
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(tint.opacity(0.28), lineWidth: 1)
        }
    }
}

/// A compact status capsule, e.g. the remembered route badge.
struct TonePill: View {
    let symbol: String
    let title: LocalizedStringKey
    var tint: Color = ToneDesign.inkSecondary

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .bold))
            Text(title)
                .font(.system(size: 13, weight: .bold, design: .rounded))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(tint.opacity(0.12), in: Capsule())
        .overlay {
            Capsule().strokeBorder(tint.opacity(0.26), lineWidth: 1)
        }
    }
}

/// A single labelled status row: icon, label and trailing value.
struct ToneStatusRow: View {
    let symbol: String
    let label: LocalizedStringKey
    let value: String
    var valueIsGood = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .frame(width: 20)
                .foregroundStyle(valueIsGood ? ToneDesign.signal : ToneDesign.inkTertiary)
            Text(label)
                .foregroundStyle(ToneDesign.ink)
            Spacer(minLength: 8)
            Text(verbatim: value)
                .font(ToneDesign.mono)
                .multilineTextAlignment(.trailing)
                .foregroundStyle(valueIsGood ? ToneDesign.signal : ToneDesign.inkSecondary)
        }
    }
}

// MARK: - Rows

/// The content of a settings/navigation row: icon tile, title, optional
/// trailing text and a chevron. Used inside buttons and share links.
struct ToneRowLabel: View {
    let title: LocalizedStringKey
    let symbol: String
    var tint: Color = ToneDesign.signal
    var trailingText: String? = nil
    var showsChevron = true

    var body: some View {
        HStack(spacing: 12) {
            ToneIconTile(symbol: symbol, tint: tint)
            Text(title)
                .font(ToneDesign.rowTitle)
                .foregroundStyle(ToneDesign.ink)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 8)
            if let trailingText, !trailingText.isEmpty {
                Text(verbatim: trailingText)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(ToneDesign.inkSecondary)
            }
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(ToneDesign.inkTertiary)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

/// A tappable row built on `ToneRowLabel`.
struct ToneNavRow: View {
    let title: LocalizedStringKey
    let symbol: String
    var tint: Color = ToneDesign.signal
    var trailingText: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ToneRowLabel(title: title, symbol: symbol, tint: tint, trailingText: trailingText)
        }
        .buttonStyle(TonePressStyle())
    }
}

/// A selectable option card with a radio ring (silence lengths).
struct ToneChoiceCard: View {
    let title: String
    let detail: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    Circle()
                        .strokeBorder(
                            selected ? ToneDesign.signal : ToneDesign.inkTertiary.opacity(0.5),
                            lineWidth: 2
                        )
                        .frame(width: 20, height: 20)
                    if selected {
                        Circle()
                            .fill(ToneDesign.signal)
                            .frame(width: 10, height: 10)
                    }
                }
                .padding(.top, 2)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: title)
                        .font(ToneDesign.rowTitle)
                        .foregroundStyle(ToneDesign.ink)
                    Text(verbatim: detail)
                        .font(.caption)
                        .foregroundStyle(ToneDesign.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(13)
            .background(
                selected ? ToneDesign.signal.opacity(0.10) : ToneDesign.surfaceRaised,
                in: RoundedRectangle(cornerRadius: ToneDesign.rowRadius, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: ToneDesign.rowRadius, style: .continuous)
                    .strokeBorder(
                        selected ? ToneDesign.signal.opacity(0.45) : ToneDesign.line,
                        lineWidth: 1
                    )
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(TonePressStyle())
    }
}

// MARK: - Controls

/// Press feedback for every custom control: a quick inward scale and dim,
/// bottom-out easing, no colour or layout animation.
struct TonePressStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(isEnabled ? (configuration.isPressed ? 0.88 : 1) : 0.38)
            .animation(.easeOut(duration: 0.16), value: configuration.isPressed)
    }
}

/// A full-width prominent action button.
struct TonePrimaryButton: View {
    let title: LocalizedStringKey
    let symbol: String
    var tint: Color = ToneDesign.signal
    var gradientEnd: Color? = nil
    var foreground: Color = ToneDesign.onSignal
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .bold))
                Text(title)
                    .font(ToneDesign.button)
            }
            .foregroundStyle(foreground)
            .frame(maxWidth: .infinity)
            .frame(height: 56)
            .background {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [tint, gradientEnd ?? tint.opacity(0.80)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    // A still bright hairline (build 60: the rotating
                    // "firefly" edge read as a spinning light instead of a
                    // calm deep-sea surface, so the button stays quiet and
                    // only responds to presses).
                    .overlay {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
                    }
                    .shadow(color: tint.opacity(0.30), radius: 14, x: 0, y: 8)
            }
        }
        .buttonStyle(TonePressStyle())
    }
}

/// A full-width secondary action button.
struct ToneSecondaryButton: View {
    let title: LocalizedStringKey
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(ToneDesign.signal)
                Text(title)
                    .font(ToneDesign.button)
                    .foregroundStyle(ToneDesign.ink)
            }
            .frame(maxWidth: .infinity)
            // Same 56 pt height as the primary button and the Home change-log
            // row so the action stack and the log card read as one rhythm.
            .frame(height: 56)
            .background(
                ToneDesign.surface,
                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(ToneDesign.line, lineWidth: 1)
            }
        }
        .buttonStyle(TonePressStyle())
    }
}

/// A compact capsule action used next to rows and in the wizard footer.
struct ToneChipButton: View {
    let title: LocalizedStringKey
    var symbol: String? = nil
    var tint: Color = ToneDesign.signal
    var filled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 13, weight: .bold))
                }
                Text(title)
                    .font(.system(size: 15, weight: .bold, design: .rounded))
            }
            .foregroundStyle(filled ? ToneDesign.onSignal : tint)
            .padding(.horizontal, 18)
            .frame(minHeight: 46)
            .background {
                if filled {
                    Capsule().fill(
                        LinearGradient(
                            colors: [tint, tint.opacity(0.82)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay {
                        Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
                    }
                } else {
                    Capsule()
                        .fill(ToneDesign.surface)
                        .overlay(Capsule().strokeBorder(ToneDesign.line, lineWidth: 1))
                }
            }
        }
        .buttonStyle(TonePressStyle())
    }
}

/// A small inline capsule link (e.g. "Check", "Unlock in Settings").
struct ToneLinkChip: View {
    let title: LocalizedStringKey
    let symbol: String
    var tint: Color = ToneDesign.signal
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundStyle(tint)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(tint.opacity(0.12), in: Capsule())
                .overlay(Capsule().strokeBorder(tint.opacity(0.26), lineWidth: 1))
        }
        .buttonStyle(TonePressStyle())
    }
}
