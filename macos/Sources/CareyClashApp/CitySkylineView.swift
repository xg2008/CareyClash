import SwiftUI
import CareyClashShared

struct CitySkylineView: View {
    let region: SkylineRegion
    let isDark: Bool
    let isGlass: Bool

    private var accentColors: [Color] {
        switch region {
        case .sg:
            return [Color(red: 16/255, green: 185/255, blue: 129/255), Color(red: 6/255, green: 182/255, blue: 212/255)]
        case .jp:
            return [Color(red: 99/255, green: 102/255, blue: 241/255), Color(red: 244/255, green: 114/255, blue: 182/255)]
        case .hk:
            return [Color(red: 14/255, green: 165/255, blue: 233/255), Color(red: 168/255, green: 85/255, blue: 247/255)]
        case .tw:
            return [Color(red: 245/255, green: 158/255, blue: 11/255), Color(red: 20/255, green: 184/255, blue: 166/255)]
        case .us:
            return [Color(red: 59/255, green: 130/255, blue: 246/255), Color(red: 251/255, green: 146/255, blue: 60/255)]
        case .gb:
            return [Color(red: 100/255, green: 116/255, blue: 139/255), Color(red: 234/255, green: 179/255, blue: 8/255)]
        case .de:
            return [Color(red: 71/255, green: 85/255, blue: 105/255), Color(red: 56/255, green: 189/255, blue: 248/255)]
        case .kr:
            return [Color(red: 139/255, green: 92/255, blue: 246/255), Color(red: 59/255, green: 130/255, blue: 246/255)]
        case .direct:
            return [Color(red: 148/255, green: 163/255, blue: 184/255), Color(red: 100/255, green: 116/255, blue: 139/255)]
        }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            LinearGradient(
                colors: [
                    accentColors[0].opacity(isDark ? (isGlass ? 0.14 : 0.18) : (isGlass ? 0.12 : 0.15)),
                    accentColors[1].opacity(isDark ? 0.06 : 0.08),
                    Color.clear
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            SkylineSilhouetteShape(region: region)
                .fill(
                    LinearGradient(
                        colors: [
                            accentColors[0].opacity(isDark ? 0.30 : 0.24),
                            accentColors[1].opacity(isDark ? 0.16 : 0.14)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .overlay(
                    SkylineSilhouetteShape(region: region)
                        .stroke(accentColors[0].opacity(isDark ? 0.42 : 0.30), lineWidth: 0.9)
                )
                .frame(height: 68)
                .mask(
                    LinearGradient(
                        colors: [.black, .black.opacity(0.72), .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
        }
        .animation(.easeInOut(duration: 0.45), value: region)
    }
}

private struct SkylineSilhouetteShape: Shape {
    let region: SkylineRegion

    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        var p = Path()
        p.move(to: CGPoint(x: 0, y: h))

        switch region {
        case .sg:
            // Marina Bay Sands (3 towers + SkyPark boat) + Supertrees + Flyer
            p.addLine(to: CGPoint(x: 0, y: h * 0.72))
            p.addLine(to: CGPoint(x: w * 0.08, y: h * 0.72))
            p.addLine(to: CGPoint(x: w * 0.10, y: h * 0.48))
            p.addLine(to: CGPoint(x: w * 0.15, y: h * 0.48))
            p.addLine(to: CGPoint(x: w * 0.17, y: h * 0.68))
            // Flyer arc hint
            p.addQuadCurve(to: CGPoint(x: w * 0.29, y: h * 0.68), control: CGPoint(x: w * 0.23, y: h * 0.22))
            p.addLine(to: CGPoint(x: w * 0.36, y: h * 0.68))
            // MBS 3 slanted towers + SkyPark top deck
            p.addLine(to: CGPoint(x: w * 0.39, y: h * 0.24))
            p.addLine(to: CGPoint(x: w * 0.35, y: h * 0.22))
            p.addLine(to: CGPoint(x: w * 0.36, y: h * 0.16))
            p.addLine(to: CGPoint(x: w * 0.66, y: h * 0.16))
            p.addLine(to: CGPoint(x: w * 0.69, y: h * 0.20))
            p.addLine(to: CGPoint(x: w * 0.63, y: h * 0.24))
            p.addLine(to: CGPoint(x: w * 0.61, y: h * 0.66))
            // ArtScience lotus + city blocks
            p.addLine(to: CGPoint(x: w * 0.71, y: h * 0.66))
            p.addLine(to: CGPoint(x: w * 0.75, y: h * 0.50))
            p.addLine(to: CGPoint(x: w * 0.81, y: h * 0.56))
            p.addLine(to: CGPoint(x: w * 0.86, y: h * 0.40))
            p.addLine(to: CGPoint(x: w * 0.92, y: h * 0.40))
            p.addLine(to: CGPoint(x: w * 0.94, y: h * 0.72))
            p.addLine(to: CGPoint(x: w, y: h * 0.72))

        case .jp:
            // Mt. Fuji slope + Tokyo Tower + Skytree
            p.addLine(to: CGPoint(x: 0, y: h * 0.76))
            p.addQuadCurve(to: CGPoint(x: w * 0.20, y: h * 0.36), control: CGPoint(x: w * 0.12, y: h * 0.62))
            p.addLine(to: CGPoint(x: w * 0.26, y: h * 0.36))
            p.addQuadCurve(to: CGPoint(x: w * 0.44, y: h * 0.74), control: CGPoint(x: w * 0.34, y: h * 0.60))
            // Tokyo Tower
            p.addLine(to: CGPoint(x: w * 0.52, y: h * 0.74))
            p.addLine(to: CGPoint(x: w * 0.57, y: h * 0.14))
            p.addLine(to: CGPoint(x: w * 0.62, y: h * 0.74))
            // Skytree
            p.addLine(to: CGPoint(x: w * 0.74, y: h * 0.74))
            p.addLine(to: CGPoint(x: w * 0.77, y: h * 0.08))
            p.addLine(to: CGPoint(x: w * 0.80, y: h * 0.74))
            p.addLine(to: CGPoint(x: w * 0.88, y: h * 0.52))
            p.addLine(to: CGPoint(x: w * 0.95, y: h * 0.52))
            p.addLine(to: CGPoint(x: w, y: h * 0.74))

        case .hk:
            // Victoria Peak + Bank of China prism spire + IFC
            p.addLine(to: CGPoint(x: 0, y: h * 0.66))
            p.addQuadCurve(to: CGPoint(x: w * 0.24, y: h * 0.58), control: CGPoint(x: w * 0.12, y: h * 0.38))
            p.addLine(to: CGPoint(x: w * 0.28, y: h * 0.36))
            p.addLine(to: CGPoint(x: w * 0.35, y: h * 0.36))
            p.addLine(to: CGPoint(x: w * 0.37, y: h * 0.62))
            // Bank of China Tower (diagonal stepped top + dual masts)
            p.addLine(to: CGPoint(x: w * 0.43, y: h * 0.62))
            p.addLine(to: CGPoint(x: w * 0.43, y: h * 0.32))
            p.addLine(to: CGPoint(x: w * 0.49, y: h * 0.18))
            p.addLine(to: CGPoint(x: w * 0.50, y: h * 0.08))
            p.addLine(to: CGPoint(x: w * 0.51, y: h * 0.18))
            p.addLine(to: CGPoint(x: w * 0.55, y: h * 0.26))
            p.addLine(to: CGPoint(x: w * 0.55, y: h * 0.62))
            // IFC Two
            p.addLine(to: CGPoint(x: w * 0.64, y: h * 0.62))
            p.addLine(to: CGPoint(x: w * 0.64, y: h * 0.14))
            p.addLine(to: CGPoint(x: w * 0.72, y: h * 0.14))
            p.addLine(to: CGPoint(x: w * 0.72, y: h * 0.60))
            p.addLine(to: CGPoint(x: w * 0.80, y: h * 0.42))
            p.addLine(to: CGPoint(x: w * 0.88, y: h * 0.42))
            p.addLine(to: CGPoint(x: w * 0.90, y: h * 0.68))
            p.addLine(to: CGPoint(x: w, y: h * 0.68))

        case .tw:
            // Mountain ridge + Taipei 101 tiered pagoda profile
            p.addLine(to: CGPoint(x: 0, y: h * 0.74))
            p.addQuadCurve(to: CGPoint(x: w * 0.36, y: h * 0.66), control: CGPoint(x: w * 0.18, y: h * 0.46))
            p.addLine(to: CGPoint(x: w * 0.44, y: h * 0.66))
            p.addLine(to: CGPoint(x: w * 0.45, y: h * 0.52))
            p.addLine(to: CGPoint(x: w * 0.43, y: h * 0.44))
            p.addLine(to: CGPoint(x: w * 0.46, y: h * 0.36))
            p.addLine(to: CGPoint(x: w * 0.44, y: h * 0.26))
            p.addLine(to: CGPoint(x: w * 0.48, y: h * 0.18))
            p.addLine(to: CGPoint(x: w * 0.50, y: h * 0.06))
            p.addLine(to: CGPoint(x: w * 0.52, y: h * 0.18))
            p.addLine(to: CGPoint(x: w * 0.56, y: h * 0.26))
            p.addLine(to: CGPoint(x: w * 0.54, y: h * 0.36))
            p.addLine(to: CGPoint(x: w * 0.57, y: h * 0.44))
            p.addLine(to: CGPoint(x: w * 0.55, y: h * 0.52))
            p.addLine(to: CGPoint(x: w * 0.56, y: h * 0.66))
            p.addQuadCurve(to: CGPoint(x: w, y: h * 0.72), control: CGPoint(x: w * 0.78, y: h * 0.48))

        case .us:
            // Golden Gate suspension towers + Manhattan spire
            p.addLine(to: CGPoint(x: 0, y: h * 0.68))
            p.addLine(to: CGPoint(x: w * 0.14, y: h * 0.68))
            p.addLine(to: CGPoint(x: w * 0.15, y: h * 0.24))
            p.addLine(to: CGPoint(x: w * 0.18, y: h * 0.24))
            p.addLine(to: CGPoint(x: w * 0.19, y: h * 0.60))
            p.addQuadCurve(to: CGPoint(x: w * 0.42, y: h * 0.60), control: CGPoint(x: w * 0.30, y: h * 0.36))
            p.addLine(to: CGPoint(x: w * 0.43, y: h * 0.24))
            p.addLine(to: CGPoint(x: w * 0.46, y: h * 0.24))
            p.addLine(to: CGPoint(x: w * 0.47, y: h * 0.68))
            // Empire State spire
            p.addLine(to: CGPoint(x: w * 0.62, y: h * 0.68))
            p.addLine(to: CGPoint(x: w * 0.62, y: h * 0.34))
            p.addLine(to: CGPoint(x: w * 0.66, y: h * 0.24))
            p.addLine(to: CGPoint(x: w * 0.68, y: h * 0.08))
            p.addLine(to: CGPoint(x: w * 0.70, y: h * 0.24))
            p.addLine(to: CGPoint(x: w * 0.74, y: h * 0.34))
            p.addLine(to: CGPoint(x: w * 0.74, y: h * 0.66))
            p.addLine(to: CGPoint(x: w * 0.84, y: h * 0.44))
            p.addLine(to: CGPoint(x: w * 0.92, y: h * 0.44))
            p.addLine(to: CGPoint(x: w, y: h * 0.70))

        case .gb:
            // London Eye + Big Ben + The Shard
            p.addLine(to: CGPoint(x: 0, y: h * 0.72))
            p.addLine(to: CGPoint(x: w * 0.12, y: h * 0.72))
            p.addQuadCurve(to: CGPoint(x: w * 0.32, y: h * 0.72), control: CGPoint(x: w * 0.22, y: h * 0.20))
            p.addLine(to: CGPoint(x: w * 0.42, y: h * 0.72))
            p.addLine(to: CGPoint(x: w * 0.42, y: h * 0.30))
            p.addLine(to: CGPoint(x: w * 0.45, y: h * 0.14))
            p.addLine(to: CGPoint(x: w * 0.48, y: h * 0.30))
            p.addLine(to: CGPoint(x: w * 0.48, y: h * 0.70))
            // The Shard
            p.addLine(to: CGPoint(x: w * 0.64, y: h * 0.70))
            p.addLine(to: CGPoint(x: w * 0.72, y: h * 0.08))
            p.addLine(to: CGPoint(x: w * 0.80, y: h * 0.70))
            p.addLine(to: CGPoint(x: w, y: h * 0.72))

        case .de:
            // Berlin Fernsehturm + European towers
            p.addLine(to: CGPoint(x: 0, y: h * 0.72))
            p.addLine(to: CGPoint(x: w * 0.16, y: h * 0.56))
            p.addLine(to: CGPoint(x: w * 0.28, y: h * 0.56))
            p.addLine(to: CGPoint(x: w * 0.30, y: h * 0.70))
            p.addLine(to: CGPoint(x: w * 0.48, y: h * 0.70))
            p.addLine(to: CGPoint(x: w * 0.49, y: h * 0.32))
            p.addLine(to: CGPoint(x: w * 0.46, y: h * 0.26))
            p.addLine(to: CGPoint(x: w * 0.50, y: h * 0.08))
            p.addLine(to: CGPoint(x: w * 0.54, y: h * 0.26))
            p.addLine(to: CGPoint(x: w * 0.51, y: h * 0.32))
            p.addLine(to: CGPoint(x: w * 0.52, y: h * 0.70))
            p.addLine(to: CGPoint(x: w * 0.70, y: h * 0.44))
            p.addLine(to: CGPoint(x: w * 0.82, y: h * 0.44))
            p.addLine(to: CGPoint(x: w * 0.84, y: h * 0.70))
            p.addLine(to: CGPoint(x: w, y: h * 0.72))

        case .kr:
            // N Seoul Tower on Namsan + Lotte World Tower
            p.addLine(to: CGPoint(x: 0, y: h * 0.74))
            p.addQuadCurve(to: CGPoint(x: w * 0.42, y: h * 0.68), control: CGPoint(x: w * 0.22, y: h * 0.36))
            p.addLine(to: CGPoint(x: w * 0.22, y: h * 0.48))
            p.addLine(to: CGPoint(x: w * 0.24, y: h * 0.18))
            p.addLine(to: CGPoint(x: w * 0.26, y: h * 0.48))
            p.addLine(to: CGPoint(x: w * 0.62, y: h * 0.70))
            p.addLine(to: CGPoint(x: w * 0.70, y: h * 0.10))
            p.addLine(to: CGPoint(x: w * 0.76, y: h * 0.70))
            p.addLine(to: CGPoint(x: w, y: h * 0.72))

        case .direct:
            // Serene minimal horizon wave
            p.addLine(to: CGPoint(x: 0, y: h * 0.68))
            p.addCurve(
                to: CGPoint(x: w, y: h * 0.66),
                control1: CGPoint(x: w * 0.33, y: h * 0.46),
                control2: CGPoint(x: w * 0.67, y: h * 0.82)
            )
        }

        p.addLine(to: CGPoint(x: w, y: h))
        p.closeSubpath()
        return p
    }
}
