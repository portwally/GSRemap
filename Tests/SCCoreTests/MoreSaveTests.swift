import XCTest
@testable import SCCore

/// Degas Elite, Amstrad CPC, MSX2 Screens 7 and 8, MacPaint, PCX and PPM, each loaded back
/// with GS Remap's own loaders.
final class MoreSaveTests: XCTestCase {
    let palette: [Color12] = [0x000, 0xF00, 0x0F0, 0x00F, 0x123, 0x456, 0x789, 0xABC,
                              0xDEF, 0xFED, 0xCBA, 0x987, 0x654, 0x321, 0x777, 0xFFF]
    /// Colours the CPC and the MSX2 show exactly (CPC: off, half, full; MSX2: 8 levels).
    let cpcColours: [Color12] = [0x000, 0xF00, 0x0F0, 0x00F, 0x888, 0xF80, 0x08F, 0xFFF,
                                 0x800, 0x080, 0x008, 0xFF0, 0x0FF, 0xF0F, 0x8F8, 0xF88]

    func screen(_ w: Int, _ h: Int, is640: Bool, palettes: [[Color12]]? = nil) -> ScreenImage {
        var s = ScreenImage(width: w, height: h, is640: is640, palettes: palettes ?? [palette])
        for i in 0..<s.pixels.count { s.pixels[i] = UInt8((i * 7 + i / w * 3) % (is640 ? 4 : 16)) }
        return s
    }

    func colours(_ s: ScreenImage) -> [Color12] {
        (0..<s.height).flatMap { y in (0..<s.width).map { s.colour($0, y) & 0xFFF } }
    }

    func rgb(_ s: ScreenImage) -> [UInt8] {
        var out: [UInt8] = []
        for y in 0..<s.height { for x in 0..<s.width { let (r, g, b) = ColorMath.rgb8(s.colour(x, y)); out += [r, g, b] } }
        return out
    }

    func testDegasElite() throws {
        let low = screen(320, 200, is640: false)
        let pc1 = try OtherSaves.degasElite(low, medium: false)
        XCTAssertEqual(Array(pc1[0..<2]), [0x80, 0])
        XCTAssertEqual(colours(try AtariFormats.loadDegasElite(pc1)), colours(low))
        XCTAssertLessThan(pc1.count, 32034 + 32 + 400)
        XCTAssertEqual(Array(pc1.suffix(32)), [UInt8](repeating: 0, count: 16) + [0, 1, 0, 1, 0, 1, 0, 1] + [UInt8](repeating: 0, count: 8))
        // Blank: every plane's line packs to one run of 40 or 80 zeros (2 bytes).
        let blank = ScreenImage(width: 320, height: 200, is640: false, palettes: [palette])
        XCTAssertEqual(try OtherSaves.degasElite(blank, medium: false).count, 34 + 200 * 4 * 2 + 32)
        let mono4 = palette.prefix(4)
        let med = screen(640, 200, is640: true, palettes: [Array(mono4 + mono4 + mono4 + mono4)])
        let pc2 = try OtherSaves.degasElite(med, medium: true)
        XCTAssertEqual(colours(try AtariFormats.loadDegasElite(pc2)), colours(med))
        XCTAssertThrowsError(try OtherSaves.degasElite(med, medium: false))
        XCTAssertThrowsError(try OtherSaves.degasElite(screen(640, 200, is640: true, palettes: [ScreenImage.standard640]), medium: true))
    }

    func testCPC() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cpc-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        // Mode 0: pairs of equal pixels come back exactly, in the CPC's colours.
        var s0 = ScreenImage(width: 320, height: 200, is640: false, palettes: [cpcColours])
        for y in 0..<200 { for x in 0..<320 { s0.pixels[y * 320 + x] = UInt8((x / 2 + y) % 16) } }
        let f0 = try OtherSaves.cpcScreen(s0, mode: 0, name: "Parrot.scr")
        XCTAssertEqual(f0.scr.count, 128 + 16384)
        XCTAssertEqual(Array(f0.scr[1..<12]), Array("PARROT  SCR".utf8))
        XCTAssertEqual(f0.pal.count, 239)
        let u0 = dir.appendingPathComponent("PARROT.SCR")
        try Data(f0.scr).write(to: u0)
        try Data(f0.pal).write(to: dir.appendingPathComponent(OtherSaves.cpcPalName("PARROT.SCR")))
        XCTAssertEqual(colours(try CPCFormats.load(u0, mode: 1)), colours(s0))
        // Mode 1 from 640 mode: each CPC pixel is a pair of IIgs pixels.
        let four = Array(cpcColours.prefix(4))
        var s1 = ScreenImage(width: 640, height: 200, is640: true, palettes: [four + four + four + four])
        for y in 0..<200 { for x in 0..<640 { s1.pixels[y * 640 + x] = UInt8((x / 2 + y / 3) % 4) } }
        let f1 = try OtherSaves.cpcScreen(s1, mode: 1, name: "A.SCR")
        let u1 = dir.appendingPathComponent("A.SCR")
        try Data(f1.scr).write(to: u1)
        try Data(f1.pal).write(to: dir.appendingPathComponent("A.PAL"))
        let back = try CPCFormats.load(u1, mode: 0)
        XCTAssertEqual(back.width, 320)
        for y in 0..<200 { for x in 0..<320 { XCTAssertEqual(back.colour(x, y) & 0xFFF, s1.colour(x * 2, y) & 0xFFF) } }
        // Colours round to off, half or full; the wrong modes are refused.
        XCTAssertEqual(CPCFormats.hardware[OtherSaves.cpcInk(0x3B4)], 0x088)
        XCTAssertThrowsError(try OtherSaves.cpcScreen(s1, mode: 0, name: "X"))
        XCTAssertThrowsError(try OtherSaves.cpcScreen(s0, mode: 1, name: "X"))
        XCTAssertEqual(OtherSaves.cpcPalName("pic.scr"), "pic.pal")
        XCTAssertEqual(OtherSaves.cpcPalName("PIC"), "PIC.PAL")
    }

    func testMSX() throws {
        // Screen 5 is the same as before; Screen 7 is 512 wide with the palette at $FA80.
        let msxPal: [Color12] = (0..<16).map { (i: Int) -> Color12 in
            let r = (i * 2) & 14, g = (i * 6) & 14, b = (i * 10) & 14
            return Color12(r << 8 | g << 4 | b)
        }
        let s = screen(640, 200, is640: true, palettes: [msxPal])
        let sc7 = try OtherSaves.msxScreen7(s)
        XCTAssertEqual(sc7.count, 7 + 0xFAA0)
        XCTAssertEqual(Array(sc7[0..<7]), [0xFE, 0, 0, 0x9F, 0xFA, 0, 0])
        let t7 = try MSXFormats.loadScreen7(sc7)
        XCTAssertEqual(t7.width, 512)
        // MSX (x, y) holds the palette entry of IIgs (x * 640 / 512, y * 200 / 212).
        for (x, y) in [(0, 0), (5, 7), (511, 211), (300, 100), (77, 150)] {
            let byte = Int(sc7[7 + y * 256 + x / 2])
            XCTAssertEqual(x & 1 == 0 ? byte >> 4 : byte & 15, OtherSaves.entry(s, x * 640 / 512, y * 200 / 212), "\(x),\(y)")
        }
        // The palette: each channel rounded to 8 levels.
        XCTAssertEqual(Array(sc7[(7 + 0xFA80 + 2)...(7 + 0xFA80 + 3)]), [OtherSaves.msxThree(2) << 4 | OtherSaves.msxThree(10), OtherSaves.msxThree(6)])
        XCTAssertEqual(try OtherSaves.msxScreen5(screen(320, 200, is640: false)).count, 30375)
        // Screen 8: any picture, the colour rounded to green and red 3 bits, blue 2.
        var multi = screen(320, 200, is640: false, palettes: [palette, palette.reversed()])
        for y in 0..<200 { multi.scbs[y] = UInt8(y & 1) }
        let sc8 = try OtherSaves.msxScreen8(multi)
        XCTAssertEqual(sc8.count, 7 + 54272)
        XCTAssertEqual(sc8[7 + 0], 0)                               // (0, 0): black
        let t8 = try MSXFormats.loadScreen8(sc8)
        let c = multi.colour(10 * 320 / 256, 20 * 200 / 212)
        let at = (20 * 256 + 10) * 3
        XCTAssertLessThanOrEqual(abs(Int(t8.rgb[at]) - Int(ColorMath.rgb8(c).0)), 18)
        XCTAssertLessThanOrEqual(abs(Int(t8.rgb[at + 2]) - Int(ColorMath.rgb8(c).2)), 43)
    }

    func testMacPaint() throws {
        // Black and white stay black and white; a 320 x 200 screen fills 576 x 360.
        var s = ScreenImage(width: 320, height: 200, is640: false, palettes: [[0x000] + [Color12](repeating: 0xFFF, count: 15)])
        for y in 0..<200 { for x in 0..<320 { s.pixels[y * 320 + x] = (x / 16 + y / 10) & 1 == 0 ? 0 : 1 } }
        let file = try OtherSaves.macPaint(s)
        XCTAssertEqual(Array(file[0..<512]), [UInt8](repeating: 0, count: 512))
        let back = try MacFormats.loadMacPaint320(file)
        for (x, y) in [(0, 0), (40, 30), (575, 359), (300, 200)] {
            let ink = s.colour(x * 320 / 576, y * 200 / 360) == 0x000
            XCTAssertEqual(back.pixels[y * 576 + x] == 0, ink, "\(x),\(y)")
        }
        for y in 360..<720 { XCTAssertTrue((0..<576).allSatisfy { back.pixels[y * 576 + $0] == 15 }) }
        // A MacPaint picture opened in 320 mode saves back as it was.
        XCTAssertEqual(try OtherSaves.macPaint(back), file)
        // Middle grey is half black.
        let grey = ScreenImage(width: 320, height: 200, is640: false, palettes: [[Color12](repeating: 0x888, count: 16)])
        let g = try MacFormats.loadMacPaint320(try OtherSaves.macPaint(grey))
        let black = (0..<(576 * 360)).filter { g.pixels[$0] == 0 }.count
        XCTAssertEqual(Double(black) / Double(576 * 360), 0.5, accuracy: 0.07)
    }

    func testPCX() throws {
        for s in [screen(320, 200, is640: false), screen(640, 200, is640: true, palettes: [ScreenImage.standard640]),
                  screen(37, 5, is640: false)] {
            let file = try OtherSaves.pcx(s)
            XCTAssertEqual(Array(file[0..<4]), [0x0A, 5, 1, 8])
            XCTAssertEqual(file[file.count - 769], 0x0C)
            XCTAssertEqual(try PCFormats.loadPCX(file).rgb, rgb(s))
        }
        var multi = screen(320, 30, is640: false, palettes: [palette, palette.reversed(), palette.map { $0 ^ 0x111 }])
        for y in 0..<30 { multi.scbs[y] = UInt8(y % 3) }
        XCTAssertEqual(try PCFormats.loadPCX(OtherSaves.pcx(multi)).rgb, rgb(multi))
        let lines = (0..<200).map { y in (0..<16).map { Color12((y * 16 + $0) % 4096) } }
        XCTAssertThrowsError(try OtherSaves.pcx(screen(320, 200, is640: false, palettes: lines)))
    }

    func testPPM() throws {
        let s = screen(320, 200, is640: false)
        let file = try OtherSaves.ppm(s)
        let head = Array("P6\n640 400\n255\n".utf8)
        XCTAssertEqual(Array(file[0..<head.count]), head)
        XCTAssertEqual(file.count, head.count + 640 * 400 * 3)
        let t = try UnixFormats.loadPNM(file)
        XCTAssertEqual(t.width, 640)
        let (r, g, b) = ColorMath.rgb8(s.colour(7, 3))
        let at = (6 * 640 + 14) * 3
        XCTAssertEqual(Array(t.rgb[at..<(at + 3)]), [r, g, b])
    }

    func testListedInSaveFormats() {
        let ids = FormatRegistry.saveFormats.map(\.id)
        for id in ["pc1", "pc2", "cpc0", "cpc1", "sc7", "sc8", "macpaint", "pcx", "ppm"] { XCTAssertTrue(ids.contains(id), id) }
    }
}
