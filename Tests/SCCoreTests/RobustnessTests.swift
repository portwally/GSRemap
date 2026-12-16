import XCTest
@testable import SCCore

/// Damaged files are refused (or read as far as they go) instead of crashing or hanging, and
/// the fixes from the code review stay fixed.
final class RobustnessTests: XCTestCase {
    func le16(_ v: Int) -> [UInt8] { [UInt8(v & 255), UInt8(v >> 8 & 255)] }
    func be16(_ v: Int) -> [UInt8] { [UInt8(v >> 8 & 255), UInt8(v & 255)] }
    func be32(_ v: Int) -> [UInt8] { be16(v >> 16) + be16(v & 0xFFFF) }

    func testLZWStopsAtBadCodes() {
        // 9-bit codes $102, 0, $102: the first names a string that doesn't exist yet.
        XCTAssertEqual(LZW.decode([0x02, 0x01] + [UInt8](repeating: 0, count: 40), limit: 32768), [])
        XCTAssertThrowsError(try IIgsFormats.loadDreamGrafix([0x02, 0x01] + [UInt8](repeating: 0, count: 40)))
        // A good stream still decodes: "A", "B", then code $102 ("AB").
        var bits = 0, n = 0, out: [UInt8] = []
        for code in [0x41, 0x42, 0x102, 0x101] { bits |= code << n; n += 9 }
        while n > 0 { out.append(UInt8(bits & 255)); bits >>= 8; n -= 8 }
        XCTAssertEqual(LZW.decode(out, limit: 100), Array("ABAB".utf8))
    }

    func testDamagedHeadersAreRefused() {
        // PCX: line bytes too short for the width; 63 planes.
        var pcx = [UInt8](repeating: 0, count: 178)
        pcx[0] = 10; pcx[1] = 5; pcx[2] = 1; pcx[3] = 8
        pcx.replaceSubrange(8..<10, with: le16(999)); pcx[65] = 1; pcx.replaceSubrange(66..<68, with: le16(1))
        XCTAssertThrowsError(try PCFormats.loadPCX(pcx))
        pcx[3] = 1; pcx[65] = 63; pcx.replaceSubrange(66..<68, with: le16(200))
        XCTAssertThrowsError(try PCFormats.loadPCX(pcx))
        // PNM: endless digits, a huge sample, a huge size.
        XCTAssertThrowsError(try UnixFormats.loadPNM(Array("P1 99999999999999999999 1\n0\n".utf8)))
        XCTAssertNoThrow(try UnixFormats.loadPNM(Array("P2 1 1 255 90000000000000000\n".utf8)))
        XCTAssertThrowsError(try UnixFormats.loadPNM(Array("P5 60000 60000 255\n".utf8)))
        // TGA: a colour map of 8-bit entries for a colour-mapped picture.
        var tga = [UInt8](repeating: 0, count: 22)
        tga[1] = 1; tga[2] = 1; tga.replaceSubrange(5..<7, with: le16(4)); tga[7] = 8
        tga.replaceSubrange(12..<16, with: le16(1) + le16(1)); tga[16] = 8
        XCTAssertThrowsError(try TGAFormat.load(tga))
        // Apple Preferred: a MAIN block claiming $4000 colour tables.
        let body = le16(0) + le16(320) + le16(0x4000)
        let block = le16(4 + 1 + 4 + body.count) + le16(0) + [4] + Array("MAIN".utf8) + body
        XCTAssertThrowsError(try SHRFormats.loadApplePreferred(block + [0, 0, 0, 0]))
    }

    func testTruncatedFilesLoadWithoutCrashing() throws {
        // Tiny: a control count far past the end of the file.
        var tiny = [UInt8](repeating: 0, count: 40)
        tiny.replaceSubrange(33..<35, with: be16(5000))
        XCTAssertNoThrow(try AtariFormats.loadTiny(tiny))
        // IFF: HAM marked on a 20-plane picture.
        func chunk(_ id: String, _ b: [UInt8]) -> [UInt8] { Array(id.utf8) + be32(b.count) + b + (b.count & 1 != 0 ? [0] : []) }
        let bmhd = be16(16) + be16(1) + be16(0) + be16(0) + [20, 0, 0, 0] + be16(0) + [1, 1] + be16(16) + be16(1)
        let form = Array("ILBM".utf8) + chunk("BMHD", bmhd) + chunk("CAMG", be32(0x800)) + chunk("BODY", [UInt8](repeating: 0xFF, count: 40))
        XCTAssertNoThrow(try AmigaFormats.loadIFF(Array("FORM".utf8) + be32(form.count) + form))
        // PICT: a PackBitsRect cut off in its pixel map.
        var pict = [UInt8](repeating: 0, count: 512) + be16(0) + be16(0) + be16(0) + be16(10) + be16(10)
        pict += [0x11, 0x01, 0x98] + be16(0x8008) + be16(0) + be16(0) + be16(10) + be16(10)
        XCTAssertThrowsError(try PICTFormat.load(pict))
    }

    func testShort640PictureKeepsItsModeAsC1() throws {
        var s = ScreenImage(width: 640, height: 80, is640: true)
        for i in 0..<s.pixels.count { s.pixels[i] = UInt8(i % 4) }
        let back = try SHRFormats.loadScreen(try SHRFormats.saveScreen(s))
        XCTAssertTrue(back.is640)
        XCTAssertEqual(Array(back.pixels[0..<(640 * 80)]), s.pixels)
    }

    func testPicturesTheFormatCannotHoldAreRefused() {
        let lines = (0..<200).map { y in [Color12](repeating: Color12(y), count: 16) }
        let many = ScreenImage(width: 320, height: 200, is640: false, palettes: lines)
        XCTAssertThrowsError(try SHRFormats.saveScreen(many))
        XCTAssertThrowsError(try SHRFormats.savePacked(many))
        XCTAssertThrowsError(try SHRFormats.savePaintWorks(many))
        XCTAssertNoThrow(try SHRFormats.loadApplePreferred(SHRFormats.saveApplePreferred(many)))
        // PaintWorks keeps the palette the picture uses, not the first.
        var one = ScreenImage(width: 320, height: 2, is640: false, palettes: [ScreenImage.standard320, [Color12](repeating: 0xF00, count: 16)])
        one.scbs = [1, 1]
        XCTAssertEqual(try SHRFormats.loadPaintWorks(try SHRFormats.savePaintWorks(one)).colour(0, 0), 0xF00)
    }

    func testEmptyPictureRemapsToBlack() {
        let screen = Remapper.remap(TrueColorImage(width: 0, height: 10), options: RemapOptions(outputWidth: 4, outputHeight: 2))
        XCTAssertEqual(screen.width, 4)
    }
}
