import Foundation

/// The Apple II save formats MegaconvertGS added (its src/Save.s; the model in its
/// test/check_a2save.py, which both programs match byte for byte): HiRes and Double HiRes
/// (colour or black & white), LoRes and Double LoRes, plain or packed with PackBytes, and
/// Print Shop graphics (88 x 52 on white paper: black & white for the Apple II's Print Shop,
/// 8 colours for Print Shop IIgs), and Print Shop IIgs full panels (440 x 364, packed as
/// Print Shop IIgs packs them; MegaconvertGS's src/PanelSave.s), and the desktop background
/// in the standard 640 mode colours (640 x 200, each column with its own four; src/DeskSave.s).
public enum AppleIISave {
    public enum Kind: String { case hgr, hgrbw, dhr, dhrbw, lores, dlores, psbw, psgs, pspanel, desk }

    /// The 16 Apple II colours, then (16-23) Print Shop IIgs's eight in its own order
    /// (yellow 4, magenta 2, cyan 1): white, blue, red, purple, yellow, green, orange, black.
    /// 24, 25: the standard 640 colours' red and green, for the desktop.
    static let palette = AppleIIFormats.palette + [0xFFF, 0x00F, 0xD00, 0x72C, 0xFF0, 0x0E0, 0xF70, 0x000, 0xF00, 0x0F0]
    /// The desktop's columns: even ones black, red, green, white; odd ones black, blue,
    /// yellow, white (the standard 640 colour table); and each colour's number among its four.
    static let deskCandidates = [[23, 24, 25, 16], [23, 17, 20, 16]]
    static let deskValue = [16: 3, 17: 1, 20: 2, 23: 0, 24: 1, 25: 2]
    static let hiResCandidates = [0, 15, 9, 6, 12, 3]
    static let toLoRes = [0, 1, 8, 9, 4, 5, 12, 13, 2, 3, 10, 11, 6, 7, 14, 15]
    static let bayer = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5]

    @inline(__always) static func comps(_ c: Int) -> [Int] { [(c >> 8 & 15) * 17, (c >> 4 & 15) * 17, (c & 15) * 17] }

    /// The closest of the candidates (squared differences / 4; the first of equals).
    static func near(_ v: [Int], _ cands: [Int]) -> Int {
        var best = Int.max, k = 0
        for (i, n) in cands.enumerated() {
            let c = comps(Int(palette[n]))
            var d = 0
            for ch in 0..<3 { let x = abs(c[ch] - v[ch]) >> 2; d += x * x }
            if d < best { best = d; k = i }
        }
        return k
    }

    static func textOffset(_ t: Int) -> Int { (t & 7) * 128 + (t >> 3) * 40 }

    /// The screen (the picture's own size) as an Apple II screen: the whole screen (fit
    /// false) or as much as its proportions let it, centred; each place the average of the
    /// pixels it covers; then error diffusion (dither 0), a 4 x 4 Bayer pattern (1) or
    /// nothing (2), and the closest colour. A Print Shop graphic is 88 x 52 dots, each
    /// shaped like a 320 mode pixel when the picture keeps its proportions (88 : 52 is
    /// 22 : 13), and outside the picture it is white paper (no ink) rather than black. A full
    /// panel is the same at 440 x 364 dots, its shape taken as 23 : 19 (110 : 91 rounded, as
    /// MegaconvertGS's 16-bit arithmetic needs), saved as `panelFile` packs it.
    public static func encode(_ screen: ScreenImage, _ kind: Kind, dither: Int = 0, fit: Bool = false) -> [UInt8] {
        let w = screen.width, h = screen.height
        let places = ["hgr": 140, "hgrbw": 280, "dhr": 140, "dhrbw": 560, "lores": 40, "dlores": 80,
                      "psbw": 88, "psgs": 88, "pspanel": 440, "desk": 640][kind.rawValue]!
        let lo = kind == .lores || kind == .dlores
        let panel = kind == .pspanel
        let ps = kind == .psbw || kind == .psgs || panel
        let desk = kind == .desk
        let H = lo ? 48 : panel ? 364 : ps ? 52 : desk ? 200 : 192
        let bw = kind == .hgrbw || kind == .dhrbw || kind == .psbw
        let top = bw ? 2550 : 255, nch = bw ? 1 : 3
        var Wa = places, Ha = H, X0 = 0, Y0 = 0
        if fit {
            let p640 = screen.scbs.first.map { $0 & 0x80 != 0 } ?? screen.is640
            let A = (panel ? 19 : ps ? 13 : 5) * w
            let B = (panel ? (p640 ? 46 : 23) : ps ? (p640 ? 44 : 22) : (p640 ? 16 : 8)) * h
            if B <= A { Ha = max((2 * H * B + A) / (2 * A), 1); Y0 = (H - Ha) / 2 }
            else { Wa = max((2 * places * A + B) / (2 * B), 1); X0 = (places - Wa) / 2 }
        }
        let rows = (0..<h).map { y in (0..<w).map { x in comps(Int(screen.colour(x, y)) & 0xFFF) } }
        let size = ["hgr": 8192, "hgrbw": 8192, "dhr": 16384, "dhrbw": 16384, "lores": 1024, "dlores": 2048,
                    "psbw": 576, "psgs": 1716, "pspanel": 7 * 20020, "desk": 32000][kind.rawValue]!
        var out = [UInt8](repeating: 0, count: size)
        var err = [[Int]](repeating: [Int](repeating: 0, count: places + 2), count: nch)
        for y in 0..<H {
            let yy = y - Y0
            var vals = [[Int]](), inside = [Bool]()
            var r0 = 0, r1 = 0
            if yy >= 0 && yy < Ha { r0 = yy * h / Ha; r1 = max((yy + 1) * h / Ha, r0 + 1) }
            for i in 0..<places {
                let ii = i - X0
                if yy >= 0 && yy < Ha && ii >= 0 && ii < Wa {
                    let x0 = ii * w / Wa, x1 = max((ii + 1) * w / Wa, x0 + 1)
                    var sum = [0, 0, 0], n = 0
                    for line in r0..<min(r1, h) { for x in x0..<min(x1, w) { let p = rows[line][x]; sum[0] += p[0]; sum[1] += p[1]; sum[2] += p[2]; n += 1 } }
                    vals.append(n > 0 ? sum.map { $0 / n } : [0, 0, 0]); inside.append(true)
                } else { vals.append([0, 0, 0]); inside.append(false) }
            }
            var nxt = [[Int]](repeating: [Int](repeating: 0, count: places + 2), count: nch)
            var vote = [Int](repeating: 0, count: 40), dotColour = [Int]()
            if kind == .hgr {
                for (i, c) in vals.enumerated() {
                    let k = hiResCandidates[near(c, hiResCandidates)]
                    vote[2 * i / 7] += (k == 12 || k == 3) ? 1 : (k == 9 || k == 6) ? -1 : 0
                }
                dotColour = (0..<280).map { d in vote[d / 7] > 0 ? (d % 2 == 0 ? 12 : 3) : (d % 2 == 0 ? 9 : 6) }
            }
            var dots = [Int](), carry = [Int](repeating: 0, count: nch)
            for (i, c) in vals.enumerated() {
                if !inside[i] {
                    for ch in 0..<nch { nxt[ch][i + 1] = 0; carry[ch] = 0 }
                    dots += ps ? [bw ? 1 : 16] : desk ? [16 | i & 1] : bw || lo ? [0] : kind == .hgr ? [0, 0] : [0, 0, 0, 0]
                    continue
                }
                let pat = dither == 1 ? (2 * bayer[(y & 3) * 4 + (i & 3)] - 15) * (bw ? 80 : 5) : 0
                let base = bw ? [3 * c[0] + 6 * c[1] + c[2]] : c
                let v = base.enumerated().map { ch, x in min(max(x + err[ch][i + 1] + carry[ch] + pat, 0), top) }
                var p: [Int]
                if bw {
                    let on = v[0] >= 1275
                    p = [on ? 2550 : 0]; dots.append(on ? 1 : 0)
                } else {
                    let cands = kind == .hgr ? [0, 15, dotColour[2 * i], dotColour[2 * i + 1]]
                        : desk ? deskCandidates[i & 1] : ps ? Array(16..<24) : Array(0..<16)
                    let k = near(v, cands)
                    p = comps(Int(palette[cands[k]]))
                    if lo || ps || desk { dots.append(cands[k]) }
                    else if kind == .hgr { dots += [[0, 0], [1, 1], [1, 0], [0, 1]][k] }
                    else { let n = cands[k]; dots += [n >> 3 & 1, n >> 2 & 1, n >> 1 & 1, n & 1] }
                }
                if dither != 0 { continue }
                for ch in 0..<nch {
                    let e = v[ch] - p[ch]
                    let e7 = (7 * e) >> 4, e3 = (3 * e) >> 4, e5 = (5 * e) >> 4
                    carry[ch] = e7
                    nxt[ch][i] += e3
                    nxt[ch][i + 1] += e5
                    nxt[ch][i + 2] += e - e7 - e3 - e5
                }
            }
            for ch in 0..<nch { nxt[ch][0] = 0; nxt[ch][places + 1] = 0 }
            err = nxt
            if desk {
                // 640 mode: four places a byte, the first in bits 7-6.
                for (i, d) in dots.enumerated() { out[y * 160 + (i >> 2)] |= UInt8(deskValue[d]! << (6 - 2 * (i & 3))) }
                continue
            }
            if panel {
                // A plane for each colour code (1 blue ... 7 black), 55 bytes a row.
                for (i, d) in dots.enumerated() where d > 16 { out[(d - 17) * 20020 + y * 55 + (i >> 3)] |= UInt8(0x80 >> (i & 7)) }
                continue
            }
            if ps {
                // 11 bytes a row, the leftmost dot in the top bit; a set bit is ink. Black &
                // white has one plane (black where the dot is dark); colour has three, 572
                // bytes each: yellow (4), magenta (2), cyan (1) of the colour's number.
                for (i, d) in dots.enumerated() {
                    let at = y * 11 + (i >> 3), bit = UInt8(0x80 >> (i & 7))
                    let ink = bw ? (d == 0 ? 4 : 0) : d - 16
                    for (plane, b) in [4, 2, 1].enumerated() where ink & b != 0 { out[plane * 572 + at] |= bit }
                }
                continue
            }
            if lo {
                for (i, n) in dots.enumerated() {
                    var c = toLoRes[n]
                    var at = textOffset(y >> 1) + (kind == .dlores ? i >> 1 : i)
                    if kind == .dlores {
                        if i & 1 != 0 { at += 1024 } else { c = (c >> 1 | c << 3) & 15 }
                    }
                    out[at] |= UInt8(c << (y & 1 != 0 ? 4 : 0))
                }
                continue
            }
            for g in 0..<(dots.count / 7) {
                var byte = 0
                for i in 0..<7 { byte |= dots[7 * g + i] << i }
                if kind == .hgr && vote[g] > 0 { byte |= 0x80 }
                let row = AppleIIFormats.rowOffset(y)
                if kind == .hgr || kind == .hgrbw { out[row + g] = UInt8(byte) }
                else { out[row + g / 2 + (g & 1 != 0 ? 8192 : 0)] = UInt8(byte) }
            }
        }
        return panel ? panelFile(out) : out
    }

    /// A Print Shop IIgs full panel from its seven planes: a byte with bit k for each colour
    /// code k that has dots (none: an empty black plane), then those planes as one PackBits
    /// stream, as Print Shop IIgs writes them: runs of 3 bytes or more (over 128: $80 and a
    /// 16-bit count), else bytes as they are, up to 128, until three alike begin.
    static func panelFile(_ planes: [UInt8]) -> [UInt8] {
        let plane = 20020
        var used = (1...7).filter { k in planes[(k - 1) * plane..<k * plane].contains { $0 != 0 } }
        if used.isEmpty { used = [7] }
        let d = used.flatMap { planes[($0 - 1) * plane..<$0 * plane] }
        var o: [UInt8] = [UInt8(used.reduce(0) { $0 | 1 << $1 })]
        var i = 0
        while i < d.count {
            var n = 1
            while i + n < d.count && n < 0xFFFF && d[i + n] == d[i] { n += 1 }
            if n >= 3 {
                o += n > 128 ? [0x80, UInt8(n & 255), UInt8(n >> 8), d[i]] : [UInt8(257 - n), d[i]]
                i += n
                continue
            }
            var j = i
            while j < d.count && j - i < 128 && !(j + 2 < d.count && d[j] == d[j + 1] && d[j] == d[j + 2]) { j += 1 }
            o.append(UInt8(j - i - 1)); o += d[i..<j]
            i = j
        }
        return o
    }
}


/// The desktop background image INIT (ProDOS type $B7): MegaconvertGS's own (its
/// src/SaveOpts.s SaveDesk), a one-segment OMF load file whose code, run from the
/// SYSTEM.SETUP folder at start-up, unpacks the desktop message after it and gives it to
/// the Message Center as the desktop (as SuperConvert's does). The file is that INIT as
/// MegaconvertGS writes it (241 bytes: the OMF header, the LCONST record's start and the
/// code, ending in the packed message's length), then the message packed with PackBytes,
/// then END. The message: 4 + 2 bytes of $DD, $0001, then 200 lines of 160 bytes.
public enum DesktopINIT {
    static let template: [UInt8] = [
        0x8F, 0x7B, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x52, 0x7B, 0x00, 0x00, 0x00, 0x00, 0x04, 0x02,
        0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x2C, 0x00, 0x37, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xF2, 0x52, 0x7B, 0x00, 0x00, 0x8B, 0x0B, 0x4B, 0xAB,
        0xA8, 0x48, 0x48, 0xF4, 0x00, 0x00, 0xF4, 0x08, 0x7D, 0x5A, 0xF4, 0x00, 0xC0, 0xF4, 0x00, 0x00,
        0xF4, 0x00, 0x00, 0xA2, 0x02, 0x09, 0x22, 0x00, 0x00, 0xE1, 0xA8, 0x62, 0x87, 0x00, 0xFA, 0x68,
        0x9D, 0x00, 0x00, 0x68, 0x9D, 0x02, 0x00, 0x98, 0xB0, 0x78, 0x48, 0x48, 0x3B, 0x5B, 0xBD, 0x00,
        0x00, 0x85, 0x01, 0xBD, 0x02, 0x00, 0x85, 0x03, 0xA7, 0x01, 0x9D, 0x04, 0x00, 0xA0, 0x02, 0x00,
        0xB7, 0x01, 0x9D, 0x06, 0x00, 0x68, 0x68, 0x48, 0x8B, 0x8B, 0x68, 0x29, 0xFF, 0x00, 0x48, 0x62,
        0x5F, 0x00, 0xBD, 0x0A, 0x00, 0x48, 0x8B, 0x8B, 0x68, 0x29, 0xFF, 0x00, 0x48, 0x62, 0x49, 0x00,
        0x8B, 0x8B, 0x68, 0x29, 0xFF, 0x00, 0x48, 0x62, 0x43, 0x00, 0xA2, 0x03, 0x27, 0x22, 0x00, 0x00,
        0xE1, 0x68, 0x62, 0x30, 0x00, 0xFA, 0xF4, 0x01, 0x00, 0xF4, 0x02, 0x00, 0xBD, 0x02, 0x00, 0x48,
        0xBD, 0x00, 0x00, 0x48, 0xA2, 0x01, 0x15, 0x22, 0x00, 0x00, 0xE1, 0x62, 0x17, 0x00, 0xFA, 0xBD,
        0x02, 0x00, 0x48, 0xBD, 0x00, 0x00, 0x48, 0xA2, 0x02, 0x10, 0x22, 0x00, 0x00, 0xE1, 0xA9, 0x00,
        0x00, 0x18, 0x2B, 0xAB, 0x6B, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x08, 0x7D, 0x9D,
        0x7A
    ]

    /// The INIT for these 32000 bytes of 640 mode (or 320 mode) pixels.
    public static func file(_ pixels: [UInt8]) -> [UInt8] {
        precondition(pixels.count == 32000)
        let packed = PackBytes.pack([UInt8](repeating: 0xDD, count: 6) + [1, 0] + pixels)
        var f = template + packed + [0]
        func put32(_ at: Int, _ v: Int) { for k in 0..<4 { f[at + k] = UInt8(v >> (8 * k) & 255) } }
        let code = template.count - 0x3C
        f[template.count - 2] = UInt8(packed.count & 255)       // (the INIT reads it)
        f[template.count - 1] = UInt8(packed.count >> 8)
        put32(0x38, code + packed.count)                       // the LCONST's count,
        put32(8, code + packed.count)                          // the segment's LENGTH
        put32(0, f.count)                                      // and BYTECNT
        return f
    }
}
