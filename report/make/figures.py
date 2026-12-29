"""Draws the figures of the lab report. Usage: python figures.py <folder for the images>"""
import sys, re, collections
from pathlib import Path
from draw import *

R = Path(__file__).parent
WAVES = R / "../../build/report/waves"      # simulate.sh writes the recorded signals there
OUT = sys.argv[1] if len(sys.argv) > 1 else "."

# ---------------------------------------------------------------- 1. the whole system
def overview():
    b = rect(12, 10, 836, 182, PANEL, GRID, 12) + text(26, 33, "Zynq-7020 chip on the PYNQ-Z1 board", 15, "start", SOFT)
    b += rect(26, 46, 168, 134, "#ffffff", GRID, 10, 1.5, "5 4") + rect(242, 46, 592, 134, "#ffffff", GRID, 10, 1.5, "5 4")
    b += text(38, 66, "processor", 14.5, "start", SOFT) + text(254, 66, "FPGA", 14.5, "start", SOFT)
    def box(x, w, title, lines, colour=INK):
        s = rect(x, 78, w, 88, "#ffffff", colour, 8, 2) + text(x + w/2, 103, title, 17, weight=700, fill=colour)
        for i, l in enumerate(lines): s += text(x + w/2, 127 + 20*i, l, 14.5, fill=INK)
        return s
    b += box(36, 148, "Arm", ["C++: turns the cubes,", "finds the corners"])
    b += box(254, 116, "Triangle list", ["up to 1,024", "triangles"])
    b += box(398, 122, "GPU", ["3 versions", "52.5 MHz"], BASIC)
    b += box(548, 144, "Two pictures", ["320 x 240 pixels,", "12-bit colour"])
    b += box(720, 102, "HDMI", ["640 x 480,", "60 Hz"])
    b += rect(882, 78, 106, 88, "#ffffff", INK, 6, 2) + text(935, 128, "Monitor", 17, weight=700)
    for x1, x2 in ((184, 254), (370, 398), (520, 548), (692, 720), (822, 882)): b += path([(x1, 122), (x2, 122)])
    b += text(218, 112, "AXI bus", 13, fill=SOFT)
    save("overview.svg", 1000, 202, b, "The Arm processor sends a list of triangles to the FPGA. The GPU draws them into one of two pictures, and the HDMI part shows the other one on the monitor.", OUT)

# ---------------------------------------------------------------- 2. the state machines
def states():
    b = ""
    W, H = 92, 38
    def st(x, y, name, colour=INK):
        fill = {INK: "#ffffff", TILES: "#fdeee6", SORTER: "#e0f6f1"}[colour]
        return rect(x, y, W, H, fill, colour, 19, 2) + text(x + W/2, y + H/2 + 5.5, name, 15, mono=True, weight=700)
    def lab(x, y, s, anchor="middle", size=14): return text(x, y, s, size, anchor, SOFT)
    # (a) the basic version
    b += text(14, 24, "(a) Basic version", 17, "start", weight=700)
    ax = 14
    b += st(ax, 50, "IDLE") + st(ax+136, 50, "CLEAR") + st(ax+272, 50, "FETCH")
    b += st(ax, 160, "SWAP") + st(ax+272, 160, "SETUP")
    b += rect(ax+110, 256, 266, 92, PANEL, GRID, 12, 1.5, "5 4")
    b += st(ax+122, 270, "DEPTH") + st(ax+272, 270, "TEST")
    b += path([(ax+W, 69), (ax+136, 69)]) + lab(ax+W+21, 61, "go")
    b += path([(ax+136+W, 69), (ax+272, 69)])
    b += path([(ax+318, 88), (ax+318, 160)]) + lab(ax+310, 128, "next triangle", "end")
    b += path([(ax+318, 198), (ax+318, 270)])
    b += path([(ax+272, 82), (ax+240, 82), (ax+240, 104), (ax+46, 104), (ax+46, 160)], round_=10) + lab(ax+140, 121, "no triangle left")
    b += path([(ax+14, 160), (ax+14, 88)]) + lab(ax+20, 140, "", "start")
    b += path([(ax+272, 283), (ax+214, 283)]) + lab(ax+243, 276, "inside", size=13)
    b += path([(ax+214, 296), (ax+272, 296)])
    b += lab(ax+243, 334, "one pixel after the other", size=14)
    b += path([(ax+376, 302), (ax+392, 302), (ax+392, 69), (ax+364, 69)], round_=10)
    b += text(ax+405, 185, "box finished", 14, "middle", SOFT, rotate=90)
    b += lab(ax, 222, "waits for the", "start") + lab(ax, 239, "monitor's break", "start")
    # (b) tiles and sorter
    x0 = 452
    b += line(434, 14, 434, 470, GRID, 1.5)
    b += text(x0, 24, "(b) Tiles and sorter", 17, "start", weight=700)
    b += st(x0, 50, "IDLE") + st(x0+130, 50, "SORTING", SORTER) + st(x0+264, 50, "CLEAR", TILES) + st(x0+400, 50, "FETCH")
    b += st(x0, 160, "SWAP") + st(x0+198, 160, "FLUSH", TILES) + st(x0+400, 160, "SETUP")
    b += rect(x0+238, 256, 266, 92, PANEL, GRID, 12, 1.5, "5 4")
    b += st(x0+250, 270, "DEPTH") + st(x0+400, 270, "TEST")
    b += path([(x0+W, 69), (x0+130, 69)]) + lab(x0+W+18, 61, "go")
    b += path([(x0+130+W, 69), (x0+264, 69)]) + path([(x0+264+W, 69), (x0+400, 69)])
    b += path([(x0+446, 88), (x0+446, 160)]) + lab(x0+454, 128, "next", "start") + path([(x0+446, 198), (x0+446, 270)])
    b += path([(x0+400, 82), (x0+379, 82), (x0+379, 179), (x0+290, 179)], round_=10) + lab(x0+334, 172, "list done")
    b += path([(x0+278, 160), (x0+278, 88)]) + lab(x0+286, 128, "next tile", "start")
    b += path([(x0+198, 179), (x0+W, 179)]) + lab(x0+145, 172, "last tile")
    b += path([(x0+14, 160), (x0+14, 88)])
    b += path([(x0+400, 283), (x0+342, 283)]) + lab(x0+371, 276, "inside", size=13) + path([(x0+342, 296), (x0+400, 296)])
    b += lab(x0+371, 334, "one pixel after the other")
    b += path([(x0+504, 302), (x0+520, 302), (x0+520, 69), (x0+492, 69)], round_=10)
    b += text(x0+533, 185, "box finished", 14, "middle", SOFT, rotate=90)
    # the sorter
    sx, sy = x0, 392
    b += rect(sx, sy-20, 534, 98, "#f1fbf8", SORTER, 12, 1.5, "5 4")
    b += path([(x0+176, 88), (x0+176, 330), (x0+58, 330), (x0+58, 372)], SORTER, 1.6, dash="5 4", round_=10) + lab(x0+168, 298, "what happens", "end") + lab(x0+168, 316, "inside SORTING", "end")
    b += st(sx+12, sy+2, "EMPTY", SORTER) + st(sx+146, sy+2, "FETCH", SORTER) + st(sx+280, sy+2, "SETUP", SORTER) + st(sx+414, sy+2, "SORT", SORTER)
    for x1 in (104, 238, 372): b += path([(sx+x1, sy+21), (sx+x1+42, sy+21)], SORTER)
    b += path([(sx+192, sy+2), (sx+192, sy-34)], SORTER) + lab(sx+200, sy-7, "no triangle left: sorting is done", "start")
    b += path([(sx+460, sy+40), (sx+460, sy+58), (sx+200, sy+58), (sx+200, sy+40)], SORTER, round_=10) + lab(sx+385, sy+74, "next triangle", size=13)
    b += path([(sx+326, sy+40), (sx+326, sy+58)], SORTER, head=False) + lab(sx+262, sy+53, "faces away", size=13)
    save("states.svg", 1000, 480, b, "State diagrams of the basic version and of the version with tiles and the sorter.", OUT)

# ---------------------------------------------------------------- 3. timing diagrams
class Waves:
    def __init__(self, n, cw, left, top):
        self.n, self.cw, self.left, self.y, self.top, self.b = n, cw, left, top, top, ""
    def x(self, i): return self.left + i * self.cw
    def numbers(self):
        for i in range(self.n): self.b += text(self.x(i) + self.cw/2, self.y - 8, str(i + 1), 13, fill=SOFT)
        self.b += text(self.left - 12, self.y - 8, "clock", 13, "end", SOFT)
    def label(self, name, h): self.b += text(self.left - 12, self.y + h/2 + 5, name, 15, "end", mono=True)
    def clock(self, h=20, gap=10):
        self.label("clk", h); p = []
        for i in range(self.n):
            x, m = self.x(i), self.x(i) + self.cw/2
            p += [(x, self.y + h), (x, self.y), (m, self.y), (m, self.y + h), (x + self.cw, self.y + h)]
        self.b += f'<polyline points="{" ".join(f"{a:g},{c:g}" for a, c in p)}" fill="none" stroke="{SOFT}" stroke-width="1.6"/>'
        self.y += h + gap
    def bit(self, name, vals, colour=INK, h=22, gap=10):
        self.label(name, h); p = []
        for i, v in enumerate(vals):
            yy = self.y + (1 if v else h - 1); p += [(self.x(i), yy), (self.x(i+1), yy)]
            if v: self.b += rect(self.x(i), self.y + 1, self.cw, h - 2, colour, opacity=0.15)
        self.b += f'<polyline points="{" ".join(f"{a:g},{c:g}" for a, c in p)}" fill="none" stroke="{colour}" stroke-width="2"/>'
        self.y += h + gap
    def bus(self, name, cells, h=24, gap=10, size=14):
        """cells: (first, last, label, fill, text colour)"""
        self.label(name, h)
        for a, z, lab, fill, tc in cells:
            x1, x2 = self.x(a) + 1.5, self.x(z + 1) - 1.5
            self.b += rect(x1, self.y, x2 - x1, h, fill, INK if tc != SOFT else GRID, 3, 1.3) + text((x1 + x2)/2, self.y + h/2 + 5, lab, size, fill=tc, mono=True)
        self.y += h + gap

def load(name):
    rows = {}
    for l in open(WAVES / name):
        p = l.split(); d = dict(re.findall(r"(\w+)=([0-9a-fxA-Z,-]+)", l)); d["state"] = p[1]; rows[int(p[0])] = d
    return rows

def groups(vals):
    out = []
    for i, v in enumerate(vals):
        if out and out[-1][2] == v: out[-1][1] = i
        else: out.append([i, i, v])
    return out

def pixel_waves():
    rows = load("basic.txt"); t = [rows[c] for c in range(113213, 113221)]
    assert [r["state"] for r in t] == ["TEST", "TEST", "TEST", "DEPTH", "TEST", "DEPTH", "TEST", "DEPTH"]
    w = Waves(8, 104, 138, 30); w.numbers(); w.clock()
    tint = {"TEST": "#eaf2fc", "DEPTH": "#c8def8"}
    w.bus("state", [(i, i, r["state"], tint[r["state"]], INK) for i, r in enumerate(t)])
    w.bus("x, y", [(a, z, v, "#ffffff", INK) for a, z, v in groups([f'{r["x"]}, {r["y"]}' for r in t])])
    w.bit("is_inside", [int(r["in"]) for r in t], BASIC)
    w.bus("new_depth", [(a, z, f"{int(v):,}", "#ffffff", INK) for a, z, v in groups([r["new"] for r in t])])
    w.bus("stored_depth", [(i, i, f'{int(r["stored"]):,}' if r["state"] == "DEPTH" else "", "#ffffff" if r["state"] == "DEPTH" else PANEL, INK if r["state"] == "DEPTH" else SOFT) for i, r in enumerate(t)])
    w.bit("we", [int(r["we"]) for r in t], BASIC)
    y = w.y + 4
    for a, z, s in ((0, 0, "outside:"), (1, 1, "outside:"), (2, 3, "inside, but not nearer:"), (4, 5, "inside and nearer:"), (6, 7, "inside and nearer:")):
        w.b += line(w.x(a) + 5, y, w.x(z+1) - 5, y, SOFT, 1.5)
        n, hidden = z - a + 1, a == 2
        w.b += text((w.x(a) + w.x(z+1))/2, y + 17, s, 14) + text((w.x(a) + w.x(z+1))/2, y + 34, "1 clock" if n == 1 else "2 clocks, not drawn" if hidden else "2 clocks, drawn", 14)
    # the real rule, checked with the real values
    for r in t: assert int(r["we"]) == int(r["state"] == "DEPTH" and int(r["new"]) < int(r["stored"]))
    save("timing-pixels.svg", w.x(8) + 14, y + 44, w.b, "Eight clocks from the simulation. A pixel outside the triangle takes one clock. A pixel inside takes two, because the depth buffer answers one clock later. It is only drawn if it is nearer than the stored depth.", OUT)

def flush_waves():
    rows = load("tile2.txt"); t = [rows[c] for c in range(139028, 139036)]
    assert [r["state"] for r in t] == ["FETCH"] + ["FLUSH"] * 7
    w = Waves(8, 104, 138, 30); w.numbers(); w.clock()
    w.bus("state", [(0, 0, "FETCH", "#ffffff", INK), (1, 7, "FLUSH", "#fdeee6", INK)])
    w.bus("n", [(a, z, v, "#ffffff", INK) for a, z, v in groups([r["n"] for r in t])])
    cells = []
    for i, r in enumerate(t):
        if i < 2: cells.append((i, i, "", PANEL, SOFT)); continue
        c = r["rgb"]; fill = "#" + "".join(k * 2 for k in c); cells.append((i, i, c, fill, "#ffffff" if int(c[1], 16) < 8 else INK))
    w.bus("rgb_out", cells)
    w.bit("flush_we", [int(r["we"]) for r in t], TILES)
    w.bus("x, y", [(i, i, f'{r["x"]}, {r["y"]}' if i > 1 else "", "#ffffff" if i > 1 else PANEL, INK if i > 1 else SOFT) for i, r in enumerate(t)])
    # pixel n leaves one clock after it was asked for
    y0 = 30 + 20 + 10 + 24 + 10 + 24
    for i in range(1, 7):
        assert int(t[i+1]["x"]) == 48 + int(t[i]["n"]) and t[i+1]["we"] == "1"
        w.b += path([(w.x(i) + 78, y0 + 1), (w.x(i+1) + 24, y0 + 10)], TILES, 1.8)
    save("timing-flush.svg", w.x(8) + 14, w.y + 4, w.b, "The start of FLUSH in the simulation. n asks for a pixel, and its colour comes out of the tile memory one clock later. So flush_we and the position are one clock late as well.", OUT)

# ---------------------------------------------------------------- 4. how long a picture takes
def results(name="results.txt"):
    s = collections.defaultdict(list)
    for l in open(R / name):
        p = l.split(); s[(p[1], int(p[4]))].append(int(p[5]))
    return {k: sum(v) / len(v) / 52500 for k, v in s.items()}

def chart(board=None):
    ms = results(); W, H, top, bottom = 1000, 392, 62, 336
    y = lambda v: bottom - (bottom - top) * v / 40
    b = ""
    for left, kind, title, sub in ((62, "big", "Big cubes", "every cube keeps its size"), (556, "small", "Small cubes", "from 10 cubes on, each one gets smaller")):
        x = lambda n: left + n * 3.62
        right = x(78)
        b += text(left, 22, title, 17, "start", weight=700) + text(left, 42, sub, 14, "start", SOFT)
        for v in (0, 10, 20, 30, 40):
            b += line(left, y(v), right, y(v), GRID, 1) + text(left - 8, y(v) + 5, v, 13, "end", SOFT)
        for v, s in ((16.67, "16.7 ms = 60 FPS"), (33.33, "33.3 ms = 30 FPS")):
            b += line(left, y(v), right, y(v), SOFT, 1.2, "5 4") + text(left + 4, y(v) - 5, s, 13, "start", SOFT)
        for n in (0, 20, 40, 60, 80): b += text(x(n), bottom + 18, n, 13, fill=SOFT)
        b += text((left + right)/2, bottom + 40, "number of cubes", 14, fill=SOFT)
        counts = [n for n in (1, 5, 10, 20, 30, 40, 50, 60, 70, 76)]
        for g, colour, name in ((0, BASIC, "Basic"), (1, TILES, "Tiles"), (2, SORTER, "Tiles + sorter")):
            pts = [(x(n), y(ms[(f"{kind}_{n}_text", g)])) for n in counts]
            b += f'<polyline points="{" ".join(f"{a:.1f},{c:.1f}" for a, c in pts)}" fill="none" stroke="{colour}" stroke-width="2.4" stroke-linejoin="round"/>'
            for n, v in (board or {}).get((kind, g), []):
                b += f'<circle cx="{x(n):.1f}" cy="{y(v):.1f}" r="5.5" fill="{colour}" stroke="#ffffff" stroke-width="2"/>'
            ex, ey = pts[-1]
            dy = {("small", 0): 12, ("small", 2): -4}.get((kind, g), 5)
            b += rect(ex + 12, ey + dy - 7, 14, 4, colour) + text(ex + 32, ey + dy, name, 14.5, "start", weight=700)
    b += text(18, (top + bottom)/2, "milliseconds per picture", 14, fill=SOFT, rotate=-90)
    save("speed.svg", W, H, b, "Time per picture over the number of cubes, for the three versions. With big cubes, the version with the sorter is fastest from 13 cubes on. With small cubes, the basic version is fastest.", OUT)

# ---------------------------------------------------------------- 5. the same with the pictures in DRAM
def overview_dram():
    b = rect(8, 8, 884, 246, PANEL, GRID, 12) + text(22, 31, "PYNQ-Z1 board", 15, "start", SOFT)
    b += rect(20, 42, 150, 126, "#ffffff", GRID, 10, 1.5, "5 4") + rect(206, 42, 674, 126, "#ffffff", GRID, 10, 1.5, "5 4")
    b += text(32, 62, "processor", 14.5, "start", SOFT) + text(218, 62, "FPGA", 14.5, "start", SOFT)
    def box(x, w, title, lines, colour=INK):
        s = rect(x, 72, w, 84, "#ffffff", colour, 8, 2) + text(x + w/2, 96, title, 17, weight=700, fill=colour)
        for i, l in enumerate(lines): s += text(x + w/2, 119 + 20*i, l, 14.5, fill=INK)
        return s
    b += box(30, 130, "Arm", ["C++: turns cubes,", "finds the corners"])
    b += box(218, 112, "Triangle list", ["up to 1,024", "triangles"])
    b += box(356, 104, "GPU", ["3 versions", "52.5 MHz"], BASIC)
    b += box(482, 122, "DRAM writer", ["two queues,", "52.5 MHz"], BASIC)
    b += box(626, 122, "DRAM reader", ["one row ahead,", "25.2 MHz"])
    b += box(772, 98, "HDMI", ["640 x 480,", "60 Hz"])
    b += rect(482, 194, 266, 50, "#ffffff", INK, 8, 2) + text(615, 215, "DRAM, 512 MB", 17, weight=700) + text(615, 235, "two pictures, 320 x 240 pixels", 14.5)
    b += rect(912, 72, 80, 84, "#ffffff", INK, 6, 2) + text(952, 120, "Monitor", 17, weight=700)
    for x1, x2 in ((160, 218), (330, 356), (460, 482), (748, 772), (870, 912)): b += path([(x1, 114), (x2, 114)])
    b += path([(543, 156), (543, 194)]) + path([(687, 194), (687, 156)])
    b += text(189, 104, "AXI bus", 13, fill=SOFT)
    b += path([(482, 219), (408, 219), (408, 156)], SOFT, 1.6, dash="5 4", round_=10)
    b += text(396, 209, "stored depths, only", 14, "end", SOFT) + text(396, 227, "for the basic version", 14, "end", SOFT)
    save("overview-dram.svg", 1000, 262, b, "The Arm processor sends a list of triangles to the FPGA. The GPU draws them, and the DRAM writer sends the pixels to one of two pictures in the DRAM. The DRAM reader gets the other one back for the monitor.", OUT)

def waiting():
    rows = collections.defaultdict(list)                       # what the basic version does in every clock, from tb_dram.sv
    for l in open(WAVES / "depths.txt"):
        p = l.split(); rows[p[0]].append((p[2], p[3] + " " + p[4], p[5] == "we=1"))
    n = next(i for i in range(len(rows["B"])) if all(rows["B"][i + k][0] == ("DEPTH" if k % 2 else "TEST") and rows["B"][i + k][2] == bool(k % 2) for k in range(18)))
    block = rows["B"][n:n+18]; first = [pixel for _, pixel, _ in rows["D"]].index(block[0][1]); dram = rows["D"][first:first+18]
    assert [s for s, _, _ in dram] == ["TEST"] + ["WAIT"] * 15 + ["DEPTH", "COLOUR"] and len({p for _, p, _ in dram}) == 1 and len({p for _, p, _ in block}) == 9
    w = Waves(18, 49, 104, 30); w.numbers()
    tint = {"TEST": "#eaf2fc", "DEPTH": "#c8def8", "COLOUR": "#c8def8"}
    def pixels(marks):
        for a, z, s in marks: w.b += line(w.x(a) + 4, w.y - 3, w.x(z + 1) - 4, w.y - 3, SOFT, 1.5) + text((w.x(a) + w.x(z + 1))/2, w.y + 14, s, 14)
        w.y += 32
    w.b += text(92, w.y + 17, "block RAM", 15, "end", weight=700)
    w.bus("", [(i, i, s, tint[s], INK) for i, (s, _, _) in enumerate(block)], size=12); pixels([(2*k, 2*k + 1, f"pixel {k + 1}") for k in range(9)])
    w.b += text(92, w.y + 17, "DRAM", 15, "end", weight=700)
    w.bus("", [(0, 0, "TEST", tint["TEST"], INK), (1, 15, "WAIT: 15 clocks until the stored depth arrives", PANEL, INK), (16, 16, "DEPTH", tint["DEPTH"], INK), (17, 17, "COLOUR", tint["COLOUR"], INK)], size=12)
    pixels([(0, 17, "pixel 1")])
    save("timing-dram.svg", w.x(18) + 8, w.y - 8, w.b, "18 clocks of the basic version from the simulation. With the depth buffer in block RAM, it draws 9 pixels. With the depth buffer in DRAM, it draws one, because it waits 15 clocks for the stored depth.", OUT)

def chart_dram(block, dram):
    """block RAM on the left and DRAM on the right, with the same scale"""
    W, H, top, bottom = 1000, 352, 56, 296
    y = lambda v: bottom - (bottom - top) * v / 70
    b = ""
    for left, ms, board, title, sub in ((62, results(), block, "Pictures in block RAM", "every answer comes after one clock"),
                                        (548, results("results_dram.txt"), dram, "Pictures in DRAM", "the basic version waits 15 clocks for every depth")):
        x = lambda n: left + n * 3.5
        b += text(left, 20, title, 17, "start", weight=700) + text(left, 40, sub, 14, "start", SOFT)
        b += line(left, y(0), x(72), y(0), SOFT, 1) + line(left, y(0), left, y(70), GRID, 1)
        for v in (0, 20, 40, 60): b += line(left - 5, y(v), left, y(v), SOFT, 1) + text(left - 9, y(v) + 5, v, 13, "end", SOFT)
        for v, s in ((16.67, "60 FPS"), (33.33, "30 FPS")): b += line(left, y(v), x(72), y(v), SOFT, 1.2, "5 4") + text(left + 5, y(v) - 5, s, 13, "start", SOFT)
        for n in (0, 10, 20, 30, 40, 50, 60, 70): b += text(x(n), bottom + 18, n, 13, fill=SOFT)
        b += text((left + x(72))/2, bottom + 39, "number of big cubes", 14, fill=SOFT)
        for g, colour, name in ((0, BASIC, "Basic"), (1, TILES, "Tiles"), (2, SORTER, "Tiles + sorter")):
            pts = [(x(n), y(ms[(f"big_{n}_text", g)])) for n in (1, 5, 10, 20, 30, 40, 50, 60, 70)]
            b += f'<polyline points="{" ".join(f"{a:.1f},{c:.1f}" for a, c in pts)}" fill="none" stroke="{colour}" stroke-width="2.4" stroke-linejoin="round"/>'
            for n, v in board[("big", g)]: b += f'<circle cx="{x(n):.1f}" cy="{y(v):.1f}" r="5.5" fill="{colour}" stroke="#ffffff" stroke-width="2"/>'
            ey = pts[-1][1]; last = dict(board[("big", g)])[70]
            b += rect(x(72) + 8, ey - 2, 14, 4, colour) + text(x(72) + 28, ey + 5, f'<tspan font-weight="700">{name}</tspan> {last:.1f} ms', 14.5, "start")
    b += text(18, (top + bottom)/2, "milliseconds per picture", 14, fill=SOFT, rotate=-90)
    save("speed-dram.svg", W, H, b, "Time per picture over the number of big cubes, on the left with block RAM and on the right with DRAM. The version with tiles and the version with tiles and the sorter are the same in both. The basic version is three times slower with DRAM.", OUT)

if __name__ == "__main__":
    from measured import read, dots
    block, dram = (dots(read(R / name)) for name in ("measured.txt", "measured_dram.txt"))
    if WAVES.exists(): pixel_waves(); flush_waves(); waiting()     # the recordings are too big to keep, so simulate.sh makes them again
    overview(); states(); chart(block)
    overview_dram(); chart_dram(block, dram)
