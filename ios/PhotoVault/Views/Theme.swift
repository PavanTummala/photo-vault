import SwiftUI
import UIKit

/// Photo Vault design language: a product-grade app wearing a painting.
///
/// Big-company structure (tab bar, cards, labeled icon buttons, section
/// headers, 8pt spacing) faithful to the original surreal minimalism:
/// - Rothko: vast soft-edged fields of color, almost nothing on them
/// - Magritte: a single floating orb, an arch doorway, a horizon line
/// - Dalí: one soft melting form
/// - Hokusai: deep ink blues
/// - Klimt: a single muted-gold hairline
///
/// Typography is the wow: **Italiana** (ultra-minimal high-fashion serif,
/// hairline strokes, enormous lowercase words) for display, and
/// **Cormorant Garamond Light / Light Italic** for elegant body text.
/// Both are bundled OFL assets (Resources/Fonts, licenses included) —
/// not code dependencies, never fetched at runtime. If a font file is
/// missing, every call falls back gracefully to the system serif.
/// See docs/DESIGN.md. Presentation only — no behavior lives here.
enum Theme {
    // Palette
    static let ink = Color(red: 0.043, green: 0.063, blue: 0.149)       // #0B1026
    static let inkDeep = Color(red: 0.027, green: 0.039, blue: 0.098)   // #070A19
    static let bone = Color(red: 0.929, green: 0.902, blue: 0.855)      // #EDE6DA
    static let boneDim = Color(red: 0.929, green: 0.902, blue: 0.855).opacity(0.55)
    static let gold = Color(red: 0.788, green: 0.635, blue: 0.153)      // #C9A227
    static let teal = Color(red: 0.180, green: 0.420, blue: 0.439)      // #2E6B70
    static let dusk = Color(red: 0.243, green: 0.196, blue: 0.373)      // #3E325F
    // Artistic surreal-minimalist accents: soft, desaturated, pigment-like.
    // Used only as feathered color fields / placeholder tints — never as
    // text color, so bone-on-ink contrast is untouched.
    static let rose = Color(red: 0.718, green: 0.478, blue: 0.447)      // #B77A72 dusty rose
    static let sage = Color(red: 0.545, green: 0.616, blue: 0.518)      // #8B9D84 sage
    static let ochre = Color(red: 0.780, green: 0.576, blue: 0.259)     // #C79342 ochre
    // Product surfaces: translucent bone on ink, hairline gold stroke.
    static let surface = Color.white.opacity(0.06)
    static let surfaceStroke = Color(red: 0.929, green: 0.902, blue: 0.855).opacity(0.14)

    // Bundled OFL fonts (PostScript names; see Info.plist UIAppFonts).
    private static let italiana = "Italiana-Regular"
    private static let cormorant = "CormorantGaramond-Light"
    private static let cormorantItalic = "CormorantGaramond-LightItalic"

    private static func custom(_ name: String, _ size: CGFloat) -> Font {
        // Graceful fallback: a missing font asset must never break the app.
        if UIFont(name: name, size: size) != nil {
            return .custom(name, size: size)
        }
        return .system(size: size, weight: .light, design: .serif)
    }

    /// Giant Italiana display word — lowercase, hairline, unforgettable.
    static func display(_ size: CGFloat) -> Font { custom(italiana, size) }
    /// Cormorant Garamond Light body text.
    static func body(_ size: CGFloat = 19) -> Font { custom(cormorant, size) }
    /// Cormorant Garamond Light Italic — whispers, captions, asides.
    static func italic(_ size: CGFloat = 18) -> Font { custom(cormorantItalic, size) }
    /// Tiny letterspaced wall-label type (system sans, deliberately plain
    /// so the serif voices stay the only ornament).
    static func label(_ size: CGFloat = 10) -> Font {
        .system(size: size, weight: .regular, design: .default)
    }
    /// Product UI type for buttons, tabs, and data (SF, like big-company
    /// apps); Italiana/Cormorant stay the display/body voices.
    static func ui(_ size: CGFloat = 15, weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .default)
    }
}

/// The one enormous word — text-safe at every width and Dynamic Type
/// size: single line, shrinks instead of overflowing, never overlaps.
struct DisplayTitle: View {
    let word: String
    var size: CGFloat = 76
    var body: some View {
        Text(word)
            .font(Theme.display(size))
            .foregroundStyle(Theme.bone)
            .lineLimit(1)
            .minimumScaleFactor(0.45)
            .fixedSize(horizontal: false, vertical: true)
            .layoutPriority(1)
    }
}

/// Museum wall label: tiny, letterspaced, uppercase. The only caption
/// style in the app — e.g. "N° 01 — 2026".
struct GalleryLabel: View {
    let text: String
    var color: Color = Theme.boneDim
    var body: some View {
        Text(text.uppercased())
            .font(Theme.label())
            .tracking(4)
            .foregroundStyle(color)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// One gold hairline. The only divider, the only frame, the horizon.
struct Hairline: View {
    var body: some View {
        Rectangle().fill(Theme.gold.opacity(0.5)).frame(height: 0.5)
    }
}

/// Primary action: gold fill, ink label, icon + text, 52pt tall.
/// Press feedback is a gentle scale + fade — touchy, never bouncy.
struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.ui(16))
            .foregroundStyle(Theme.ink)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(Theme.gold, in: RoundedRectangle(cornerRadius: 16))
            .opacity(configuration.isPressed ? 0.75 : 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

/// Secondary action: translucent bone surface, hairline stroke, 48pt+.
struct SecondaryButtonStyle: ButtonStyle {
    var destructive = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.ui(15))
            .foregroundStyle(destructive ? Theme.rose : Theme.bone)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14)
                .stroke(destructive ? Theme.rose.opacity(0.5) : Theme.surfaceStroke,
                        lineWidth: 0.5))
            .opacity(configuration.isPressed ? 0.65 : 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

/// Section header: quiet title left, count right — product structure,
/// gallery voice.
struct SectionHeader: View {
    let title: String
    var detail: String?
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(Theme.ui(17, weight: .semibold))
                .foregroundStyle(Theme.bone)
                .lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 8)
            if let detail {
                Text(detail)
                    .font(Theme.ui(13, weight: .regular))
                    .foregroundStyle(Theme.boneDim)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
        }
    }
}

extension View {
    /// Product card on the color field: surface fill, hairline stroke,
    /// 20pt radius. The only card style in the app.
    func vaultCard(padding: CGFloat = 20) -> some View {
        self.padding(padding)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20)
                .stroke(Theme.surfaceStroke, lineWidth: 0.5))
    }
}

/// Arch doorway mask (Magritte): semicircular top, straight sides.
struct ArchShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let radius = rect.width / 2
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + radius))
        path.addArc(center: CGPoint(x: rect.midX, y: rect.minY + radius),
                    radius: radius,
                    startAngle: .degrees(180), endAngle: .degrees(0),
                    clockwise: false)
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// Soft melting form (Dalí): an asymmetric closed bezier blob.
struct SoftBlobShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let w = rect.width, h = rect.height
        path.move(to: CGPoint(x: rect.minX + w * 0.50, y: rect.minY + h * 0.04))
        path.addCurve(to: CGPoint(x: rect.minX + w * 0.96, y: rect.minY + h * 0.42),
                      control1: CGPoint(x: rect.minX + w * 0.82, y: rect.minY + h * 0.02),
                      control2: CGPoint(x: rect.minX + w * 1.02, y: rect.minY + h * 0.24))
        path.addCurve(to: CGPoint(x: rect.minX + w * 0.72, y: rect.minY + h * 0.88),
                      control1: CGPoint(x: rect.minX + w * 0.92, y: rect.minY + h * 0.62),
                      control2: CGPoint(x: rect.minX + w * 0.94, y: rect.minY + h * 0.80))
        path.addCurve(to: CGPoint(x: rect.minX + w * 0.28, y: rect.minY + h * 0.96),
                      control1: CGPoint(x: rect.minX + w * 0.54, y: rect.minY + h * 0.94),
                      control2: CGPoint(x: rect.minX + w * 0.38, y: rect.minY + h * 1.02))
        path.addCurve(to: CGPoint(x: rect.minX + w * 0.06, y: rect.minY + h * 0.48),
                      control1: CGPoint(x: rect.minX + w * 0.12, y: rect.minY + h * 0.88),
                      control2: CGPoint(x: rect.minX + w * 0.02, y: rect.minY + h * 0.70))
        path.addCurve(to: CGPoint(x: rect.minX + w * 0.50, y: rect.minY + h * 0.04),
                      control1: CGPoint(x: rect.minX + w * 0.10, y: rect.minY + h * 0.24),
                      control2: CGPoint(x: rect.minX + w * 0.24, y: rect.minY + h * 0.08))
        path.closeSubpath()
        return path
    }
}

/// The floating orb (Magritte): one pale sphere, unexplained, drifting
/// almost imperceptibly. Still under Reduce Motion.
struct FloatingOrb: View {
    var diameter: CGFloat = 72
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drift = false

    var body: some View {
        Circle()
            .fill(RadialGradient(colors: [Theme.bone, Theme.bone.opacity(0.15)],
                                 center: .init(x: 0.35, y: 0.32),
                                 startRadius: 2, endRadius: diameter * 0.75))
            .frame(width: diameter, height: diameter)
            .offset(y: drift ? -9 : 9)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 7).repeatForever(autoreverses: true)) {
                    drift = true
                }
            }
    }
}

/// Rothko field: vast, soft, nearly empty. Two feathered color fields,
/// one horizon hairline. Nothing else — the emptiness is the design.
struct SurrealBackground: View {
    var showOrb: Bool = false

    var body: some View {
        ZStack {
            LinearGradient(colors: [Theme.ink, Theme.inkDeep],
                           startPoint: .top, endPoint: .bottom)
            Ellipse()
                .fill(Theme.dusk.opacity(0.5))
                .frame(width: 560, height: 380)
                .blur(radius: 110)
                .offset(x: -150, y: -290)
            Ellipse()
                .fill(Theme.teal.opacity(0.30))
                .frame(width: 500, height: 330)
                .blur(radius: 120)
                .offset(x: 170, y: 330)
            Ellipse()
                .fill(Theme.rose.opacity(0.16))
                .frame(width: 380, height: 260)
                .blur(radius: 110)
                .offset(x: 150, y: -60)
            Ellipse()
                .fill(Theme.sage.opacity(0.12))
                .frame(width: 340, height: 240)
                .blur(radius: 110)
                .offset(x: -160, y: 180)
            if showOrb {
                FloatingOrb().offset(x: 104, y: -250)
            }
            VStack {
                Spacer()
                Hairline().opacity(0.45).padding(.bottom, 118)
            }
        }
        .ignoresSafeArea()
    }
}

extension View {
    /// Arch window floating on the field — hairline frame, no shadow,
    /// no card. The photograph is the only object.
    func archFramed() -> some View {
        self
            .clipShape(ArchShape())
            .overlay(ArchShape().stroke(Theme.gold.opacity(0.45), lineWidth: 0.5))
    }
}
