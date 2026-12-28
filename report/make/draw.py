"""Small helpers for drawing SVG files that also look right on GitHub: a white background and fixed colours."""
import math
from pathlib import Path

INK, SOFT, GRID, PANEL = "#191919", "#666666", "#d9d9d9", "#f5f5f3"
BASIC, TILES, SORTER = "#257de0", "#f47230", "#00b894"          # one colour for each version, everywhere
SANS, MONO = "Helvetica, Arial, sans-serif", "Menlo, Consolas, monospace"

def text(x, y, s, size=16, anchor="middle", fill=INK, mono=False, weight=None, rotate=None):
    w = f' font-weight="{weight}"' if weight else ""
    r = f' transform="rotate({rotate} {x:g} {y:g})"' if rotate else ""
    return f'<text x="{x:g}" y="{y:g}" font-family="{MONO if mono else SANS}" font-size="{size}" text-anchor="{anchor}" fill="{fill}"{w}{r}>{s}</text>'

def rect(x, y, w, h, fill="none", stroke="none", r=0, sw=1.5, dash=None, opacity=None):
    d = f' stroke-dasharray="{dash}"' if dash else ""
    o = f' opacity="{opacity}"' if opacity else ""
    return f'<rect x="{x:g}" y="{y:g}" width="{w:g}" height="{h:g}" rx="{r}" fill="{fill}" stroke="{stroke}" stroke-width="{sw}"{d}{o}/>'

def line(x1, y1, x2, y2, stroke=INK, sw=1.5, dash=None):
    d = f' stroke-dasharray="{dash}"' if dash else ""
    return f'<line x1="{x1:g}" y1="{y1:g}" x2="{x2:g}" y2="{y2:g}" stroke="{stroke}" stroke-width="{sw}"{d}/>'

def path(points, stroke=INK, sw=1.8, head=True, dash=None, round_=8):
    """Straight pieces with slightly round corners, and an arrow head at the end."""
    d = f"M{points[0][0]:g},{points[0][1]:g}"
    last = points[-1]
    if head:                                   # stop the line a bit before the tip
        a = math.atan2(points[-1][1] - points[-2][1], points[-1][0] - points[-2][0])
        last = (points[-1][0] - 8 * math.cos(a), points[-1][1] - 8 * math.sin(a))
    for i in range(1, len(points) - 1):
        (px, py), (cx, cy), (nx, ny) = points[i-1], points[i], points[i+1]
        l1, l2 = math.hypot(px-cx, py-cy), math.hypot(nx-cx, ny-cy); k = min(round_, l1/2, l2/2)
        d += f" L{cx + (px-cx)/l1*k:g},{cy + (py-cy)/l1*k:g} Q{cx:g},{cy:g} {cx + (nx-cx)/l2*k:g},{cy + (ny-cy)/l2*k:g}"
    d += f" L{last[0]:g},{last[1]:g}"
    da = f' stroke-dasharray="{dash}"' if dash else ""
    s = f'<path d="{d}" fill="none" stroke="{stroke}" stroke-width="{sw}"{da}/>'
    if head:
        x2, y2 = points[-1]; bx, by = x2 - 10 * math.cos(a), y2 - 10 * math.sin(a); px, py = -math.sin(a) * 5, math.cos(a) * 5
        s += f'<polygon points="{x2:g},{y2:g} {bx+px:.1f},{by+py:.1f} {bx-px:.1f},{by-py:.1f}" fill="{stroke}"/>'
    return s

def save(name, w, h, body, label, folder):
    s = (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {w:g} {h:g}" width="{w:g}" height="{h:g}" role="img" aria-label="{label}">'
         f'<rect width="100%" height="100%" fill="#ffffff"/>{body}</svg>\n')
    Path(folder, name).write_text(s)
