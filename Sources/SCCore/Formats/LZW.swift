import Foundation

/// GIF-style LZW as DreamGrafix uses it (original decoder at 07/0000):
/// 9 to 12 bit codes packed low bit first, clear code $100, end code $101.
public enum LZW {
    public static func decode(_ data: [UInt8], limit: Int) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(limit)
        var prefix = [Int](repeating: 0, count: 4096)
        var suffix = [UInt8](repeating: 0, count: 4096)
        var stack: [UInt8] = []
        var width = 9, top = 0x200, next = 0x102
        var bit = 0
        var previous = -1
        var first: UInt8 = 0

        func read() -> Int? {
            let byte = bit >> 3
            guard byte < data.count else { return nil }
            var v = Int(data[byte])
            if byte + 1 < data.count { v |= Int(data[byte + 1]) << 8 }
            if byte + 2 < data.count { v |= Int(data[byte + 2]) << 16 }
            return (v >> (bit & 7)) & ((1 << width) - 1)
        }

        while out.count < limit, let code = read() {
            bit += width
            if code == 0x101 { break }
            if code == 0x100 {
                width = 9
                top = 0x200
                next = 0x102
                previous = -1
                continue
            }
            // A damaged file: a first code that isn't a plain byte, or a code not yet made
            // (only the next one may be used before it exists). Keep what came before.
            if previous < 0 ? code >= 0x100 : code > next { break }
            if previous < 0 {
                first = UInt8(truncatingIfNeeded: code)
                out.append(first)
                previous = code
                continue
            }
            var walk = code
            if code >= next {
                stack.append(first)
                walk = previous
            }
            while walk >= 0x100 && stack.count <= 4096 {
                stack.append(suffix[walk])
                walk = prefix[walk]
            }
            if walk >= 0x100 { break }
            first = UInt8(walk)
            out.append(first)
            while let b = stack.popLast() { out.append(b) }
            if next < 4096 {
                suffix[next] = first
                prefix[next] = previous
                next += 1
                if next >= top && width < 12 {
                    width += 1
                    top <<= 1
                }
            }
            previous = code
        }
        if out.count > limit { out.removeLast(out.count - limit) }
        return out
    }

    /// The other way, as DreamGrafix writes it: a clear code first, codes one bit wider
    /// once the next free code passes the width's top (9 to 12 bits), a clear code when
    /// all 4096 codes are used, and the end code last. (MegaconvertGS's SaveMore.s does
    /// the same, with the same table of children and siblings.)
    public static func encode(_ data: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        var buffer = 0, bits = 0
        func emit(_ code: Int, _ width: Int) {
            buffer |= code << bits
            bits += width
            while bits >= 8 {
                out.append(UInt8(buffer & 0xFF))
                buffer >>= 8
                bits -= 8
            }
        }
        var child = [Int](repeating: 0, count: 4096)     // each code's first longer code
        var sibling = [Int](repeating: 0, count: 4096)   // the next code with the same prefix
        var last = [UInt8](repeating: 0, count: 4096)    // each code's last byte
        var width = 9, next = 0x102
        func reset() {
            for i in 0..<256 { child[i] = 0 }
            width = 9
            next = 0x102
        }
        reset()
        emit(0x100, width)
        guard let first = data.first else {
            emit(0x101, width)
            if bits > 0 { out.append(UInt8(buffer & 0xFF)) }
            return out
        }
        var w = Int(first)
        for c in data.dropFirst() {
            var k = child[w]
            while k != 0 && last[k] != c { k = sibling[k] }
            if k != 0 { w = k; continue }
            emit(w, width)
            if next < 4096 {
                last[next] = c
                child[next] = 0
                sibling[next] = child[w]
                child[w] = next
                next += 1
                if next > 1 << width && width < 12 { width += 1 }
            } else {
                emit(0x100, width)
                reset()
            }
            w = Int(c)
        }
        emit(w, width)
        emit(0x101, width)
        if bits > 0 { out.append(UInt8(buffer & 0xFF)) }
        return out
    }
}
