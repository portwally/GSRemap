# Checks GS Remap's Apple II save formats against MegaconvertGS's model of them (its
# test/check_a2save.py model(), which MegaconvertGS's own saves match byte for byte).
#   python3 Tests/crosscheck/a2save.py [MegaconvertGS folder]
import os, subprocess, sys, tempfile
here = os.path.dirname(os.path.abspath(__file__))
root = os.path.dirname(os.path.dirname(here))
mg = sys.argv[1] if len(sys.argv) > 1 else os.path.expanduser("~/Documents/MegaconvertGS")
src = open(os.path.join(mg, "test", "check_a2save.py")).read()
ns = {"__file__": os.path.join(mg, "test", "check_a2save.py")}
saved, sys.argv = sys.argv, ["x"]
exec(compile(src[:src.index("\nok = True")], "check_a2save", "exec"), ns)
sys.argv = saved
model, unpackbytes = ns["model"], ns["unpackbytes"]
fix = os.path.join(mg, "build", "fixtures")
sc4 = os.path.join(root, ".build", "release", "sc4")
tmp = tempfile.mkdtemp()
PICTURES = [("S320.c1", "c1"), ("S640.c1", "c1"), ("apple/HGR.PIC", "hgr"), ("apple/DHR.PIC", "dhr"),
            ("apple/DHRBW.PIC", "dhrbw"), ("apple/HGRBW.PIC", "hgrbw"), ("newfmt/LORES", "lores"),
            ("newfmt/DLORES", "dlores"), ("apple/PSGS.GR", "psgs"), ("apple/PSBW.GR", "psbw")]
FORMATS = ["hgr", "hgrbw", "dhr", "dhrbw", "lores", "dlores", "hgrp", "hgrbwp", "dhrp", "dhrbwp", "psbw", "psgs", "pspanel", "deskbg"]
# A Print Shop graphic saved in its own format gives back its bytes (the 572 or 1716 of the
# picture; black & white has 4 spare bytes after them).
SAME = {("apple/PSGS.GR", "psgs"): 1716, ("apple/PSBW.GR", "psbw"): 572}
OPTIONS = [(0, 0), (1, 0), (2, 0), (0, 1), (1, 1)]
def init_message(d):
    """A desktop background INIT's picture (as MegaconvertGS's test/check_deskinit.py finds
    it): the OMF header's lengths right, END last, the message after the code ($DD x 6,
    $0001, then 32000 bytes); None if anything is wrong."""
    l = lambda o: int.from_bytes(d[o:o + 4], "little")
    count = l(0x38)
    body = d[0x3C:0x3C + count]
    if l(0) != len(d) or l(8) != count or d[0x37] != 0xF2 or len(d) != 0x3C + count + 1 or d[-1]: return None
    code = next((k for k in range(40, 600) if int.from_bytes(body[k - 2:k], "little") == count - k), None)
    if code is None or count - code > 0x7F00: return None
    m = unpackbytes(body[code:])
    return m[8:] if len(m) == 32008 and m[:8] == bytes([0xDD] * 6) + bytes([1, 0]) else None
ok, n = True, 0
for path, fid in PICTURES:
    f = os.path.join(fix, path)
    out = os.path.join(tmp, "pic.rgb")
    r = subprocess.run([sc4, "load", f, out, fid], capture_output=True, text=True)
    if r.returncode: print(path, "FAIL:", r.stderr.strip()); ok = False; continue
    w, h = map(int, r.stdout.split()[1].split("x"))
    rgb = open(out, "rb").read()
    rows = [[((rgb[(y * w + x) * 3] // 17) << 8) | ((rgb[(y * w + x) * 3 + 1] // 17) << 4) | (rgb[(y * w + x) * 3 + 2] // 17)
             for x in range(w)] for y in range(h)]
    for fmt in FORMATS:
        for d, fit in (OPTIONS if not fmt.endswith("p") else [(0, 0)]):
            o = os.path.join(tmp, "out")
            r = subprocess.run([sc4, "save", f, o, fid, fmt, str(d), str(fit)], capture_output=True, text=True)
            got = open(o, "rb").read() if r.returncode == 0 else None
            if got is not None and fmt.endswith("p"): got = unpackbytes(got)
            if got is not None and fmt == "deskbg": got = init_message(got)
            want = model(rows, w, h, "desk" if fmt == "deskbg" else fmt[:-1] if fmt.endswith("p") else fmt, d, fit, w >= 560)
            good = got == want
            ok &= good; n += 1
            if not good:
                print(f"{path:18s} {fmt:7s} dither {d} fit {fit}: FAIL", (r.stderr.strip() or f"{sum(a != b for a, b in zip(got, want))} bytes differ") if got else r.stderr.strip())
            if (path, fmt) in SAME and (d, fit) == (0, 0):
                k = SAME[(path, fmt)]
                same = got is not None and got[:k] == open(f, "rb").read()[:k]
                ok &= same
                print(f"{path:18s} {fmt:7s} saved as loaded" if same else f"{path:18s} {fmt:7s} NOT saved as loaded")
print("all the same" if ok else "PROBLEMS", f"({n} saves)")
sys.exit(0 if ok else 1)
