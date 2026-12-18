import XCTest
@testable import SCCore

final class SaveTests: XCTestCase {
    private func picture() -> ScreenImage {
        var s = ScreenImage(width: 40, height: 12, is640: true)
        for i in 0..<s.pixels.count { s.pixels[i] = UInt8((i / 3 + i / 40) & 3) }
        return s
    }

    private func loaded(_ file: [UInt8], _ index: Int) throws -> ScreenImage {
        guard case .choice(_, let pick) = try IIgsFormats.loadIconFile(file),
              case .screen(let screen) = try pick(index) else { throw FormatError.notThisFormat("icon") }
        return screen
    }

    /// The icon loader adds a white margin of 8 pixels each side and 4 lines top and bottom.
    private func withoutMargin(_ s: ScreenImage) -> [UInt8] {
        var out: [UInt8] = []
        for y in 4..<(s.height - 4) { out += s.pixels[(y * s.width + 8)..<(y * s.width + s.width - 8)] }
        return out
    }

    func testIconFileRoundTrip() throws {
        var options = SaveOptions()
        options.iconName = "MY.PICTURE"
        options.iconFileType = 0xC0
        let file = try IconFormats.newIconFile(picture(), options: options)
        guard case .choice(let titles, _) = try IIgsFormats.loadIconFile(file) else { return XCTFail() }
        XCTAssertEqual(titles, ["MY.PICTURE (large)", "MY.PICTURE (small)"])
        XCTAssertEqual(withoutMargin(try loaded(file, 0)), picture().pixels)
        XCTAssertEqual(word(file, 26 + 82), 0xC0)

        // Adding a second icon keeps the first and ends the file properly.
        options.iconName = "SECOND"
        let two = try IconFormats.addIcon(to: file, picture(), options: options)
        guard case .choice(let more, _) = try IIgsFormats.loadIconFile(two) else { return XCTFail() }
        XCTAssertEqual(more.count, 4)
        XCTAssertEqual(more[2], "SECOND (large)")
        XCTAssertEqual(withoutMargin(try loaded(two, 2)), picture().pixels)
        XCTAssertEqual(Array(two.suffix(2)), [0, 0])
    }

    func testIconLimits() {
        let wide = ScreenImage(width: 320, height: 20, is640: true)
        XCTAssertThrowsError(try IconFormats.newIconFile(wide, options: SaveOptions()))
        let lowRes = ScreenImage(width: 40, height: 20, is640: false)
        XCTAssertThrowsError(try IconFormats.newIconFile(lowRes, options: SaveOptions()))
        XCTAssertNoThrow(try IconFormats.iconResource(lowRes, options: SaveOptions()))
    }

    func testWhiteCanBeTransparent() throws {
        var s = ScreenImage(width: 4, height: 1, is640: true)
        s.pixels = [3, 3, 0, 1]
        var options = SaveOptions()
        options.whiteIsTransparent = true
        let icon = IconFormats.icon(s, options: options)
        XCTAssertEqual(Array(icon[0..<8]), [0x00, 0x80, 1, 0, 1, 0, 2, 0])   // colour, 1 byte, 1 high, 2 wide
        XCTAssertEqual(icon[8], 0xF1)       // image: white, then black + red
        XCTAssertEqual(icon[9], 0x0F)       // mask: first pixel clear
    }

    func testResourceForkRoundTrip() throws {
        var fork = ResourceFork()
        fork.resources.append(.init(type: 0x8006, id: 1, attributes: 0x10, data: Array("\u{5}Hello".utf8)))
        fork.resources.append(.init(type: 0x8001, id: 1, attributes: 0, data: [1, 2, 3, 4]))
        fork.resources.append(.init(type: 0x8001, id: 2, attributes: 0, data: []))
        let bytes = fork.bytes()
        XCTAssertEqual(try ResourceFork(bytes).resources, fork.resources)
        XCTAssertEqual(fork.freeID(type: 0x8001), 3)
        XCTAssertEqual(fork.freeID(type: 0x8009), 1)
        // Header points at the map, the map points at itself, and data follows the map.
        XCTAssertEqual(long(bytes, 4), 140)
        XCTAssertEqual(long(bytes, 140 + 6), 140)
        XCTAssertEqual(long(bytes, 140 + 116 + 6), 140 + long(bytes, 8))
        XCTAssertThrowsError(try ResourceFork([UInt8](repeating: 7, count: 300)))
    }

    /// A picture already in Print Shop IIgs's eight colours (or in black and white) saves
    /// dot for dot and loads back the same.
    func testPrintShopRoundTrip() throws {
        var s = ScreenImage(width: 88, height: 52, is640: false)
        for i in 0..<s.pixels.count { s.pixels[i] = IIgsFormats.printShopColours[(i / 5 + i / 88) & 7] }
        let colour = AppleIISave.encode(s, .psgs)
        XCTAssertEqual(colour.count, 1716)
        XCTAssertEqual(try IIgsFormats.loadPrintShopGS(colour).pixels, s.pixels)

        for i in 0..<s.pixels.count { s.pixels[i] = (i / 3 + i / 88) & 1 == 0 ? 0 : 15 }
        let mono = AppleIISave.encode(s, .psbw)
        XCTAssertEqual(mono.count, 576)
        XCTAssertEqual(try IIgsFormats.loadPrintShop(mono).pixels, s.pixels)

        let suffixes = FormatRegistry.saveFormats.filter { $0.id.hasPrefix("ps") }.map(\.suffix)
        XCTAssertEqual(suffixes, ["#065800", "#F8C323", "#F8C324"])
    }

    /// A 640 mode picture already in the standard 640 colours saves as the desktop background
    /// pixel for pixel, inside an INIT whose lengths agree and whose message unpacks whole.
    func testDesktopBackgroundINIT() throws {
        var s = ScreenImage(width: 640, height: 200, is640: true)
        let std: [UInt16] = [0x000, 0xF00, 0x0F0, 0xFFF, 0x000, 0x00F, 0xFF0, 0xFFF]
        s.palettes = [std + std]
        s.scbs = [UInt8](repeating: 0x80, count: 200)
        for y in 0..<200 { for x in 0..<640 { s.pixels[y * 640 + x] = UInt8([8, 12, 0, 4][x & 3] + (x / 3 + y) % 4) } }
        let pixels = AppleIISave.encode(s, .desk)
        XCTAssertEqual(pixels.count, 32000)
        for (x, y) in [(0, 0), (1, 0), (2, 5), (3, 7), (639, 199), (320, 100)] {
            let v = Int(pixels[y * 160 + x / 4]) >> (6 - 2 * (x & 3)) & 3
            XCTAssertEqual(v, (x / 3 + y) % 4, "pixel \(x), \(y)")
        }
        let f = DesktopINIT.file(pixels)
        func l(_ o: Int) -> Int { (0..<4).reduce(0) { $0 | Int(f[o + $1]) << (8 * $1) } }
        XCTAssertEqual(l(0), f.count)
        XCTAssertEqual(l(0x38), l(8))
        XCTAssertEqual(f.count, 0x3C + l(0x38) + 1)
        XCTAssertEqual(f.last, 0)
        let start = DesktopINIT.template.count
        let n = Int(f[start - 2]) | Int(f[start - 1]) << 8
        XCTAssertEqual(start + n + 1, f.count)
        XCTAssertLessThanOrEqual(n, 0x7F00)
        XCTAssertEqual(PackBytes.unpack(Array(f[start..<(start + n)])), [UInt8](repeating: 0xDD, count: 6) + [1, 0] + pixels)
        XCTAssertEqual(FormatRegistry.saveFormats.first { $0.id == "deskbg" }?.suffix, "#B70000")
    }

    /// A picture in the eight colours, 440 x 364, saves as a full panel dot for dot and
    /// loads back in those colours; all white paper keeps one (empty) black plane.
    func testPrintShopPanelRoundTrip() throws {
        var s = ScreenImage(width: 440, height: 364, is640: false)
        for i in 0..<s.pixels.count { s.pixels[i] = IIgsFormats.printShopColours[(i / 7 + i / 440 / 9) & 7] }
        let file = AppleIISave.encode(s, .pspanel)
        XCTAssertEqual(file[0], 0xFE)
        let t = try IIgsFormats.loadPrintShopPanel(file)
        for (x, y) in [(0, 0), (5, 0), (13, 2), (439, 363), (200, 100)] {
            let c = ColorMath.rgb8(ScreenImage.standard320[Int(s.pixels[y * 440 + x])])
            let p = t.pixel(x, y)
            XCTAssertEqual([p.r, p.g, p.b], [c.0, c.1, c.2], "dot \(x), \(y)")
        }
        let white = AppleIISave.encode(ScreenImage(width: 440, height: 364, is640: false, palettes: [[UInt16](repeating: 0xFFF, count: 16)]), .pspanel)
        XCTAssertEqual(white[0], 0x80)
        XCTAssertEqual(white, [0x80, 0x80, 0x34, 0x4E, 0])   // (its 20020 zeros: one $80 run)
    }

    /// Keeping its proportions, a full 320 x 200 screen takes 83 of the 88 dots across
    /// (dots 2 to 84); the rest is white paper, with no ink.
    func testPrintShopKeepsProportionsOnWhitePaper() {
        let black = ScreenImage(width: 320, height: 200, is640: false)
        let mono = AppleIISave.encode(black, .psbw, fit: true)
        let colour = AppleIISave.encode(black, .psgs, fit: true)
        for y in [0, 25, 51] {
            XCTAssertEqual(Array(mono[(y * 11)..<(y * 11 + 11)]), [0x3F] + [UInt8](repeating: 0xFF, count: 9) + [0xF8])
            for plane in 0..<3 { XCTAssertEqual(Array(colour[(plane * 572 + y * 11)..<(plane * 572 + y * 11 + 11)]),
                                                Array(mono[(y * 11)..<(y * 11 + 11)])) }
        }
        XCTAssertEqual(Array(mono[572...]), [0, 0, 0, 0])
    }

    func testHexDump() {
        var s = ScreenImage(width: 8, height: 2, is640: false)
        s.pixels = [1, 2, 3, 4, 5, 6, 7, 8, 0, 0, 0, 0, 15, 15, 15, 15]
        XCTAssertEqual(HexFormat.dump(s, options: SaveOptions()), " dc h'12 34 56 78'\n dc h'00 00 FF FF'\n")
        var c = SaveOptions()
        c.hexBefore = "  0x"; c.hexBetween = ", 0x"; c.hexAfter = ","
        XCTAssertEqual(HexFormat.dump(s, options: c).split(separator: "\n")[0], "  0x12, 0x34, 0x56, 0x78,")
    }
}
