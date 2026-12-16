import XCTest
@testable import SCCore

/// The "3200 color" ($C1/$0002) and DreamGrafix ($C0/$8005) saves, and the LZW encoder.
final class IIgsSaveTests: XCTestCase {
    /// Bytes that are partly random and partly repeating, as pictures are.
    func sample(_ n: Int, seed: UInt64) -> [UInt8] {
        var x = seed
        return (0..<n).map { i in
            x = x &* 6364136223846793005 &+ 1442695040888963407
            return (i / 97) % 3 == 0 ? UInt8(truncatingIfNeeded: x >> 33) : UInt8((i / 5) & 0x0F)
        }
    }

    /// A "3200 color" file: sample bytes, the colours 12 bits as the IIgs's.
    func file3200(seed: UInt64) -> [UInt8] {
        var d = sample(38400, seed: seed)
        for i in stride(from: 32001, to: 38400, by: 2) { d[i] &= 0x0F }
        return d
    }

    /// A 320 mode screen with a palette for each 16-colour group of lines (up to 16).
    func screen(_ w: Int, _ h: Int, palettes n: Int) -> ScreenImage {
        let tables = (0..<n).map { p in (0..<16).map { Color12(($0 * 0x111 + p * 0x013) & 0xFFF) } }
        var s = ScreenImage(width: w, height: h, is640: false, palettes: tables)
        for y in 0..<h { s.scbs[y] = UInt8(y * n / 200) }
        for i in 0..<s.pixels.count { s.pixels[i] = UInt8((i * 7 + i / w * 3) % 16) }
        return s
    }

    func testLZWRoundTrip() {
        // Long enough to fill all 4096 codes, and so clear the table, several times.
        for data in [[], [7], sample(100, seed: 1), sample(60000, seed: 2), [UInt8](repeating: 0, count: 40000)] {
            XCTAssertEqual(LZW.decode(LZW.encode(data), limit: data.count + 10), data)
        }
        // The first code is a clear code, 9 bits.
        XCTAssertEqual(LZW.encode([1, 2]).first, 0x00)
    }

    func test3200() throws {
        let file = file3200(seed: 3)
        XCTAssertEqual(try SHRFormats.save3200(try SHRFormats.load3200(file)), file)
        // A screen with palettes: each line its own, reversed; a smaller one on black.
        let s = screen(300, 150, palettes: 4)
        let out = try SHRFormats.save3200(s)
        XCTAssertEqual(out.count, 38400)
        let back = try SHRFormats.load3200(out)
        for y in [0, 80, 149] { for x in [0, 150, 299] { XCTAssertEqual(back.colour(x, y), s.colour(x, y)) } }
        XCTAssertEqual(back.colour(310, 10), 0)
        XCTAssertEqual(back.colour(10, 170), 0)
        XCTAssertThrowsError(try SHRFormats.save3200(ScreenImage(width: 640, height: 200, is640: true)))
        XCTAssertThrowsError(try SHRFormats.save3200(screen(320, 201, palettes: 1)))
    }

    func testDreamGrafix256() throws {
        let s = screen(320, 200, palettes: 16)
        let file = try IIgsFormats.saveDreamGrafix(s)
        XCTAssertEqual(Array(file.suffix(17)), [0, 0, 200, 0, 0x40, 1, 10] + Array("DreamWorld".utf8))
        let raw = LZW.decode(Array(file.dropLast(17)), limit: 40000)
        XCTAssertEqual(raw.count, 33280)
        XCTAssertEqual(Array(raw.prefix(32768)), try SHRFormats.saveScreen(s))
        XCTAssertEqual(Array(raw.suffix(512)), [UInt8](repeating: 0, count: 512))
        let back = try IIgsFormats.loadDreamGrafix(file)
        XCTAssertEqual(back.pixels, s.pixels)
        XCTAssertEqual(back.scbs, s.scbs)
        // Palettes no line uses stay 0.
        let one = try IIgsFormats.saveDreamGrafix(screen(320, 100, palettes: 1))
        let r1 = LZW.decode(Array(one.dropLast(17)), limit: 40000)
        XCTAssertNotEqual(Array(r1[32256..<32288]), [UInt8](repeating: 0, count: 32))
        XCTAssertEqual(Array(r1[32288..<32768]), [UInt8](repeating: 0, count: 480))
        XCTAssertThrowsError(try IIgsFormats.saveDreamGrafix(ScreenImage(width: 640, height: 200, is640: true)))
    }

    func testDreamGrafix3200() throws {
        let s = try SHRFormats.load3200(file3200(seed: 4))
        let file = try IIgsFormats.saveDreamGrafix(s)
        XCTAssertEqual(Array(file.suffix(17)), [1, 0, 200, 0, 0x40, 1, 10] + Array("DreamWorld".utf8))
        let raw = LZW.decode(Array(file.dropLast(17)), limit: 40000)
        XCTAssertEqual(raw.count, 38912)
        XCTAssertEqual(Array(raw.prefix(38400)), try SHRFormats.save3200(s))
        let back = try IIgsFormats.loadDreamGrafix3200(file)
        XCTAssertEqual(back.palettes, s.palettes)
        XCTAssertEqual(back.pixels, s.pixels)
    }

    func testListedInSaveFormats() {
        let ids = FormatRegistry.saveFormats.map(\.id)
        XCTAssertTrue(ids.contains("3200"))
        XCTAssertTrue(ids.contains("dg"))
    }
}
