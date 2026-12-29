"""Straightens a photo of the monitor. It gets the rough corners of the black frame, finds its outer edges near them, and
turns that into a rectangle. Only perspective and cropping, the colours stay. Usage: see CORNERS, then
python straighten.py <folder> <number of the photo>"""
import sys
import numpy as np
from PIL import Image, ImageOps

# rough corners in the photo: top left, top right, bottom right, bottom left
CORNERS = {2342: [(263, 126), (3702, 242), (3658, 2215), (250, 2266)], 2343: [(127, 63), (3731, 108), (3775, 2179), (222, 2268)],
           2344: [(304, 76), (3781, 133), (3845, 2179), (279, 2261)], 2345: [(241, 70), (3724, 139), (3769, 2198), (184, 2268)],
           2346: [(245, 54), (3534, 147), (3534, 2046), (205, 2096)], 2347: [(308, 90), (3628, 140), (3655, 2070), (296, 2167)],
           2348: [(281, 94), (3617, 225), (3662, 2149), (214, 2262)], 2349: [(307, 140), (3625, 238), (3681, 2157), (256, 2230)],
           2355: [(128, 62), (3853, 90), (3830, 2215), (200, 2262)], 2356: [(178, 46), (3633, 150), (3660, 2115), (222, 2255)],
           2357: [(258, 8), (3857, 146), (3862, 2190), (334, 2262)]}

def edge(g, p, q):
    """the line near p to q where it gets dark towards the inside (the inside is on the right when you walk from p to q)"""
    p, q = np.array(p, float), np.array(q, float); d = (q - p) / np.hypot(*(q - p)); n = np.array([-d[1], d[0]]); pts = []
    reach, win = 60, 9
    for t in np.linspace(0.07, 0.93, 90):
        m = p + t * (q - p); prof = []
        for k in range(-reach - win, reach + win + 1):
            v = [g[int(round(y)), int(round(x))] if 0 <= x < g.shape[1]-1 and 0 <= y < g.shape[0]-1 else np.nan for x, y in (m + k*n + j*d for j in (-6, -3, 0, 3, 6))]
            prof.append(np.nan if np.isnan(v).any() else np.mean(v))
        prof = np.array(prof); score = np.array([prof[i-win:i].mean() - prof[i:i+win].mean() for i in range(win, len(prof) - win)])
        if np.isfinite(score).any() and np.nanmax(score) > 18: pts.append(m + (int(np.nanargmax(score)) - reach) * n)
    pts = np.array(pts); along = (pts - p) @ d; off = (pts - p) @ n; rng = np.random.default_rng(1); best = np.zeros(len(pts), bool)
    for _ in range(800):
        i, j = rng.choice(len(pts), 2, replace=False)
        if abs(along[i] - along[j]) < 300: continue
        a = (off[i] - off[j]) / (along[i] - along[j]); ok = np.abs(off - a * (along - along[i]) - off[i]) < 4
        if ok.sum() > best.sum(): best = ok
    a, b = np.polyfit(along[best], off[best], 1); return p + b * n, d + a * n, best.sum(), len(pts)

def cross(e, f):
    s = np.linalg.solve(np.array([e[1], -f[1]]).T, f[0] - e[0]); return tuple(e[0] + s[0] * e[1])

def warp(im, c, size):
    W, H = size; A, y = [], []
    for (u, v), (px, py) in zip([(0, 0), (W, 0), (W, H), (0, H)], c):
        A += [[u, v, 1, 0, 0, 0, -px*u, -px*v], [0, 0, 0, u, v, 1, -py*u, -py*v]]; y += [px, py]
    return im.transform(size, Image.PERSPECTIVE, np.linalg.solve(np.array(A), np.array(y)), Image.BICUBIC)

if __name__ == "__main__":
    n = int(sys.argv[2]); im = ImageOps.exif_transpose(Image.open(f"{sys.argv[1]}/IMG_{n}.jpg")).convert("RGB"); g = np.asarray(im.convert("L"), float); r = CORNERS[n]
    e = [edge(g, r[i], r[(i + 1) % 4]) for i in range(4)]                  # top, right, bottom, left
    c = [cross(e[3], e[0]), cross(e[0], e[1]), cross(e[1], e[2]), cross(e[2], e[3])]
    side = lambda a, b: float(np.hypot(c[a][0]-c[b][0], c[a][1]-c[b][1]))
    print(n, [tuple(int(round(v)) for v in p) for p in c], "edges", [f"{x[2]}/{x[3]}" for x in e], "ratio %.3f" % ((side(0,1)+side(3,2)) / (side(0,3)+side(1,2))))
    warp(im, c, (1280, 752)).save(f"{sys.argv[1]}/flat_{n}.png")
