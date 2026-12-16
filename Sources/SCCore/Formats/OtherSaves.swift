import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Save formats for other computers (Amiga, Atari ST, MSX2) and the Mac icon. A IIgs screen
/// fits most of them as it is: the Amiga takes it exactly, the Atari ST takes 320 and 640
/// mode with one palette (rounding to the ST's 8 levels a channel unless it is an STE), and
/// the MSX2's Screen 5 takes any one palette, its picture fitted to 256 x 212.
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

    // MARK: MSX2

    /// MSX2 Screen 5 as BASIC's BSAVE writes it (.SC5): $FE, start 0, end $769F, run 0, then
    /// video memory: 256 x 212 pixels, 4 bits each (the left one in the high nibble), and at
    /// $7680 the 16 colours (0RRR0BBB, 00000GGG). The screen's one palette (any mode)
    /// becomes the MSX2's, each channel rounded to its 8 levels; the IIgs screen (320 or 640
    /// x 200, the picture at its top left) is stretched over the whole MSX2 screen, each
    /// MSX2 pixel taking the IIgs pixel under its top left corner.
    public static func msxScreen5(_ s: ScreenImage) throws -> [UInt8] {
        guard let pal = onePalette(s) else {
            throw FormatError.unsupported("Screen 5 has one palette of 16 colors, and this picture uses several. Remap it with one palette first.")
        }
        let frameW = s.is640 ? 640 : 320
        guard s.width <= frameW, s.height <= 200 else {
            throw FormatError.unsupported("This picture is \(s.width) x \(s.height). For Screen 5 it can't be larger than the IIgs screen, \(frameW) x 200.")
        }
        var memory = [UInt8](repeating: 0, count: 0x76A0)
        for y in 0..<212 {
            let sy = y * 200 / 212
            for x in 0..<256 {
                let sx = x * frameW / 256
                let v = sx < s.width && sy < s.height ? entry(s, sx, sy) : 0
                memory[y * 128 + x / 2] |= UInt8(x & 1 == 0 ? v << 4 : v)
            }
        }
        func three(_ n: Int) -> UInt8 { UInt8((n * 14 + 15) / 30) }   // 0-15 to 0-7, rounded
        for (i, c) in pal.prefix(16).enumerated() {
            memory[0x7680 + 2 * i] = three(Int(c >> 8) & 15) << 4 | three(Int(c) & 15)
            memory[0x7681 + 2 * i] = three(Int(c >> 4) & 15)
        }
        return [0xFE, 0, 0, 0x9F, 0x76, 0, 0] + memory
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
