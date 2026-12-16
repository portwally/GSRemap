import XCTest
@testable import SCCore

/// Multipalette "A palette for every line (3200 colors)".
final class PerLineTests: XCTestCase {
    /// A picture whose lines each have colours of their own: a hue that turns down the
    /// picture, a brightness ramp across it.
    func picture(_ w: Int, _ h: Int) -> TrueColorImage {
        var image = TrueColorImage(width: w, height: h)
        for y in 0..<h {
            for x in 0..<w {
                let i = (y * w + x) * 3
                image.rgb[i] = UInt8((x * 255 / max(1, w - 1) + y * 37) & 255)
                image.rgb[i + 1] = UInt8((y * 255 / max(1, h - 1)) & 255)
                image.rgb[i + 2] = UInt8((255 - x * 255 / max(1, w - 1) + y * 11) & 255)
            }
        }
        return image
    }

    func remap(_ image: TrueColorImage, _ algorithm: RenderAlgorithm = .patternDither) -> ScreenImage {
        var options = RemapOptions(mode: .multipalette, prototype: .calculated(.multipalette), algorithm: algorithm,
                                   outputWidth: image.width, outputHeight: image.height)
        options.multipalette = .perLine
        return Remapper.remap(image, options: options)
    }

    func testEveryLineHasItsOwnPalette() {
        let image = picture(320, 200)
        let screen = remap(image)
        XCTAssertEqual(screen.palettes.count, 200)
        XCTAssertFalse(screen.is640)
        for y in 0..<200 {
            XCTAssertEqual(screen.scbs[y], UInt8(y & 15))
            XCTAssertEqual(screen.paletteIndex(line: y), y)
        }
        // Each line's palette is the one calculated from that line alone.
        let planes = Remapper.scale(image, width: 320, height: 200)
        let prototype = PalettePrototype.calculated(.mode320).entries
        for y in [0, 1, 57, 199] {
            let entries = PaletteCalculator.calculate(prototype: prototype,
                                                      histogram: Remapper.histogram(planes, lines: y..<(y + 1)))
            XCTAssertEqual(screen.palettes[y], Remapper.colourTable(entries), "line \(y)")
        }
    }

    func testMoreColoursThanSixteenPalettes() {
        let image = picture(320, 200)
        var options = RemapOptions(mode: .multipalette, prototype: .calculated(.multipalette),
                                   outputWidth: 320, outputHeight: 200)
        let sixteen = Remapper.remap(image, options: options)
        options.multipalette = .perLine
        let lines = Remapper.remap(image, options: options)
        func colours(_ s: ScreenImage) -> Int {
            var seen = Set<Color12>()
            for y in 0..<s.height { for x in 0..<s.width { seen.insert(s.colour(x, y)) } }
            return seen.count
        }
        XCTAssertGreaterThan(colours(lines), colours(sixteen))
    }

    func testSavesAs3200AndBack() throws {
        let screen = remap(picture(320, 200), .closestMatch)
        let file = try SHRFormats.save3200(screen)
        XCTAssertEqual(file.count, 38400)
        let loaded = try SHRFormats.load3200(file)
        for y in [0, 99, 199] {
            for x in [0, 160, 319] { XCTAssertEqual(loaded.colour(x, y), screen.colour(x, y)) }
        }
        // Formats with 16 colour tables refuse it; Apple Preferred keeps every palette.
        XCTAssertThrowsError(try SHRFormats.saveScreen(screen))
        let apf = try SHRFormats.loadApplePreferred(SHRFormats.saveApplePreferred(screen))
        XCTAssertEqual(apf.palettes.count, 200)
        XCTAssertEqual(apf.pixels, screen.pixels)
    }

    func testThe3200FormatsLoadEveryLinesPalette() throws {
        // "3200 color" files (plain, compressed .3201) and DreamGrafix 3200 open as screens
        // with a palette for every line, numbered 0-15 in turn as a remap makes them.
        let screen = remap(picture(320, 200), .closestMatch)
        let plain = try SHRFormats.save3200(screen)
        let packed = Array("APP".utf8) + [0] + Array(plain[32000...]) + PackBytes.pack(Array(plain[..<32000]))
        let files = [("3200", plain), ("3200c", packed), ("drm3200", try IIgsFormats.saveDreamGrafix(screen))]
        let formats = FormatRegistry.loadCategories.flatMap(\.formats)
        for (id, data) in files {
            let format = try XCTUnwrap(formats.first { $0.id == id })
            XCTAssertFalse(format.trueColor, id)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("perline-\(id).bin")
            try Data(data).write(to: url)
            guard case .screen(let loaded) = try format.load(url) else { return XCTFail("\(id): not a screen") }
            XCTAssertEqual(loaded.palettes.count, 200, id)
            XCTAssertEqual(loaded.scbs[17], 1, id)
            XCTAssertEqual(loaded.toTrueColor().rgb, screen.toTrueColor().rgb, id)
        }
    }

    func testShortPictureUsesItsSCBs() {
        // 16 lines or fewer: as many palettes as lines, the SCBs pick them.
        let screen = remap(picture(100, 12))
        XCTAssertEqual(screen.palettes.count, 12)
        XCTAssertEqual(screen.paletteIndex(line: 11), 11)
    }

    func testCroppedKeepsEachLinesPalette() {
        let screen = remap(picture(320, 200))
        for (top, bottom) in [(5, 15), (30, 130)] {
            let part = screen.cropped(left: 10, top: top, right: 200, bottom: bottom)
            XCTAssertEqual(part.palettes.count, bottom - top)
            for y in 0..<part.height {
                XCTAssertEqual(part.colour(7, y), screen.colour(17, y + top), "crop \(top)-\(bottom), line \(y)")
            }
        }
    }

    func testListedAsATechnique() {
        XCTAssertEqual(MultipaletteOption.allCases.last, .perLine)
        XCTAssertEqual(MultipaletteOption.perLine.title, "A palette for every line (3200 colors)")
    }
}
