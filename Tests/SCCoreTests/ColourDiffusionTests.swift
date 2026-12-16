import XCTest
@testable import SCCore

/// Error diffusion with colour palettes (the original offered it for greys only).
final class ColourDiffusionTests: XCTestCase {
    /// A flat picture of one 8-bit colour.
    func planes(_ r: UInt8, _ g: UInt8, _ b: UInt8, width: Int = 32, height: Int = 32) -> Remapper.Planes {
        let n = width * height
        return Remapper.Planes(width: width, height: height, r: [UInt8](repeating: r, count: n),
                               g: [UInt8](repeating: g, count: n), b: [UInt8](repeating: b, count: n))
    }

    func render(_ p: Remapper.Planes, _ entries: [UInt16], is640: Bool = false) -> ScreenImage {
        var screen = ScreenImage(width: p.width, height: p.height, is640: is640,
                                 palettes: [Remapper.colourTable(entries)])
        Remapper.render(p, lines: 0..<p.height, entries: entries, algorithm: .errorDiffusion, into: &screen)
        return screen
    }

    func testAPaletteColourStaysThatColour() {
        let entries = PalettePrototype.defaultColor(.mode320).entries.map { $0 & 0x0FFF }
        let c = entries[9]
        let p = planes(UInt8(ColorMath.red(c) * 17), UInt8(ColorMath.green(c) * 17), UInt8(ColorMath.blue(c) * 17))
        let screen = render(p, entries)
        XCTAssertTrue(screen.pixels.allSatisfy { entries[Int($0)] == c }, "no noise on an exact colour")
    }

    func testAColourBetweenTwoKeepsItsAverage() {
        // Only black and red: a mid red becomes a mix whose average intensity is the wanted one.
        let entries: [UInt16] = (0..<16).map { $0 & 1 == 0 ? 0x000 : 0xF00 }
        let screen = render(planes(128, 0, 0, width: 64, height: 64), entries)
        let red = Double(screen.pixels.filter { $0 & 1 == 1 }.count) / Double(screen.pixels.count)
        XCTAssertEqual(red * 255, Double(Remapper.intensity8[128]), accuracy: 255 * 0.03)
        XCTAssertGreaterThan(red, 0.1)
    }

    func testReservedColoursAreNeverUsed() {
        var entries = [UInt16](repeating: 0x000, count: 16)
        entries[0] = 0xF00 | PalettePrototype.reserved
        entries[1] = 0xF00
        let screen = render(planes(255, 0, 0), entries)
        XCTAssertTrue(screen.pixels.allSatisfy { $0 == 1 })
    }

    func testEach640ColumnUsesItsOwnColours() {
        // 640 mode: 4 colours, pixels 0-3.
        let four: [UInt16] = [0x000, 0xF00, 0x0F0, 0xFFF]
        XCTAssertTrue(render(planes(200, 120, 40), four, is640: true).pixels.allSatisfy { $0 < 4 })
        // 640 dither mode: even columns slots 0-3, odd columns 4-7. A colour only an odd slot has
        // shows on every odd column as that slot.
        let eight: [UInt16] = [0x000, 0xF00, 0x0F0, 0xFFF, 0x000, 0x00F, 0xF0F, 0xFF0]
        let screen = render(planes(0, 0, 255), eight, is640: true)
        XCTAssertTrue(screen.pixels.allSatisfy { $0 < 4 })
        for y in 0..<screen.height {
            for x in stride(from: 1, to: screen.width, by: 2) { XCTAssertEqual(screen.pixels[y * screen.width + x], 1) }
        }
    }

    func testColourDiffusionDiffersFromPatternDither() {
        var image = TrueColorImage(width: 64, height: 40)
        for y in 0..<40 { for x in 0..<64 { image.setPixel(x, y, UInt8(x * 4), UInt8(y * 6), UInt8(255 - x * 4)) } }
        func remap(_ a: RenderAlgorithm) -> ScreenImage {
            Remapper.remap(image, options: RemapOptions(mode: .mode320, prototype: .calculated(.mode320),
                                                        algorithm: a, outputWidth: 64, outputHeight: 40))
        }
        let diffused = remap(.errorDiffusion), dithered = remap(.patternDither)
        XCTAssertNotEqual(diffused.pixels, dithered.pixels)
        XCTAssertEqual(diffused.palettes, dithered.palettes, "the same palette, only rendered differently")
    }
}
