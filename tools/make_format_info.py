# Makes Sources/SCCore/FormatInfo.swift: the Info on format text of every load and save
# format, taken from MegaconvertGS's (its src/FormatInfo.s, read by its
# docs/manual/formats.py) and adapted where GS Remap works differently.
#   python3 tools/make_format_info.py [MegaconvertGS folder]
import os, re, sys
root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
mg = sys.argv[1] if len(sys.argv) > 1 else os.path.expanduser("~/Documents/MegaconvertGS")
sys.path.insert(0, os.path.join(mg, "docs", "manual"))
from formats import load_lists, info_texts
types, saves = load_lists()
fmt, sav = info_texts()
reg = open(os.path.join(root, "Sources", "SCCore", "FormatRegistry.swift")).read()
gload = [(a or c, (b or d).replace('\\"', '"')) for a, b, c, d in re.findall(
    r'(?:screen|trueColor|modern|screenOrMono)\("(\w+)", "((?:[^"\\]|\\.)*)"|LoadFormat\(id: "(\w+)", name: "((?:[^"\\]|\\.)*)"', reg)]
gsave = [(a or c, b or d) for a, b, c, d in re.findall(
    r'(?:raw|modernSave|appleII|cpc)\("(\w+)", "([^"]+)"|SaveFormat\(id: "(\w+)", name: "([^"]+)"', reg) if (a or c) != "id"]
norm = lambda s: re.sub(r"[^a-z0-9]", "", s.lower())
mload = {norm(name): n for _, fs in types for name, n, _ in fs}
msave = {norm(name): n for name, n, _ in saves}
LOAD_BY_ID = {"fliaway": 43, "sgi": 45, "pnm": 46, "ipi": 48}
SAVE_BY_ID = {"iconadd": 6, "ricon": 7, "riconadd": 8}

THEN = "which the Remap dialog then turns into a screen image"
def adapt(t):
    t = t.replace("MegaconvertGS", "GS Remap")
    t = re.sub(r",? remapped to (fit a 320 mode screen|320 mode)( with a calculated palette)?\.", f", {THEN}.", t)
    t = t.replace("High resolution (640 x 400, black & white) becomes a true color picture, " + THEN,
                  "High resolution (640 x 400, black & white) becomes a monochrome image")
    t = re.sub(r" ?Open takes an? [^.]*\.", "", t)
    t = t.replace("; Open takes any 8002-byte file this way.", ".")
    t = t.replace(" (Open reads a CPC screen this way, unless a .PAL file beside it says another mode)",
                  " (a .PAL file beside it can say another mode)")
    t = t.replace("Also NAME.BIN with NAME.AUX; Open reads .A2FM files and .DHM masks so.",
                  "Also NAME.BIN with NAME.AUX, and bmp2dhr’s .DHM masks.")
    t = t.replace("Loaded as it is; an Apple Preferred picture larger than the screen or with 3200 colors as a true color one.",
                  "Loaded as it is, at its whole size; an Apple Preferred picture with 3200 colors keeps a color table for every line.")
    t = t.replace("Loaded as it is, with every line’s palette, which View full screen shows.",
                  "Loaded as it is: a 320 x 200 screen image with a palette for every line, which the full "
                  "screen view shows and the \"3200 color\", DreamGrafix and Apple Preferred saves keep.")
    t = t.replace("Loaded as a 440 x 364 true color picture in the colors of Print Shop IIgs graphics.",
                  f"It becomes a 440 x 364 true color picture in the colors of Print Shop IIgs graphics, {THEN}.")
    return t.strip()

MODERN = "Read by macOS, every kind it knows. It becomes a true color picture, " + THEN + "."
LOAD_OWN = {
    "bmp": "Windows or OS/2 bitmap (.BMP): the plain picture file of Windows PCs.\n" + MODERN,
    "jpeg": "JPEG (JFIF): the usual format for photographs (.JPG), compressed with some loss.\n" + MODERN,
    "gif": "GIF: CompuServe’s Graphics Interchange Format (87a and 89a), up to 256 colors.\n" + MODERN,
    "png": "PNG (Portable Network Graphics): the lossless picture format of today’s computers.\n" + MODERN,
    "tiff": "TIFF: the Tagged Image File Format of desktop publishing and scanners.\n" + MODERN,
    "any": "Anything macOS can open: any picture file macOS reads, such as HEIC, WebP or PDF.\n" + MODERN,
}
SQUARE = "\nWritten as it looks, with square pixels: lines twice and 320 mode pixels twice across (a full screen gives 640 x 400). Each pixel keeps the color it shows, whatever its palette."
SAVE_OWN = {
    "gif": "GIF: a GIF file for other computers, written by macOS." + SQUARE,
    "png": "PNG: a PNG file for today’s computers, written by macOS." + SQUARE,
    "tiff": "TIFF: a TIFF file for desktop publishing and other programs, written by macOS." + SQUARE,
    "bmp": "BMP: a Windows bitmap for today’s computers, written by macOS." + SQUARE,
    "jpeg": "JPEG: the usual format for photographs and the web, written by macOS at high quality. It loses a little detail, which shows most around single pixels; PNG keeps every one." + SQUARE,
    "heic": "HEIC: Apple’s High Efficiency Image format, smaller than JPEG at the same quality, written by macOS. It loses a little detail, as JPEG does." + SQUARE,
    "icns": "Mac icon: an .icns file for a Mac app, folder or file, with the picture at every size from 16 x 16 to 1024 x 1024 pixels.\nThe picture is drawn as it looks (square pixels), centred in a square with a clear margin; enlarged it keeps sharp pixels, reduced it is smoothed. Save options can make white transparent.",
    "iff": "Amiga IFF: an Interleaved Bitmap (FORM ILBM) for the Amiga and the many programs that read IFF, packed with ByteRun1.\nThe colors stay exactly as they are: a picture with one palette keeps its 16 colors in their order (4 bit planes; the Amiga’s colors are 12-bit like the IIgs’s), several palettes become one color map of the colors used (up to 256), and more colors a 24-bit picture (more than 32 colors needs an AGA Amiga, such as the A1200, or a program of today). 640 mode is marked as Amiga high resolution.",
    "pi1": "Atari ST Degas low resolution (.PI1): 320 x 200 in 16 colors, 32034 bytes, as Degas and most ST programs read it.\nThe picture must be a 320 mode screen with one palette, 320 x 200 at most (a smaller one sits at the top left). Each color keeps the STE’s 16 levels a channel; a plain ST shows 8 of them.",
    "pi2": "Atari ST Degas medium resolution (.PI2): 640 x 200 in 4 colors, 32034 bytes.\nThe picture must be a 640 mode screen with one palette whose four colors are the same in every column (640 mode, not 640 dither mode), 640 x 200 at most. Each color keeps the STE’s 16 levels a channel; a plain ST shows 8 of them.",
    "neo": "Atari ST Neochrome (.NEO): a 128-byte header and the ST screen, 32128 bytes.\nA 320 mode screen with one palette saves in low resolution (16 colors), a 640 mode screen with its four colors the same in every column in medium resolution (4 colors); 320 or 640 x 200 at most. Each color keeps the STE’s 16 levels a channel; a plain ST shows 8 of them.",
    "sc5": "MSX2 Screen 5 (.SC5): 256 x 212 in 16 colors, as MSX-BASIC’s BSAVE writes it with the palette (30375 bytes).\nThe picture must use one palette (any mode). The IIgs screen is stretched over the whole MSX2 screen, each MSX2 pixel taking the IIgs pixel under it, and each color is rounded to the MSX2’s 8 levels a channel. A 640 dither mode picture comes out in stripes of its dither colors: remap it in 320 mode for the MSX2.",
    "pc1": "Atari ST Degas Elite low resolution (.PC1): 320 x 200 in 16 colors, packed with PackBits a line and a bit plane at a time, as Degas Elite writes it.\nThe picture must be a 320 mode screen with one palette, 320 x 200 at most (a smaller one sits at the top left). Each color keeps the STE’s 16 levels a channel; a plain ST shows 8 of them.",
    "pc2": "Atari ST Degas Elite medium resolution (.PC2): 640 x 200 in 4 colors, packed as Degas Elite packs it.\nThe picture must be a 640 mode screen with one palette whose four colors are the same in every column (640 mode, not 640 dither mode), 640 x 200 at most. Each color keeps the STE’s 16 levels a channel; a plain ST shows 8 of them.",
    "cpc0": "Amstrad CPC Mode 0 (.SCR): 160 x 200 in 16 colors, the CPC’s 16K of screen memory after an AMSDOS header (16512 bytes), and its colors in an OCP Art Studio .PAL file beside it (PICTURE.SCR, PICTURE.PAL).\nThe picture must be a 320 mode screen with one palette, 320 x 200 at most; each CPC pixel, twice as wide, takes the left one of each pair of pixels. Each color becomes the closest of the CPC’s 27 (each channel off, half or full).",
    "cpc1": "Amstrad CPC Mode 1 (.SCR): 320 x 200 in 4 colors, the CPC’s 16K of screen memory after an AMSDOS header (16512 bytes), and its colors in an OCP Art Studio .PAL file beside it (PICTURE.SCR, PICTURE.PAL).\nThe picture must be a 640 mode screen with one palette whose four colors are the same in every column (640 mode, not 640 dither mode), 640 x 200 at most; each CPC pixel takes the left one of each pair of pixels. Each color becomes the closest of the CPC’s 27 (each channel off, half or full).",
    "sc7": "MSX2 Screen 7 (.SC7): 512 x 212 in 16 colors, as MSX-BASIC’s BSAVE writes it with the palette (64167 bytes).\nThe picture must use one palette (any mode). The IIgs screen is stretched over the whole MSX2 screen, each MSX2 pixel taking the IIgs pixel under it, and each color is rounded to the MSX2’s 8 levels a channel.",
    "sc8": "MSX2 Screen 8 (.SC8): 256 x 212 in the MSX2’s 256 fixed colors (green and red in 8 levels, blue in 4), as MSX-BASIC’s BSAVE writes it (54279 bytes).\nAny picture, in any mode and with any palettes: the IIgs screen is stretched over the whole MSX2 screen, each MSX2 pixel taking the color of the IIgs pixel under it, rounded.",
    "macpaint": "MacPaint: the Macintosh’s black & white picture, 576 x 720 dots, packed (a 512-byte header, then PackBits a line at a time).\nThe picture as it looks (square pixels) is fitted into the page keeping its proportions, at the top left (a full screen fills 576 x 360), and dithered with a 4 x 4 pattern by the brightness of each color. A MacPaint picture opened in 320 mode saves back as it was.",
    "pcx": "PC Paintbrush (.PCX): the PC’s paint format, version 5, 8 bits a pixel and run-length coded, with a 256-color palette at its end.\nThe pixels and colors stay exactly as they are: a picture with one palette keeps its 16 colors in their order, several palettes become one palette of the colors used. A picture with more than 256 colors can’t be saved as PCX (Amiga IFF keeps them all).",
    "ppm": "Portable Pixmap (.PPM): the plain true color format of Unix tools (P6: a short text header, then red, green and blue for each pixel).\nWritten as it looks, with square pixels: lines twice and 320 mode pixels twice across (a full screen gives 640 x 400). Each pixel keeps the color it shows, whatever its palette.",
    "3200": "\"3200 color\" picture: ProDOS type $C1 (PIC), aux type $0002, a color table for each of the 200 lines (38400 bytes: the pixels, then the tables, each stored last color first), as Brooks pictures are written.\nThe picture must be in 320 mode, 320 x 200 at most; a smaller one goes at the top left, on black. Each line keeps the colors of its own palette, and a \"3200 color\" picture opened as SuperHiRes keeps a table for every line.",
    "dg": "DreamGrafix: the format of the DreamGrafix paint program, ProDOS type $C0 (PNT), aux type $8005, LZW compressed, with DreamGrafix’s \"DreamWorld\" trailer.\nThe picture must be in 320 mode, 320 x 200 at most, as DreamGrafix paints; a smaller one goes at the top left, on black. It is saved as a 256 color picture (16 palettes), or, when it has a table for every line (a \"3200 color\" picture opened as SuperHiRes), as a \"3200 color\" one.",
}

def entries(pairs, own, by_id, table, texts):
    out = []
    for gid, name in pairs:
        if gid in own: text = own[gid]
        else:
            n = by_id.get(gid, table.get(norm(name)))
            text = adapt(texts[n]) if n is not None and texts.get(n) else None
        if text is None: sys.exit(f"no text for {gid} ({name})")
        out.append((gid, text))
    return out

def swift(entries):
    def lit(t): return t.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")
    return "\n".join(f'        "{gid}": "{lit(t)}",' for gid, t in entries)

load_e = entries(gload, LOAD_OWN, LOAD_BY_ID, mload, fmt)
save_e = entries(gsave, SAVE_OWN, SAVE_BY_ID, msave, sav)
open(os.path.join(root, "Sources", "SCCore", "FormatInfo.swift"), "w").write(f"""// Made by tools/make_format_info.py from MegaconvertGS's Info on format texts; don't edit.

/// The Info on format text of each load and save format, by its id.
public enum FormatInfo {{
    public static let load: [String: String] = [
{swift(load_e)}
    ]

    public static let save: [String: String] = [
{swift(save_e)}
    ]
}}
""")
print(len(load_e), "load and", len(save_e), "save texts")
