import DeyisCore
import SwiftUI

/// Procedural 8-pointed Seljuk star (*Selçuklu Yıldızı*) geometric lattice rendered on SwiftUI `Canvas`.
///
/// Designed for ultra-low-opacity (3.5–5.5%) manuscript backgrounds so typography remains effortless to read.
public struct SeljukStarPattern: View {
    public var color: Color
    public var opacity: Double
    public var tileSize: CGFloat
    public var lineWidth: CGFloat

    public init(
        color: Color = DeyisPalette.iznikTurquoise,
        opacity: Double = 0.045,
        tileSize: CGFloat = 76,
        lineWidth: CGFloat = 0.85
    ) {
        self.color = color
        self.opacity = opacity
        self.tileSize = tileSize
        self.lineWidth = lineWidth
    }

    public var body: some View {
        Canvas(opaque: false, colorMode: .linear, rendersAsynchronously: false) { context, size in
            let step = max(36, tileSize)
            let cols = Int(ceil(size.width / step)) + 2
            let rows = Int(ceil(size.height / step)) + 2
            let radius = step * 0.34
            let innerRadius = radius * 0.44
            let style = StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
            let strokeShading = GraphicsContext.Shading.color(color.opacity(opacity))
            let secondaryShading = GraphicsContext.Shading.color(color.opacity(opacity * 0.65))

            var starGrid = Path()
            var latticeBridges = Path()

            for row in -1...rows {
                for col in -1...cols {
                    let cx = CGFloat(col) * step + (row.isMultiple(of: 2) ? 0 : step * 0.5)
                    let cy = CGFloat(row) * step * 0.866

                    // Interlocking rotated squares forming the classic 8-pointed Seljuk star (Rub el Hizb)
                    addSquare(to: &starGrid, center: CGPoint(x: cx, y: cy), radius: radius, rotation: 0)
                    addSquare(to: &starGrid, center: CGPoint(x: cx, y: cy), radius: radius, rotation: .pi / 4)

                    // Subtle inner octagon jewel
                    addRegularPolygon(to: &latticeBridges, center: CGPoint(x: cx, y: cy), sides: 8, radius: innerRadius, rotation: .pi / 8)

                    // Connecting diamond bridge to east neighbor
                    let bridgeCenter = CGPoint(x: cx + step * 0.5, y: cy)
                    addRegularPolygon(to: &latticeBridges, center: bridgeCenter, sides: 4, radius: step * 0.11, rotation: 0)
                }
            }

            context.stroke(starGrid, with: strokeShading, style: style)
            context.stroke(latticeBridges, with: secondaryShading, style: StrokeStyle(lineWidth: lineWidth * 0.75))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func addSquare(to path: inout Path, center: CGPoint, radius: CGFloat, rotation: CGFloat) {
        addRegularPolygon(to: &path, center: center, sides: 4, radius: radius, rotation: rotation + .pi / 4)
    }

    private func addRegularPolygon(
        to path: inout Path,
        center: CGPoint,
        sides: Int,
        radius: CGFloat,
        rotation: CGFloat
    ) {
        guard sides >= 3 else { return }
        for index in 0..<sides {
            let angle = rotation + (CGFloat(index) / CGFloat(sides)) * (.pi * 2)
            let point = CGPoint(
                x: center.x + cos(angle) * radius,
                y: center.y + sin(angle) * radius
            )
            if index == 0 {
                path.move(to: point)
            } else {
                path.addLine(to: point)
            }
        }
        path.closeSubpath()
    }
}

/// Bespoke procedural İznik ceramic & Anatolian kilim medallion tailored to each `SayingTheme`.
///
/// Renders 8 distinct sacred-geometry motifs mathematically via SwiftUI `Canvas`.
public struct IznikMedallion: View {
    public var theme: SayingTheme
    public var size: CGFloat
    public var accentOverride: Color?
    public var showBackdrop: Bool

    public init(
        theme: SayingTheme,
        size: CGFloat = 56,
        accentOverride: Color? = nil,
        showBackdrop: Bool = true
    ) {
        self.theme = theme
        self.size = size
        self.accentOverride = accentOverride
        self.showBackdrop = showBackdrop
    }

    public var body: some View {
        let pigment = accentOverride ?? DeyisPalette.pigment(for: theme)
        Canvas { context, canvasSize in
            let center = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
            let radius = min(canvasSize.width, canvasSize.height) * 0.46
            let lineWidth = max(1.0, radius * 0.065)
            let strokeStyle = StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)

            if showBackdrop {
                let discRect = CGRect(
                    x: center.x - radius,
                    y: center.y - radius,
                    width: radius * 2,
                    height: radius * 2
                )
                context.fill(Path(ellipseIn: discRect), with: .color(pigment.opacity(0.11)))
                context.stroke(
                    Path(ellipseIn: discRect.insetBy(dx: lineWidth * 0.5, dy: lineWidth * 0.5)),
                    with: .color(pigment.opacity(0.32)),
                    style: StrokeStyle(lineWidth: max(0.8, lineWidth * 0.7))
                )
            }

            switch theme {
            case .bilgelik:
                drawWisdomRosette(in: &context, center: center, radius: radius * 0.78, pigment: pigment, style: strokeStyle)
            case .sabir:
                drawPatienceRipples(in: &context, center: center, radius: radius * 0.78, pigment: pigment, style: strokeStyle)
            case .dostluk:
                drawFriendshipLattice(in: &context, center: center, radius: radius * 0.78, pigment: pigment, style: strokeStyle)
            case .emek:
                drawEffortHoneycomb(in: &context, center: center, radius: radius * 0.78, pigment: pigment, style: strokeStyle)
            case .tedbir:
                drawPrudenceShield(in: &context, center: center, radius: radius * 0.78, pigment: pigment, style: strokeStyle)
            case .zaman:
                drawTimeSundial(in: &context, center: center, radius: radius * 0.78, pigment: pigment, style: strokeStyle)
            case .gonul:
                drawHeartTulip(in: &context, center: center, radius: radius * 0.78, pigment: pigment, style: strokeStyle)
            case .doga:
                drawNatureMandala(in: &context, center: center, radius: radius * 0.78, pigment: pigment, style: strokeStyle)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    // MARK: - 8 Distinct Theme Geometries

    /// `.bilgelik`: 8-point Seljuk star rosette with inner illuminated core.
    private func drawWisdomRosette(
        in context: inout GraphicsContext,
        center: CGPoint,
        radius: CGFloat,
        pigment: Color,
        style: StrokeStyle
    ) {
        let squareA = polygonPath(center: center, sides: 4, radius: radius, rotation: .pi / 4)
        let squareB = polygonPath(center: center, sides: 4, radius: radius, rotation: 0)
        context.fill(squareA, with: .color(pigment.opacity(0.14)))
        context.fill(squareB, with: .color(pigment.opacity(0.14)))
        context.stroke(squareA, with: .color(pigment), style: style)
        context.stroke(squareB, with: .color(pigment), style: style)

        let star = starPath(center: center, points: 8, outerRadius: radius * 0.56, innerRadius: radius * 0.28)
        context.fill(star, with: .color(pigment.opacity(0.28)))
        context.stroke(star, with: .color(pigment), style: style)

        let core = Path(ellipseIn: CGRect(x: center.x - radius * 0.14, y: center.y - radius * 0.14, width: radius * 0.28, height: radius * 0.28))
        context.fill(core, with: .color(pigment))
    }

    /// `.sabir`: Concentric water ripples around a poised central droplet ("damlaya damlaya göl olur").
    private func drawPatienceRipples(
        in context: inout GraphicsContext,
        center: CGPoint,
        radius: CGFloat,
        pigment: Color,
        style: StrokeStyle
    ) {
        for (factor, alpha) in [(0.96 as CGFloat, 0.38), (0.68, 0.65)] {
            let r = radius * factor
            let ring = Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
            context.stroke(ring, with: .color(pigment.opacity(alpha)), style: style)
        }

        // Cardinal droplet petals
        for i in 0..<4 {
            let angle = CGFloat(i) * (.pi / 2)
            let dotCenter = CGPoint(x: center.x + cos(angle) * radius * 0.82, y: center.y + sin(angle) * radius * 0.82)
            let dotR = radius * 0.08
            context.fill(Path(ellipseIn: CGRect(x: dotCenter.x - dotR, y: dotCenter.y - dotR, width: dotR * 2, height: dotR * 2)), with: .color(pigment))
        }

        // Stylized central water drop
        var drop = Path()
        let top = CGPoint(x: center.x, y: center.y - radius * 0.44)
        let bottom = CGPoint(x: center.x, y: center.y + radius * 0.36)
        drop.move(to: top)
        drop.addCurve(
            to: bottom,
            control1: CGPoint(x: center.x + radius * 0.42, y: center.y + radius * 0.02),
            control2: CGPoint(x: center.x + radius * 0.32, y: center.y + radius * 0.36)
        )
        drop.addCurve(
            to: top,
            control1: CGPoint(x: center.x - radius * 0.32, y: center.y + radius * 0.36),
            control2: CGPoint(x: center.x - radius * 0.42, y: center.y + radius * 0.02)
        )
        drop.closeSubpath()
        context.fill(drop, with: .color(pigment.opacity(0.28)))
        context.stroke(drop, with: .color(pigment), style: style)
    }

    /// `.dostluk`: Intertwined dual kilim diamond lattice symbolizing enduring fellowship.
    private func drawFriendshipLattice(
        in context: inout GraphicsContext,
        center: CGPoint,
        radius: CGFloat,
        pigment: Color,
        style: StrokeStyle
    ) {
        let offset = radius * 0.28
        let leftDiamond = polygonPath(center: CGPoint(x: center.x - offset, y: center.y), sides: 4, radius: radius * 0.62, rotation: 0)
        let rightDiamond = polygonPath(center: CGPoint(x: center.x + offset, y: center.y), sides: 4, radius: radius * 0.62, rotation: 0)
        let centerDiamond = polygonPath(center: center, sides: 4, radius: radius * 0.34, rotation: 0)

        context.fill(leftDiamond, with: .color(pigment.opacity(0.14)))
        context.fill(rightDiamond, with: .color(pigment.opacity(0.14)))
        context.stroke(leftDiamond, with: .color(pigment), style: style)
        context.stroke(rightDiamond, with: .color(pigment), style: style)
        context.fill(centerDiamond, with: .color(pigment.opacity(0.32)))
        context.stroke(centerDiamond, with: .color(pigment), style: style)

        // Vertical accent knots
        for sign in [-1.0 as CGFloat, 1.0] {
            let knot = polygonPath(center: CGPoint(x: center.x, y: center.y + sign * radius * 0.68), sides: 4, radius: radius * 0.14, rotation: 0)
            context.fill(knot, with: .color(pigment))
        }
    }

    /// `.emek`: Hexagonal Anatolian honeycomb + radiating craftsman spokes.
    private func drawEffortHoneycomb(
        in context: inout GraphicsContext,
        center: CGPoint,
        radius: CGFloat,
        pigment: Color,
        style: StrokeStyle
    ) {
        let outerHex = polygonPath(center: center, sides: 6, radius: radius * 0.94, rotation: -.pi / 6)
        let innerHex = polygonPath(center: center, sides: 6, radius: radius * 0.48, rotation: -.pi / 6)

        context.fill(outerHex, with: .color(pigment.opacity(0.12)))
        context.stroke(outerHex, with: .color(pigment), style: style)

        var spokes = Path()
        for i in 0..<6 {
            let angle = -.pi / 6 + CGFloat(i) * (.pi / 3)
            spokes.move(to: CGPoint(x: center.x + cos(angle) * radius * 0.48, y: center.y + sin(angle) * radius * 0.48))
            spokes.addLine(to: CGPoint(x: center.x + cos(angle) * radius * 0.94, y: center.y + sin(angle) * radius * 0.94))
        }
        context.stroke(spokes, with: .color(pigment.opacity(0.7)), style: style)

        context.fill(innerHex, with: .color(pigment.opacity(0.28)))
        context.stroke(innerHex, with: .color(pigment), style: style)
    }

    /// `.tedbir`: Shield octagram with vigilant central lozenge.
    private func drawPrudenceShield(
        in context: inout GraphicsContext,
        center: CGPoint,
        radius: CGFloat,
        pigment: Color,
        style: StrokeStyle
    ) {
        let octagon = polygonPath(center: center, sides: 8, radius: radius * 0.94, rotation: .pi / 8)
        let innerOctagon = polygonPath(center: center, sides: 8, radius: radius * 0.66, rotation: .pi / 8)
        context.fill(octagon, with: .color(pigment.opacity(0.12)))
        context.stroke(octagon, with: .color(pigment), style: style)
        context.stroke(innerOctagon, with: .color(pigment.opacity(0.65)), style: style)

        // Watchful almond eye lozenge
        var eye = Path()
        eye.move(to: CGPoint(x: center.x - radius * 0.44, y: center.y))
        eye.addQuadCurve(to: CGPoint(x: center.x + radius * 0.44, y: center.y), control: CGPoint(x: center.x, y: center.y - radius * 0.38))
        eye.addQuadCurve(to: CGPoint(x: center.x - radius * 0.44, y: center.y), control: CGPoint(x: center.x, y: center.y + radius * 0.38))
        eye.closeSubpath()
        context.fill(eye, with: .color(pigment.opacity(0.24)))
        context.stroke(eye, with: .color(pigment), style: style)

        let pupil = Path(ellipseIn: CGRect(x: center.x - radius * 0.13, y: center.y - radius * 0.13, width: radius * 0.26, height: radius * 0.26))
        context.fill(pupil, with: .color(pigment))
    }

    /// `.zaman`: Celestial Ottoman astrolabe / 12-ray sundial compass.
    private func drawTimeSundial(
        in context: inout GraphicsContext,
        center: CGPoint,
        radius: CGFloat,
        pigment: Color,
        style: StrokeStyle
    ) {
        let outerRing = Path(ellipseIn: CGRect(x: center.x - radius * 0.9, y: center.y - radius * 0.9, width: radius * 1.8, height: radius * 1.8))
        context.stroke(outerRing, with: .color(pigment.opacity(0.5)), style: style)

        var ticks = Path()
        for i in 0..<12 {
            let angle = CGFloat(i) * (.pi / 6)
            let isCardinal = i.isMultiple(of: 3)
            let startR = radius * (isCardinal ? 0.56 : 0.74)
            let endR = radius * 0.9
            ticks.move(to: CGPoint(x: center.x + cos(angle) * startR, y: center.y + sin(angle) * startR))
            ticks.addLine(to: CGPoint(x: center.x + cos(angle) * endR, y: center.y + sin(angle) * endR))
        }
        context.stroke(ticks, with: .color(pigment), style: style)

        let compass = starPath(center: center, points: 4, outerRadius: radius * 0.64, innerRadius: radius * 0.18)
        context.fill(compass, with: .color(pigment.opacity(0.28)))
        context.stroke(compass, with: .color(pigment), style: style)
    }

    /// `.gonul`: Stylized İznik tulip (*Lale*) chalice blooming upward.
    private func drawHeartTulip(
        in context: inout GraphicsContext,
        center: CGPoint,
        radius: CGFloat,
        pigment: Color,
        style: StrokeStyle
    ) {
        let baseY = center.y + radius * 0.62
        let topY = center.y - radius * 0.68

        // Center petal
        var centerPetal = Path()
        centerPetal.move(to: CGPoint(x: center.x, y: baseY))
        centerPetal.addCurve(
            to: CGPoint(x: center.x, y: topY),
            control1: CGPoint(x: center.x + radius * 0.42, y: center.y + radius * 0.18),
            control2: CGPoint(x: center.x + radius * 0.26, y: center.y - radius * 0.35)
        )
        centerPetal.addCurve(
            to: CGPoint(x: center.x, y: baseY),
            control1: CGPoint(x: center.x - radius * 0.26, y: center.y - radius * 0.35),
            control2: CGPoint(x: center.x - radius * 0.42, y: center.y + radius * 0.18)
        )
        centerPetal.closeSubpath()

        // Flared side petals
        var sidePetals = Path()
        for sign in [-1.0 as CGFloat, 1.0] {
            sidePetals.move(to: CGPoint(x: center.x, y: baseY))
            sidePetals.addCurve(
                to: CGPoint(x: center.x + sign * radius * 0.62, y: center.y - radius * 0.42),
                control1: CGPoint(x: center.x + sign * radius * 0.68, y: center.y + radius * 0.34),
                control2: CGPoint(x: center.x + sign * radius * 0.72, y: center.y - radius * 0.08)
            )
            sidePetals.addQuadCurve(
                to: CGPoint(x: center.x, y: baseY),
                control: CGPoint(x: center.x + sign * radius * 0.24, y: center.y + radius * 0.18)
            )
            sidePetals.closeSubpath()
        }

        context.fill(sidePetals, with: .color(pigment.opacity(0.18)))
        context.stroke(sidePetals, with: .color(pigment), style: style)
        context.fill(centerPetal, with: .color(pigment.opacity(0.32)))
        context.stroke(centerPetal, with: .color(pigment), style: style)

        // Stem dot
        let baseDot = Path(ellipseIn: CGRect(x: center.x - radius * 0.11, y: baseY - radius * 0.05, width: radius * 0.22, height: radius * 0.22))
        context.fill(baseDot, with: .color(pigment))
    }

    /// `.doga`: 8-frond radiating olive/cypress leaf mandala.
    private func drawNatureMandala(
        in context: inout GraphicsContext,
        center: CGPoint,
        radius: CGFloat,
        pigment: Color,
        style: StrokeStyle
    ) {
        for i in 0..<8 {
            let angle = CGFloat(i) * (.pi / 4)
            let tip = CGPoint(x: center.x + cos(angle) * radius * 0.92, y: center.y + sin(angle) * radius * 0.92)
            let start = CGPoint(x: center.x + cos(angle) * radius * 0.18, y: center.y + sin(angle) * radius * 0.18)
            let perp = CGPoint(x: -sin(angle), y: cos(angle))
            let mid = CGPoint(x: center.x + cos(angle) * radius * 0.56, y: center.y + sin(angle) * radius * 0.56)
            let bulge = radius * 0.2

            var leaf = Path()
            leaf.move(to: start)
            leaf.addQuadCurve(to: tip, control: CGPoint(x: mid.x + perp.x * bulge, y: mid.y + perp.y * bulge))
            leaf.addQuadCurve(to: start, control: CGPoint(x: mid.x - perp.x * bulge, y: mid.y - perp.y * bulge))
            leaf.closeSubpath()

            context.fill(leaf, with: .color(pigment.opacity(i.isMultiple(of: 2) ? 0.28 : 0.14)))
            context.stroke(leaf, with: .color(pigment), style: StrokeStyle(lineWidth: style.lineWidth * 0.85))
        }

        let core = Path(ellipseIn: CGRect(x: center.x - radius * 0.16, y: center.y - radius * 0.16, width: radius * 0.32, height: radius * 0.32))
        context.fill(core, with: .color(pigment))
    }

    // MARK: - Geometry Primitives

    private func polygonPath(center: CGPoint, sides: Int, radius: CGFloat, rotation: CGFloat) -> Path {
        var path = Path()
        for i in 0..<sides {
            let angle = rotation + (CGFloat(i) / CGFloat(sides)) * (.pi * 2)
            let pt = CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
            if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
        }
        path.closeSubpath()
        return path
    }

    private func starPath(center: CGPoint, points: Int, outerRadius: CGFloat, innerRadius: CGFloat) -> Path {
        var path = Path()
        let totalVertices = points * 2
        for i in 0..<totalVertices {
            let angle = -.pi / 2 + (CGFloat(i) / CGFloat(totalVertices)) * (.pi * 2)
            let r = i.isMultiple(of: 2) ? outerRadius : innerRadius
            let pt = CGPoint(x: center.x + cos(angle) * r, y: center.y + sin(angle) * r)
            if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
        }
        path.closeSubpath()
        return path
    }
}

/// Minimal calligraphic hairline divider with a central Seljuk lozenge ornament.
public struct AnatolianDivider: View {
    public var color: Color

    public init(color: Color = DeyisPalette.saffronGold) {
        self.color = color
    }

    public var body: some View {
        HStack(spacing: 10) {
            Rectangle()
                .fill(
                    LinearGradient(
                        colors: [color.opacity(0.0), color.opacity(0.45)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(height: 1)

            HStack(spacing: 5) {
                Circle()
                    .fill(color.opacity(0.55))
                    .frame(width: 3, height: 3)

                Rectangle()
                    .fill(color)
                    .frame(width: 7, height: 7)
                    .rotationEffect(.degrees(45))

                Circle()
                    .fill(color.opacity(0.55))
                    .frame(width: 3, height: 3)
            }

            Rectangle()
                .fill(
                    LinearGradient(
                        colors: [color.opacity(0.45), color.opacity(0.0)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(height: 1)
        }
        .accessibilityHidden(true)
    }
}

/// Delicate geometric manuscript corner flourish for Postcard Studio and hero frames.
public struct ManuscriptCornerOrnament: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        var path = Path()
        let w = rect.width
        let h = rect.height
        path.move(to: CGPoint(x: 0, y: h))
        path.addLine(to: CGPoint(x: 0, y: 0))
        path.addLine(to: CGPoint(x: w, y: 0))

        path.move(to: CGPoint(x: w * 0.26, y: h * 0.65))
        path.addLine(to: CGPoint(x: w * 0.26, y: h * 0.26))
        path.addLine(to: CGPoint(x: w * 0.65, y: h * 0.26))
        return path
    }
}
