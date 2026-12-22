import SwiftUI

/// Photo Vault design language: a quiet gallery at dusk.
///
/// Minimal, artistic, surreal — one motif per screen, borrowed from
/// painting rather than from other apps:
/// - Rothko: soft-edged fields of color as backgrounds
/// - Magritte: a single floating orb, an arch doorway, a horizon line
/// - Dalí: soft, melting blob forms
/// - Hokusai: deep ink blues
/// - Klimt: restrained muted-gold accents and hairlines
/// See docs/DESIGN.md. Presentation only — no behavior lives here.
enum Theme {
    // Palette
    static let ink = Color(red: 0.043, green: 0.063, blue: 0.149)       // #0B1026
    static let inkDeep = Color(red: 0.027, green: 0.039, blue: 0.098)   // #070A19
    static let bone = Color(red: 0.929, green: 0.902, blue: 0.855)      // #EDE6DA
    static let boneDim = Color(red: 0.929, green: 0.902, blue: 0.855).opacity(0.62)
    static let gold = Color(red: 0.788, green: 0.635, blue: 0.153)      // #C9A227
    static let teal = Color(red: 0.180, green: 0.420, blue: 0.439)      // #2E6B70
    static let dusk = Color(red: 0.243, green: 0.196, blue: 0.373)      // #3E325F

    // Type: New York serif for display, system sans for body.
    static func display(_ size: CGFloat) -> Font {
        .system(size: size, weight: .light, design: .serif)
    }
    static func label(_ size: CGFloat = 11) -> Font {
        .system(size: size, weight: .medium, design: .default)
    }
}

/// Letterspaced small-caps label, like a gallery wall caption.
struct GalleryLabel: View {
    let text: String
    var color: Color = Theme.gold
    var body: some View {
        Text(text.uppercased())
            .font(Theme.label())
            .tracking(3)
            .foregroundStyle(color)
    }
}

/// Thin gold rule — the only divider the app uses.
struct Hairline: View {
    var body: some View {
        Rectangle().fill(Theme.gold.opacity(0.45)).frame(height: 0.5)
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

/// Rothko field background: layered soft gradients, one floating orb,
/// one horizon line. Deliberately still — no animation competing with
/// the photographs.
struct SurrealBackground: View {
    var showOrb: Bool = true

    var body: some View {
        ZStack {
            LinearGradient(colors: [Theme.ink, Theme.inkDeep],
                           startPoint: .top, endPoint: .bottom)
            // Soft color fields with feathered edges.
            Ellipse()
                .fill(Theme.dusk.opacity(0.55))
                .frame(width: 520, height: 340)
                .blur(radius: 90)
                .offset(x: -140, y: -260)
            Ellipse()
                .fill(Theme.teal.opacity(0.38))
                .frame(width: 460, height: 300)
                .blur(radius: 100)
                .offset(x: 160, y: 300)
            Ellipse()
                .fill(Theme.gold.opacity(0.14))
                .frame(width: 300, height: 200)
                .blur(radius: 80)
                .offset(x: 120, y: -120)
            if showOrb {
                // Magritte's floating object: one pale orb, unexplained.
                Circle()
                    .fill(RadialGradient(colors: [Theme.bone, Theme.bone.opacity(0.25)],
                                         center: .init(x: 0.35, y: 0.35),
                                         startRadius: 2, endRadius: 46))
                    .frame(width: 54, height: 54)
                    .offset(x: 118, y: -238)
                    .opacity(0.9)
            }
            // Horizon hairline.
            VStack {
                Spacer()
                Hairline().opacity(0.5).padding(.bottom, 120)
            }
        }
        .ignoresSafeArea()
    }
}

/// Floating pill action — the app's only button chrome.
struct PillButtonStyle: ButtonStyle {
    var filled: Bool = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.label(12))
            .tracking(2)
            .textCase(.uppercase)
            .foregroundStyle(filled ? Theme.ink : Theme.bone)
            .padding(.horizontal, 22)
            .padding(.vertical, 12)
            .background(filled ? Theme.gold : Theme.bone.opacity(0.08),
                        in: Capsule())
            .overlay(Capsule().stroke(Theme.gold.opacity(filled ? 0 : 0.55),
                                      lineWidth: 0.5))
            .opacity(configuration.isPressed ? 0.65 : 1)
    }
}

extension View {
    /// Arch-masked thumbnail with a gold hairline frame.
    func archFramed() -> some View {
        self
            .clipShape(ArchShape())
            .overlay(ArchShape().stroke(Theme.gold.opacity(0.5), lineWidth: 0.5))
    }
}
