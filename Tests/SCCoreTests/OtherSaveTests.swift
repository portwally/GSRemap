import ImageIO
import XCTest
@testable import SCCore

/// The saves for other computers and the Mac, each loaded back with GS Remap's own loaders.
final class OtherSaveTests: XCTestCase {
    /// A palette with an odd value in it (so the ST loader reads the STE's fourth bit).
    let palette: [Color12] = [0x000, 0xF00, 0x0F0, 0x00F, 0x123, 0x456, 0x789, 0xABC,
                              0xDEF, 0xFED, 0xCBA, 0x987, 0x654, 0x321, 0x777, 0xFFF]

    func screen(_ w: Int, _ h: Int, is640: Bool, palettes: [[Color12]]? = nil) -> ScreenImage {
        var s = ScreenImage(width: w, height: h, is640: is640, palettes: palettes ?? [palette])
        for i in 0..<s.pixels.count { s.pixels[i] = UInt8((i * 7 + i / w * 3) % (is640 ? 4 : 16)) }
        return s
    }

    func rgb(_ s: ScreenImage) -> [UInt8] {
        var out: [UInt8] = []
        for y in 0..<s.height { for x in 0..<s.width { let (r, g, b) = ColorMath.rgb8(s.colour(x, y)); out += [r, g, b] } }
        return out
    }

    func colours(_ s: ScreenImage) -> [Color12] {
        (0..<s.height).flatMap { y in (0..<s.width).map { s.colour($0, y) & 0xFFF } }
    }

    func testAmigaIFFKeepsEveryColour() throws {
        // One palette: 320 mode, 640 dither mode (16 colours by column), an odd width.
        for s in [screen(320, 200, is640: false), screen(640, 200, is640: true, palettes: [ScreenImage.standard640]),
                  screen(37, 5, is640: false)] {
            let file = OtherSaves.amigaIFF(s)
            XCTAssertEqual(Array(file[0..<4]), Array("FORM".utf8))
            XCTAssertEqual(file[8 + 4 + 8 + 8], 4)                       // 4 planes
            XCTAssertEqual(try AmigaFormats.loadIFF(file).rgb, rgb(s))
        }
        // Three palettes: one colour map of the colours used.
        var multi = screen(320, 30, is640: false, palettes: [palette, palette.reversed(), palette.map { $0 ^ 0x111 }])
        for y in 0..<30 { multi.scbs[y] = UInt8(y % 3) }
        XCTAssertEqual(try AmigaFormats.loadIFF(OtherSaves.amigaIFF(multi)).rgb, rgb(multi))
        // A palette for every line (3200 colours): 24 bit.
        let lines = (0..<200).map { y in (0..<16).map { Color12((y * 16 + $0) % 4096) } }
        let many = screen(320, 200, is640: false, palettes: lines)
        let file = OtherSaves.amigaIFF(many)
        XCTAssertEqual(file[8 + 4 + 8 + 8], 24)
        XCTAssertEqual(try AmigaFormats.loadIFF(file).rgb, rgb(many))
    }

    func testPackBits() {
        let rows: [[UInt8]] = [[], [7], [1, 2, 3], [5, 5, 5, 5, 1, 2, 2, 9], [UInt8](repeating: 0, count: 300),
                               (0..<300).map { UInt8($0 & 255) }]
        for row in rows { XCTAssertEqual(unpackBits(OtherSaves.packBits(row[...]), from: 0, count: row.count).bytes, row) }
    }

    func testAtariSTSaves() throws {
        let low = screen(320, 200, is640: false)
        let pi1 = try OtherSaves.degas(low, medium: false)
        XCTAssertEqual(pi1.count, 32034)
        XCTAssertEqual(colours(try AtariFormats.loadDegas(pi1)), colours(low))
        let neo = try OtherSaves.neochrome(low)
        XCTAssertEqual(neo.count, 32128)
        XCTAssertEqual(colours(try AtariFormats.loadNeochrome(neo)), colours(low))

        // 640 mode: its four colours in every column group.
        let four: [Color12] = [0x000, 0xF31, 0x3AF, 0xFFF]
        let medium = screen(640, 200, is640: true, palettes: [four + four + four + four])
        XCTAssertEqual(colours(try AtariFormats.loadDegas(try OtherSaves.degas(medium, medium: true))), colours(medium))
        XCTAssertEqual(colours(try AtariFormats.loadNeochrome(try OtherSaves.neochrome(medium))), colours(medium))

        // A smaller picture sits at the top left.
        let small = screen(100, 50, is640: false)
        let back = try AtariFormats.loadDegas(try OtherSaves.degas(small, medium: false))
        XCTAssertEqual(back.colour(99, 49), small.colour(99, 49))
        XCTAssertEqual(back.colour(100, 0), palette[0])

        // What doesn't fit says so.
        XCTAssertThrowsError(try OtherSaves.degas(medium, medium: false))
        XCTAssertThrowsError(try OtherSaves.degas(low, medium: true))
        XCTAssertThrowsError(try OtherSaves.degas(screen(640, 200, is640: true, palettes: [ScreenImage.standard640]), medium: true))
        XCTAssertThrowsError(try OtherSaves.degas(screen(320, 240, is640: false), medium: false))
        var two = screen(320, 200, is640: false, palettes: [palette, palette.reversed()])
        two.scbs[5] = 1
        XCTAssertThrowsError(try OtherSaves.neochrome(two))
    }

    func testMSXScreen5() throws {
        for s in [screen(320, 200, is640: false), screen(640, 200, is640: true, palettes: [ScreenImage.standard640])] {
            let file = try OtherSaves.msxScreen5(s)
            XCTAssertEqual(file.count, 7 + 0x76A0)
            let back = try MSXFormats.loadScreen5(file)
            XCTAssertEqual(back.width, 256)
            XCTAssertEqual(back.height, 212)
            func level(_ n: Int) -> UInt8 { UInt8(MSXFormats.levels[Int((Double(n) * 7 / 15).rounded())]) }
            for (x, y) in [(0, 0), (1, 0), (255, 211), (100, 37), (17, 200)] {
                let c = s.colour(x * s.width / 256, y * 200 / 212)
                let want = [level(Int(c >> 8) & 15), level(Int(c >> 4) & 15), level(Int(c) & 15)]
                XCTAssertEqual(Array(back.rgb[((y * 256 + x) * 3)..<((y * 256 + x) * 3 + 3)]), want, "\(x),\(y)")
            }
        }
        XCTAssertThrowsError(try OtherSaves.msxScreen5(screen(400, 200, is640: false)))
    }

    func testMacIcon() throws {
        var s = screen(32, 16, is640: false)
        for i in 0..<s.pixels.count where i % 32 < 4 { s.pixels[i] = 15 }      // a white band at the left
        let file = try OtherSaves.macIcon(s, whiteIsTransparent: true)
        XCTAssertEqual(Array(file[0..<4]), Array("icns".utf8))
        XCTAssertEqual(longBE(file, 4), file.count)
        guard let source = CGImageSourceCreateWithData(Data(file) as CFData, nil) else { return XCTFail() }
        let sizes = (0..<CGImageSourceGetCount(source)).compactMap { CGImageSourceCreateImageAtIndex(source, $0, nil)?.width }
        XCTAssertEqual(Set(sizes), [16, 32, 64, 128, 256, 512, 1024])
        // At 1024: the picture (64 x 32 as it looks) fills the width, centred down; white is clear.
        let big = try XCTUnwrap((0..<CGImageSourceGetCount(source)).compactMap { CGImageSourceCreateImageAtIndex(source, $0, nil) }
            .first { $0.width == 1024 })
        let context = try XCTUnwrap(CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 4096,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(big, in: CGRect(x: 0, y: 0, width: 1024, height: 1024))
        let px = context.data!.assumingMemoryBound(to: UInt8.self)
        func alpha(_ x: Int, _ y: Int) -> UInt8 { px[(y * 1024 + x) * 4 + 3] }
        XCTAssertEqual(alpha(512, 100), 0)        // the clear margin above
        XCTAssertEqual(alpha(20, 512), 0)         // the white band
        XCTAssertEqual(alpha(600, 512), 255)      // the picture
    }

    func testJPEGAndHEIC() throws {
        let s = screen(320, 200, is640: false)
        for id in ["jpeg", "heic"] {
            let format = try XCTUnwrap(FormatRegistry.saveFormats.first { $0.id == id })
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("gsremap-test" + format.suffix)
            try format.save(s, url, SaveOptions())
            let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            XCTAssertEqual([image.width, image.height], [640, 400], id)
            try? FileManager.default.removeItem(at: url)
        }
    }
}
