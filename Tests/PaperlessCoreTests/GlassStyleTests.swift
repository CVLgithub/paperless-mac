import XCTest
@testable import PaperlessCore

final class GlassStyleTests: XCTestCase {
    private let papers = [GlassColor(0xFFFFFF), GlassColor(0x000000), GlassColor(0xD9480F), GlassColor(0x3558D8)]

    /// The system does not say how much its material covers. Half is a careful guess; the light grey and the
    /// dark grey are measured from pictures of the app.
    private func material(isDark: Bool) -> GlassColor { isDark ? GlassColor(0x252525, 0.5) : GlassColor(0xE6E6E6, 0.5) }

    /// Every ground that can be seen below text of this kind of glass.
    private func grounds(_ kind: GlassKind, isDark: Bool, mode: GlassMode) -> [GlassColor] {
        guard mode.isTranslucent else { return [kind.solid(isDark: isDark)] }
        return papers.map { kind.tint(isDark: isDark).over(material(isDark: isDark).over($0)) }
    }

    func testTextStaysReadableOnEveryGlass() {
        for isDark in [false, true] {
            let ink = GlassInk.ink(isDark: isDark)
            for mode in GlassMode.allCases {
                for kind in GlassKind.allCases {
                    for ground in grounds(kind, isDark: isDark, mode: mode) {
                        let context = "\(kind) \(mode) dark: \(isDark)"
                        for text in [ink.primary, ink.secondary, ink.accent, ink.danger, ink.warning, ink.success] {
                            XCTAssertGreaterThanOrEqual(text.contrast(to: ground), 4.5, context)
                        }
                        XCTAssertGreaterThanOrEqual(ink.accent.contrast(to: ink.lens.over(ground)), 4.5, context)
                        XCTAssertGreaterThanOrEqual(ink.danger.contrast(to: ink.dangerLens.over(ground)), 4.5, context)
                        XCTAssertGreaterThanOrEqual(ink.primary.contrast(to: ink.hover.over(ground)), 4.5, context)
                        XCTAssertGreaterThanOrEqual(ink.secondary.contrast(to: ink.hover.over(ground)), 4.5, context)
                    }
                }
            }
        }
    }

    func testMainTextIsReadableEvenIfTheMaterialCoversNothing() {
        for isDark in [false, true] {
            for kind in GlassKind.allCases {
                for paper in papers {
                    let ground = kind.tint(isDark: isDark).over(paper)
                    XCTAssertGreaterThanOrEqual(GlassInk.ink(isDark: isDark).primary.contrast(to: ground), 4.5)
                }
            }
        }
    }

    func testGlassIsMoreTransparentThanBefore() {
        for kind in GlassKind.allCases {
            for isDark in [false, true] {
                XCTAssertLessThan(kind.tint(isDark: isDark).alpha, 0.82)
                XCTAssertEqual(kind.solid(isDark: isDark).alpha, 1)
                XCTAssertEqual(kind.ground(isDark: isDark, mode: .solid), kind.solid(isDark: isDark))
                XCTAssertEqual(kind.ground(isDark: isDark, mode: .glass), kind.tint(isDark: isDark))
            }
        }
    }

    func testContrastFollowsWCAG() {
        XCTAssertEqual(GlassColor(0xFFFFFF).contrast(to: GlassColor(0x000000)), 21, accuracy: 0.001)
        XCTAssertEqual(GlassColor(0x767676).contrast(to: GlassColor(0xFFFFFF)), 4.54, accuracy: 0.01)
        XCTAssertEqual(GlassColor.black(0.5).over(.white(1)), GlassColor(red: 0.5, green: 0.5, blue: 0.5))
        // Two layers above each other look like their mixture, whatever lies below.
        let hover = GlassColor.white(0.45), tint = GlassKind.bar.tint(isDark: true), paper = GlassColor(0xD9480F)
        let both = hover.over(tint).over(paper), each = hover.over(tint.over(paper))
        XCTAssertEqual(both.red, each.red, accuracy: 1e-9)
        XCTAssertEqual(both.blue, each.blue, accuracy: 1e-9)
        XCTAssertEqual(GlassColor.black(0).over(.black(0)).alpha, 0)
    }

    func testSystemSettingsWinOverTheSwitch() {
        func mode(_ isWanted: Bool, _ transparency: Bool, _ contrast: Bool) -> GlassMode {
            GlassMode.resolve(isWanted: isWanted, reducesTransparency: transparency, increasesContrast: contrast)
        }
        XCTAssertEqual(mode(true, false, false), .glass)
        XCTAssertEqual(mode(false, false, false), .solid)
        XCTAssertEqual(mode(true, true, false), .solid)
        XCTAssertEqual(mode(true, false, true), .highContrast)
        XCTAssertEqual(mode(false, true, true), .highContrast)
    }

    func testEdgeIsBrightestAboveAndDimmestAtTheSides() {
        for isDark in [false, true] {
            let edge = GlassEdgeStyle.edge(isDark: isDark, mode: .glass)
            XCTAssertGreaterThan(edge.top.alpha, edge.bottom.alpha)
            XCTAssertGreaterThan(edge.bottom.alpha, edge.side.alpha)
            let line = GlassEdgeStyle.edge(isDark: isDark, mode: .highContrast)
            XCTAssertEqual(line.top, line.bottom)
            XCTAssertEqual(line.glow.alpha, 0)
            XCTAssertGreaterThan(line.top.alpha, GlassEdgeStyle.edge(isDark: isDark, mode: .solid).top.alpha)
        }
    }

    func testStrongLineCanBeSeen() {
        for isDark in [false, true] {
            let line = GlassEdgeStyle.edge(isDark: isDark, mode: .highContrast).top
            for kind in GlassKind.allCases {
                let ground = kind.solid(isDark: isDark)
                XCTAssertGreaterThanOrEqual(line.over(ground).contrast(to: ground), 3)
            }
        }
    }

    func testStopsOfTheEdgeStayInOrder() {
        let edge = GlassEdgeStyle.edge(isDark: false, mode: .glass)
        for height in [CGFloat(0), 1, 20, 34, 52, 600] {
            let stops = edge.stops(height: height, reach: GlassEdgeStyle.reach(radius: 22, height: height))
            XCTAssertEqual(stops.map(\.location), stops.map(\.location).sorted())
            XCTAssertEqual(stops.first?.color, edge.top)
            XCTAssertEqual(stops.last?.color, edge.bottom)
        }
        XCTAssertEqual(GlassEdgeStyle.reach(radius: 17, height: 34), 0.46 * 34, accuracy: 0.001)
        XCTAssertEqual(GlassEdgeStyle.reach(radius: 22, height: 600), 22)
    }

    func testOnlyTheMiddleOfThePictureGrows() {
        for scale in [CGFloat(1), 2] {
            for (radius, height) in [(CGFloat(17), CGFloat(34)), (26, 52), (22, 600), (12, 400), (0, 80)] {
                for shadow in [GlassShadow.bar, .floating, .panel] {
                    let slice = GlassEdgeSlice.compute(radius: radius, height: height, shadow: shadow, scale: scale)
                    XCTAssertEqual(slice.center.midX, 0.5, accuracy: 0.0001)
                    XCTAssertEqual(slice.center.midY, 0.5, accuracy: 0.0001)
                    XCTAssertEqual(slice.center.width * slice.size.width * scale, 1, accuracy: 0.0001)
                    // Corner and shadow lie outside of the part that is stretched.
                    let left = slice.center.minX * slice.size.width
                    XCTAssertGreaterThanOrEqual(left + 0.0001, slice.shape.minX + radius)
                    let glass = CGRect(origin: .zero, size: CGSize(width: slice.shape.width, height: height))
                    XCTAssertGreaterThanOrEqual(height + 0.0001, min(slice.shape.height, height), "\(glass)")
                }
            }
        }
        // A capsule keeps its height, so the light on its edge is never squeezed.
        XCTAssertEqual(GlassEdgeSlice.compute(radius: 17, height: 34, shadow: .bar, scale: 2).shape.height, 34)
    }

    func testShadowsHaveRoom() {
        XCTAssertEqual(GlassShadow.bar.margin, 13)
        XCTAssertEqual(GlassShadow.floating.margin, 28)
        for shadow in [GlassShadow.bar, .floating, .panel] {
            XCTAssertLessThan(shadow.contact.blur, shadow.depth.blur)
            XCTAssertGreaterThan(shadow.depth.opacity(isDark: true), shadow.depth.opacity(isDark: false))
        }
    }

    func testCornersShareTheirCentre() {
        XCTAssertEqual(GlassRadius.inner(of: GlassRadius.sidebar, distance: 11), 11)
        XCTAssertEqual(GlassRadius.inner(of: GlassRadius.stage, distance: 10), 12)
        XCTAssertEqual(GlassRadius.inner(of: 26, distance: 9), 17)
        XCTAssertEqual(GlassRadius.inner(of: 8, distance: 10, atLeast: 4), 4)
    }

    func testContentFadesOutBelowTheTopBar() {
        for mode in GlassMode.allCases {
            let stops = GlassScrollEdge.stops(mode: mode, barHeight: 56)
            XCTAssertEqual(stops.map(\.location), stops.map(\.location).sorted())
            XCTAssertEqual(stops.map(\.opacity), stops.map(\.opacity).sorted(by: >))
            XCTAssertEqual(stops.last?.opacity, 0)
        }
        // Without transparency nothing may be seen behind the controls.
        XCTAssertEqual(GlassScrollEdge.stops(mode: .solid, barHeight: 56)[1].opacity, 1)
    }
}
