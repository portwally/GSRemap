import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Save formats for other computers (Amiga, Atari ST, Amstrad CPC, MSX2, Macintosh, PC, Unix)
/// and the Mac icon. A IIgs screen fits most of them as it is: the Amiga and PCX take it
/// exactly, the Atari ST takes 320 and 640 mode with one palette (rounding to the ST's 8
/// levels a channel unless it is an STE), the CPC the same at half the width, and the
/// MSX2's screens any one palette (Screen 8 any picture), stretched over the MSX2 screen.
public enum OtherSaves {
    /// The palette entry (0-15) a pixel shows: in 640 mode it depends on the column.
    @inline(__always) static func entry(_ s: ScreenImage, _ x: Int, _ y: Int) -> Int {
        let v = Int(s.pixels[y * s.width + x])
        return s.scbs[y] & 0x80 != 0 ? ScreenImage.offset640(column: x) + (v & 3) : v & 15
    }

    /// The one palette every line of the screen uses, if there is one.
    static func onePalette(_ s: ScreenImage) -> [Color12]? {
        guard s.height > 0 else { return s.palettes.first }
        let first = s.paletteIndex(line: 0)
        for y in 1..<max(1, s.height) where s.palettes[s.paletteIndex(line: y)] != s.palettes[first] { return nil }
        return s.palettes[first]
    }

    // MARK: Amiga IFF

    /// PackBits (ByteRun1): runs of 3 or more as -(n - 1) and the byte, the rest as n - 1
    /// and up to 128 bytes.
    static func packBits(_ d: ArraySlice<UInt8>) -> [UInt8] {
        let d = Array(d)
        var out: [UInt8] = [], literal: [UInt8] = []
        func flush() {
            var i = 0
            while i < literal.count {
                let n = min(128, literal.count - i)
                out.append(UInt8(n - 1)); out += literal[i..<(i + n)]; i += n
            }
            literal.removeAll()
        }
        var i = 0
        while i < d.count {
            var run = 1
            while i + run < d.count && d[i + run] == d[i] && run < 128 { run += 1 }
            if run >= 3 {
                flush()
                out.append(UInt8(bitPattern: Int8(1 - run))); out.append(d[i])
            } else {
                literal += d[i..<(i + run)]
            }
            i += run
        }
        flush()
        return out
    }

    /// An IFF ILBM picture with the screen's colours exactly. A screen with one palette keeps
    /// it as it is (16 colours, 4 bit planes, in the same order); several palettes become
    /// one colour map of the colours used (up to 256, 8 planes), and more than 256 colours
    /// a 24-bit picture. 640 mode is marked as Amiga high resolution. Each line is packed
    /// with ByteRun1.
    public static func amigaIFF(_ s: ScreenImage) -> [UInt8] {
        let w = s.width, h = s.height
        var cmap: [Color12] = []
        var index = [Int](repeating: 0, count: w * h)
        var planes: Int
        if let pal = onePalette(s) {
            cmap = pal
            for y in 0..<h { for x in 0..<w { index[y * w + x] = entry(s, x, y) } }
            planes = 4
        } else {
            var seen: [Color12: Int] = [:]
            for y in 0..<h {
                for x in 0..<w {
                    let c = s.colour(x, y) & 0xFFF
                    if let n = seen[c] { index[y * w + x] = n; continue }
                    seen[c] = cmap.count; index[y * w + x] = cmap.count; cmap.append(c)
                }
            }
            if cmap.count <= 256 {
                planes = 1
                while 1 << planes < cmap.count { planes += 1 }
                cmap += [Color12](repeating: 0, count: (1 << planes) - cmap.count)
            } else {
                planes = 24
                for y in 0..<h { for x in 0..<w { index[y * w + x] = Self.rgb24(s.colour(x, y)) } }
                cmap = []
            }
        }
        var bmhd: [UInt8] = []
        func be16(_ v: Int, _ to: inout [UInt8]) { to += [UInt8(v >> 8 & 255), UInt8(v & 255)] }
        func be32(_ v: Int, _ to: inout [UInt8]) { be16(v >> 16, &to); be16(v & 0xFFFF, &to) }
        be16(w, &bmhd); be16(h, &bmhd); be16(0, &bmhd); be16(0, &bmhd)
        bmhd += [UInt8(planes), 0, 1, 0]                // planes, no mask, ByteRun1, pad
        be16(0, &bmhd)                                  // transparent colour
        bmhd += s.is640 ? [5, 12] : [5, 6]              // pixel shape: 320 mode pixels are 5 : 6
        be16(max(w, s.is640 ? 640 : 320), &bmhd); be16(max(h, 200), &bmhd)
        let cmapBytes = cmap.flatMap { c -> [UInt8] in let (r, g, b) = ColorMath.rgb8(c); return [r, g, b] }
        var camg: [UInt8] = []
        be32(s.is640 ? 0x8000 : 0, &camg)
        let rowBytes = (w + 15) / 16 * 2
        var body: [UInt8] = []
        var plane = [UInt8](repeating: 0, count: rowBytes)
        for y in 0..<h {
            for p in 0..<planes {
                for i in 0..<rowBytes { plane[i] = 0 }
                for x in 0..<w where index[y * w + x] >> p & 1 != 0 { plane[x >> 3] |= 0x80 >> UInt8(x & 7) }
                body += packBits(plane[...])
            }
        }
        func chunk(_ id: String, _ data: [UInt8]) -> [UInt8] {
            var c = Array(id.utf8)
            be32(data.count, &c)
            return c + data + (data.count & 1 != 0 ? [0] : [])
        }
        var form = Array("ILBM".utf8) + chunk("BMHD", bmhd)
        if !cmapBytes.isEmpty { form += chunk("CMAP", cmapBytes) }
        form += chunk("CAMG", camg) + chunk("BODY", body)
        var out = Array("FORM".utf8)
        be32(form.count, &out)
        return out + form
    }

    /// A colour as the 24 bit planes' value: red in bits 0-7, green 8-15, blue 16-23.
    static func rgb24(_ c: Color12) -> Int {
        let (r, g, b) = ColorMath.rgb8(c)
        return Int(r) | Int(g) << 8 | Int(b) << 16
    }

    // MARK: Atari ST

    /// A IIgs colour as an ST palette word in the STE's form: each channel's top three bits
    /// where a plain ST reads them, its lowest bit in bit 3 for an STE.
    static func stWord(_ c: Color12) -> Int {
        func ch(_ n: Int) -> Int { n >> 1 | (n & 1) << 3 }
        return ch(Int(c >> 8) & 15) << 8 | ch(Int(c >> 4) & 15) << 4 | ch(Int(c) & 15)
    }

    /// The ST's screen memory (32000 bytes) and palette for low (320 x 200, 16 colours) or
    /// medium resolution (640 x 200, 4 colours), from a screen in 320 or 640 mode with one
    /// palette. A smaller picture sits at the top left, the rest colour 0.
    static func stScreen(_ s: ScreenImage, medium: Bool, format: String) throws -> (resolution: Int, palette: [Int], memory: [UInt8]) {
        let mode640 = s.scbs.allSatisfy { $0 & 0x80 != 0 }, mode320 = s.scbs.allSatisfy { $0 & 0x80 == 0 }
        let maxW = medium ? 640 : 320
        let pal = onePalette(s)
        if medium {
            guard mode640, let pal, pal[0..<4] == pal[4..<8], pal[0..<4] == pal[8..<12], pal[0..<4] == pal[12..<16] else {
                throw FormatError.unsupported("\(format) is 640 x 200 in 4 colors: the picture must be a 640 mode screen (not 640 dither mode) with one palette. Remap it to 640 mode first.")
            }
        } else {
            guard mode320, pal != nil else {
                throw FormatError.unsupported("\(format) is 320 x 200 in 16 colors: the picture must be a 320 mode screen with one palette. Remap it to 320 mode first.")
            }
        }
        guard s.width <= maxW, s.height <= 200 else {
            throw FormatError.unsupported("This picture is \(s.width) x \(s.height). \(format) can't be larger than \(maxW) x 200.")
        }
        var memory = [UInt8](repeating: 0, count: 32000)
        let planes = medium ? 2 : 4
        for y in 0..<s.height {
            for x in 0..<s.width {
                let v = Int(s.pixels[y * s.width + x]) & (medium ? 3 : 15)
                let at = y * 160 + (x >> 4) * planes * 2 + (x & 15 < 8 ? 0 : 1)
                let bit = UInt8(0x80) >> UInt8(x & 7)
                for p in 0..<planes where v >> p & 1 != 0 { memory[at + p * 2] |= bit }
            }
        }
        return (medium ? 1 : 0, pal!.map(stWord), memory)
    }

    /// Degas .PI1 (low resolution) or .PI2 (medium): resolution word, 16 palette words and the
    /// screen memory, 32034 bytes.
    public static func degas(_ s: ScreenImage, medium: Bool) throws -> [UInt8] {
        let st = try stScreen(s, medium: medium, format: medium ? "Degas medium resolution" : "Degas low resolution")
        var out: [UInt8] = [0, UInt8(st.resolution)]
        for c in st.palette { out += [UInt8(c >> 8), UInt8(c & 255)] }
        return out + st.memory
    }

    /// Neochrome .NEO: a 128-byte header (flag, resolution, 16 palette words, file name, colour
    /// animation, offsets and size), then the screen memory, 32128 bytes. 320 mode saves low
    /// resolution, 640 mode medium.
    public static func neochrome(_ s: ScreenImage) throws -> [UInt8] {
        let medium = s.scbs.first.map { $0 & 0x80 != 0 } ?? s.is640
        let st = try stScreen(s, medium: medium, format: medium ? "Neochrome medium resolution" : "Neochrome")
        var out: [UInt8] = [0, 0, 0, UInt8(st.resolution)]
        for c in st.palette { out += [UInt8(c >> 8), UInt8(c & 255)] }
        out += Array("        .   ".utf8)                 // file name
        out += [0, 0, 0, 0, 0, 0]                          // colour animation: limits, speed, steps
        out += [0, 0, 0, 0, 0x01, 0x40, 0x00, 0xC8]       // x and y offset, 320 x 200
        out += [UInt8](repeating: 0, count: 128 - out.count)
        return out + st.memory
    }

    /// Degas Elite .PC1 (low resolution) or .PC2 (medium): resolution word with bit 15 set,
    /// 16 palette words, the screen packed with PackBits a line at a time, each bit plane of
    /// the line on its own (40 or 80 bytes), then the colour animation (left and right
    /// limits 0, direction 1: off, delay 0).
    public static func degasElite(_ s: ScreenImage, medium: Bool) throws -> [UInt8] {
        let st = try stScreen(s, medium: medium, format: medium ? "Degas Elite medium resolution" : "Degas Elite low resolution")
        var out: [UInt8] = [0x80, UInt8(st.resolution)]
        for c in st.palette { out += [UInt8(c >> 8), UInt8(c & 255)] }
        let planes = medium ? 2 : 4, groups = 160 / (planes * 2)
        var plane = [UInt8](repeating: 0, count: groups * 2)
        for y in 0..<200 {
            for p in 0..<planes {
                for g in 0..<groups {
                    plane[g * 2] = st.memory[y * 160 + g * planes * 2 + p * 2]
                    plane[g * 2 + 1] = st.memory[y * 160 + g * planes * 2 + p * 2 + 1]
                }
                out += packBits(plane[...])
            }
        }
        out += [UInt8](repeating: 0, count: 16)                     // left and right limits
        for _ in 0..<4 { out += [0, 1] }                             // direction: off
        return out + [UInt8](repeating: 0, count: 8)                // delay
    }

    // MARK: Amstrad CPC

    /// A IIgs colour as the closest of the CPC's 27 colours: its hardware number (0-31,
    /// the first with that colour), each channel rounded to off, half or full.
    static func cpcInk(_ c: Color12) -> Int {
        func level(_ n: Int) -> Int { n < 4 ? 0 : n < 12 ? 8 : 15 }
        let want = Color12(level(Int(c >> 8) & 15) << 8 | level(Int(c >> 4) & 15) << 4 | level(Int(c) & 15))
        return CPCFormats.hardware.firstIndex(of: want)!
    }

    /// An Amstrad CPC screen and its palette. Mode 0 (160 x 200, 16 colours) from a 320 mode
    /// screen with one palette, each CPC pixel taking the left one of a pair of IIgs pixels;
    /// mode 1 (320 x 200, 4 colours) from a 640 mode screen with one palette whose four
    /// colours are the same in every column, again the left one of each pair. The colours
    /// become the closest CPC colours.
    /// - scr: a 128-byte AMSDOS header (name, type 2: binary, loaded at $C000, 16384 bytes,
    ///   its checksum) and the 16K of screen memory (line y at (y & 7) * 2048 + (y >> 3) * 80).
    /// - pal: OCP Art Studio's .PAL (239 bytes): the mode, no animation, 16 inks of 12
    ///   bytes ($40 + hardware number), the border (black), 32 zeros.
    public static func cpcScreen(_ s: ScreenImage, mode: Int, name: String) throws -> (scr: [UInt8], pal: [UInt8]) {
        let pal = onePalette(s)
        if mode == 0 {
            guard s.scbs.allSatisfy({ $0 & 0x80 == 0 }), pal != nil else {
                throw FormatError.unsupported("CPC mode 0 is 160 x 200 in 16 colors: the picture must be a 320 mode screen with one palette. Remap it to 320 mode first.")
            }
            guard s.width <= 320, s.height <= 200 else {
                throw FormatError.unsupported("This picture is \(s.width) x \(s.height). For CPC mode 0 it can't be larger than 320 x 200.")
            }
        } else {
            guard s.scbs.allSatisfy({ $0 & 0x80 != 0 }), let pal, pal[0..<4] == pal[4..<8], pal[0..<4] == pal[8..<12], pal[0..<4] == pal[12..<16] else {
                throw FormatError.unsupported("CPC mode 1 is 320 x 200 in 4 colors: the picture must be a 640 mode screen (not 640 dither mode) with one palette. Remap it to 640 mode first.")
            }
            guard s.width <= 640, s.height <= 200 else {
                throw FormatError.unsupported("This picture is \(s.width) x \(s.height). For CPC mode 1 it can't be larger than 640 x 200.")
            }
        }
        var memory = [UInt8](repeating: 0, count: 16384)
        for y in 0..<s.height {
            let line = (y & 7) * 2048 + (y >> 3) * 80
            for x in stride(from: 0, to: s.width, by: 2) {
                let v = Int(s.pixels[y * s.width + x])
                let cx = x / 2
                if mode == 0 {
                    let i = v & 15
                    let bits = (i & 1) << 7 | (i >> 1 & 1) << 3 | (i >> 2 & 1) << 5 | (i >> 3 & 1) << 1
                    memory[line + cx / 2] |= UInt8(cx & 1 == 0 ? bits : bits >> 1)
                } else {
                    let i = v & 3, k = cx & 3
                    memory[line + cx / 4] |= UInt8((i & 1) << (7 - k) | (i >> 1) << (3 - k))
                }
            }
        }
        let inks = (0..<16).map { cpcInk(pal![mode == 0 ? $0 : $0 & 3]) }
        var header = [UInt8](repeating: 0, count: 128)
        // The file's name up to its first dot, in capitals, 8 letters at most.
        let letters = Array(name.uppercased().utf8.prefix { $0 != 0x2E }.prefix(8))
        for i in 0..<8 { header[1 + i] = i < letters.count ? letters[i] : 0x20 }
        header[9] = 0x53; header[10] = 0x43; header[11] = 0x52          // SCR
        header[18] = 2
        header[21] = 0x00; header[22] = 0xC0                             // load address
        header[24] = 0x00; header[25] = 0x40                             // length
        header[26] = 0x00; header[27] = 0xC0                             // entry address
        header[64] = 0x00; header[65] = 0x40; header[66] = 0x00          // length (24 bits)
        let sum = header[0..<67].reduce(0) { $0 + Int($1) }
        header[67] = UInt8(sum & 255); header[68] = UInt8(sum >> 8 & 255)
        var palFile: [UInt8] = [UInt8(mode), 0, 0]
        for ink in inks { palFile += [UInt8](repeating: UInt8(0x40 + ink), count: 12) }
        palFile += [UInt8](repeating: 0x54, count: 12)                   // the border: black
        palFile += [UInt8](repeating: 0, count: 32)
        return (header + memory, palFile)
    }

    /// The .PAL file's name for a CPC screen's: NAME.SCR gives NAME.PAL, any other name
    /// has .PAL added.
    public static func cpcPalName(_ name: String) -> String {
        let upper = name.uppercased()
        if upper.hasSuffix(".SCR") { return String(name.dropLast(4)) + (name.hasSuffix(".scr") ? ".pal" : ".PAL") }
        return name + ".PAL"
    }

    // MARK: MSX2

    /// MSX2 Screen 5 or 7 as BASIC's BSAVE writes it (.SC5, .SC7): $FE, start 0, the end,
    /// run 0, then video memory: 256 (Screen 5) or 512 (Screen 7) x 212 pixels, 4 bits each
    /// (the left one in the high nibble), and the 16 colours (0RRR0BBB, 00000GGG) at $7680
    /// or $FA80. The screen's one palette (any mode) becomes the MSX2's, each channel
    /// rounded to its 8 levels; the IIgs screen (320 or 640 x 200, the picture at its top
    /// left) is stretched over the whole MSX2 screen, each MSX2 pixel taking the IIgs pixel
    /// under its top left corner.
    static func msxNibbles(_ s: ScreenImage, width: Int, paletteAt: Int, screen: String) throws -> [UInt8] {
        guard let pal = onePalette(s) else {
            throw FormatError.unsupported("\(screen) has one palette of 16 colors, and this picture uses several. Remap it with one palette first.")
        }
        let frameW = s.is640 ? 640 : 320
        guard s.width <= frameW, s.height <= 200 else {
            throw FormatError.unsupported("This picture is \(s.width) x \(s.height). For \(screen) it can't be larger than the IIgs screen, \(frameW) x 200.")
        }
        let end = paletteAt + 32
        var memory = [UInt8](repeating: 0, count: end)
        let per = width / 2
        for y in 0..<212 {
            let sy = y * 200 / 212
            for x in 0..<width {
                let sx = x * frameW / width
                let v = sx < s.width && sy < s.height ? entry(s, sx, sy) : 0
                memory[y * per + x / 2] |= UInt8(x & 1 == 0 ? v << 4 : v)
            }
        }
        for (i, c) in pal.prefix(16).enumerated() {
            memory[paletteAt + 2 * i] = msxThree(Int(c >> 8) & 15) << 4 | msxThree(Int(c) & 15)
            memory[paletteAt + 1 + 2 * i] = msxThree(Int(c >> 4) & 15)
        }
        return [0xFE, 0, 0, UInt8((end - 1) & 255), UInt8((end - 1) >> 8), 0, 0] + memory
    }

    /// 0-15 to the MSX2's 0-7, rounded.
    static func msxThree(_ n: Int) -> UInt8 { UInt8((n * 14 + 15) / 30) }

    public static func msxScreen5(_ s: ScreenImage) throws -> [UInt8] {
        try msxNibbles(s, width: 256, paletteAt: 0x7680, screen: "Screen 5")
    }

    public static func msxScreen7(_ s: ScreenImage) throws -> [UInt8] {
        try msxNibbles(s, width: 512, paletteAt: 0xFA80, screen: "Screen 7")
    }

    /// MSX2 Screen 8 (.SC8): BSAVE header (end $D3FF), then 256 x 212 pixels, a byte each:
    /// green (3 bits), red (3 bits), blue (2 bits). Any picture: stretched over the MSX2
    /// screen as for Screen 5, each pixel the colour it shows, rounded.
    public static func msxScreen8(_ s: ScreenImage) throws -> [UInt8] {
        let frameW = s.is640 ? 640 : 320
        guard s.width <= frameW, s.height <= 200 else {
            throw FormatError.unsupported("This picture is \(s.width) x \(s.height). For Screen 8 it can't be larger than the IIgs screen, \(frameW) x 200.")
        }
        var memory = [UInt8](repeating: 0, count: 256 * 212)
        for y in 0..<212 {
            let sy = y * 200 / 212
            for x in 0..<256 {
                let sx = x * frameW / 256
                guard sx < s.width && sy < s.height else { continue }
                let c = s.colour(sx, sy)
                let b = (Int(c) & 15) * 6 + 15
                memory[y * 256 + x] = msxThree(Int(c >> 4) & 15) << 5 | msxThree(Int(c >> 8) & 15) << 2 | UInt8(b / 30)
            }
        }
        return [0xFE, 0, 0, 0xFF, 0xD3, 0, 0] + memory
    }

    // MARK: MacPaint

    /// The 4 x 4 ordered dither's thresholds (0-15).
    static let bayer4: [Int] = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5]

    /// MacPaint: a 512-byte header (zeros: version 0, white patterns), then 720 lines of
    /// 576 dots, 72 bytes each, packed with PackBits. The picture as it looks (320 mode
    /// pixels twice as wide, every line twice) is fitted into the 576 x 720 page keeping its
    /// proportions, at the top left, each dot taking the pixel under it; a dot is black where
    /// the colour's brightness (5 red + 9 green + 2 blue, 0-240) is below the 4 x 4 ordered
    /// dither's threshold (15 t + 8). The rest of the page is white.
    public static func macPaint(_ s: ScreenImage) throws -> [UInt8] {
        guard s.width > 0, s.height > 0 else { throw FormatError.unsupported("There is no picture to save.") }
        let dw = s.width * (s.is640 ? 1 : 2), dh = s.height * 2
        let ow: Int, oh: Int
        if dw * 720 >= dh * 576 { ow = 576; oh = max(1, dh * 576 / dw) } else { oh = 720; ow = max(1, dw * 720 / dh) }
        var out = [UInt8](repeating: 0, count: 512)
        var row = [UInt8](repeating: 0, count: 72)
        for y in 0..<720 {
            for i in 0..<72 { row[i] = 0 }
            if y < oh {
                let sy = y * s.height / oh
                for x in 0..<ow {
                    let c = s.colour(x * s.width / ow, sy)
                    let bright = (Int(c >> 8) & 15) * 5 + (Int(c >> 4) & 15) * 9 + (Int(c) & 15) * 2
                    if bright < bayer4[(y & 3) * 4 + (x & 3)] * 15 + 8 { row[x >> 3] |= 0x80 >> UInt8(x & 7) }
                }
            }
            out += packBits(row[...])
        }
        return out
    }

    // MARK: PC Paintbrush, Portable Pixmap

    /// PC Paintbrush (.PCX), version 5: 8 bits a pixel, one plane, run-length coded a line at a
    /// time, the 256-colour palette at the end ($0C, then red, green, blue). A screen with one
    /// palette keeps its 16 colours in their order; several palettes become a palette of the
    /// colours used, up to 256. The IIgs pixels as they are (320 or 640 x 200).
    public static func pcx(_ s: ScreenImage) throws -> [UInt8] {
        let w = s.width, h = s.height
        guard w > 0, h > 0 else { throw FormatError.unsupported("There is no picture to save.") }
        var cmap: [Color12] = []
        var index = [UInt8](repeating: 0, count: w * h)
        if let pal = onePalette(s) {
            cmap = pal
            for y in 0..<h { for x in 0..<w { index[y * w + x] = UInt8(entry(s, x, y)) } }
        } else {
            var seen: [Color12: Int] = [:]
            for y in 0..<h {
                for x in 0..<w {
                    let c = s.colour(x, y) & 0xFFF
                    if let n = seen[c] { index[y * w + x] = UInt8(n); continue }
                    guard cmap.count < 256 else {
                        throw FormatError.unsupported("PCX holds 256 colors at most, and this picture has more. Save it as Amiga IFF, or remap it first.")
                    }
                    seen[c] = cmap.count; index[y * w + x] = UInt8(cmap.count); cmap.append(c)
                }
            }
        }
        let lineBytes = (w + 1) & ~1
        var out = [UInt8](repeating: 0, count: 128)
        out[0] = 0x0A; out[1] = 5; out[2] = 1; out[3] = 8
        func le(_ at: Int, _ v: Int) { out[at] = UInt8(v & 255); out[at + 1] = UInt8(v >> 8 & 255) }
        le(8, w - 1); le(10, h - 1); le(12, 72); le(14, 72)
        for (i, c) in cmap.prefix(16).enumerated() {
            let (r, g, b) = ColorMath.rgb8(c)
            out[16 + i * 3] = r; out[17 + i * 3] = g; out[18 + i * 3] = b
        }
        out[65] = 1; le(66, lineBytes); le(68, 1)
        var line = [UInt8](repeating: 0, count: lineBytes)
        for y in 0..<h {
            for x in 0..<lineBytes { line[x] = x < w ? index[y * w + x] : 0 }
            var i = 0
            while i < lineBytes {
                var run = 1
                while i + run < lineBytes && line[i + run] == line[i] && run < 63 { run += 1 }
                if run > 1 || line[i] >= 0xC0 { out += [UInt8(0xC0 | run), line[i]] } else { out.append(line[i]) }
                i += run
            }
        }
        out.append(0x0C)
        for i in 0..<256 {
            let (r, g, b) = i < cmap.count ? ColorMath.rgb8(cmap[i]) : (0, 0, 0)
            out += [r, g, b]
        }
        return out
    }

    /// Portable Pixmap (.PPM, P6): "P6", the width and height, 255, then red, green and blue
    /// for each pixel, the picture as it looks (as PNG saves it: 320 mode pixels twice as
    /// wide, every line twice).
    public static func ppm(_ s: ScreenImage) throws -> [UInt8] {
        guard s.width > 0, s.height > 0 else { throw FormatError.unsupported("There is no picture to save.") }
        let image = s.rgba()
        var out = Array("P6\n\(image.width) \(image.height)\n255\n".utf8)
        out.reserveCapacity(out.count + image.width * image.height * 3)
        for i in stride(from: 0, to: image.bytes.count, by: 4) { out += image.bytes[i..<(i + 3)] }
        return out
    }

    // MARK: Mac icon

    /// A Mac icon (.icns): the picture as it looks (square pixels), centred in a square with
    /// a clear margin, at every size from 16 to 1024 pixels as PNG images. Enlarged it keeps
    /// sharp pixels; reduced it is smoothed. White can be made transparent.
    public static func macIcon(_ s: ScreenImage, whiteIsTransparent: Bool) throws -> [UInt8] {
        var picture = s.rgba()
        if whiteIsTransparent {
            for i in stride(from: 0, to: picture.bytes.count, by: 4)
                where picture.bytes[i] == 255 && picture.bytes[i + 1] == 255 && picture.bytes[i + 2] == 255 {
                picture.bytes[i + 3] = 0
            }
        }
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let provider = CGDataProvider(data: Data(picture.bytes) as CFData),
              let image = CGImage(width: picture.width, height: picture.height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: picture.width * 4, space: space,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else {
            throw FormatError.unsupported("Can't render the screen image.")
        }
        var pngs: [Int: [UInt8]] = [:]
        for size in [16, 32, 64, 128, 256, 512, 1024] {
            guard let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                throw FormatError.unsupported("Can't draw the icon.")
            }
            let scale = min(Double(size) / Double(picture.width), Double(size) / Double(picture.height))
            let w = Double(picture.width) * scale, h = Double(picture.height) * scale
            context.interpolationQuality = scale >= 1 ? .none : .high
            context.draw(image, in: CGRect(x: (Double(size) - w) / 2, y: (Double(size) - h) / 2, width: w, height: h))
            guard let drawn = context.makeImage() else { throw FormatError.unsupported("Can't draw the icon.") }
            let data = NSMutableData()
            guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
                throw FormatError.unsupported("Can't make the icon's PNG images.")
            }
            CGImageDestinationAddImage(dest, drawn, nil)
            guard CGImageDestinationFinalize(dest) else { throw FormatError.unsupported("Can't make the icon's PNG images.") }
            pngs[size] = [UInt8](data as Data)
        }
        // The icon types for each size (the @2x ones share the PNG of twice the size).
        let entries: [(String, Int)] = [("icp4", 16), ("icp5", 32), ("ic07", 128), ("ic08", 256), ("ic09", 512),
                                        ("ic10", 1024), ("ic11", 32), ("ic12", 64), ("ic13", 256), ("ic14", 512)]
        func be32(_ v: Int) -> [UInt8] { [UInt8(v >> 24 & 255), UInt8(v >> 16 & 255), UInt8(v >> 8 & 255), UInt8(v & 255)] }
        var body: [UInt8] = []
        for (type, size) in entries { body += Array(type.utf8) + be32(8 + pngs[size]!.count) + pngs[size]! }
        return Array("icns".utf8) + be32(8 + body.count) + body
    }
}
