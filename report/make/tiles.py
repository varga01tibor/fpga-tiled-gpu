"""Draws Figure 4: a picture from the simulation with the tiles on top, and how many triangles the sorter put into each
tile's list. It also makes scenes.png, the four pictures in the project's README. simulate.sh draws them all.
Usage: python tiles.py <folder for the images>     (it uses a font of macOS)"""
import sys
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

R = Path(__file__).parent / "../../build/report/lists"; OUT = Path(sys.argv[1])
S, T = 3, 48                                   # every pixel three times as big, so a tile is 48 wide
W, H, GAP = 320*S, 240*S, 72
def picture(scene, times):
    v = [int(l, 16) for l in open(R / f"{scene}.hex")]
    p = Image.new("RGB", (320, 240)); p.putdata([((c >> 8)*17, ((c >> 4) & 15)*17, (c & 15)*17) for c in v])
    return p.resize((320*times, 240*times), Image.NEAREST)

four = Image.new("RGB", (4*640 + 3*30, 480), "white")
for k, scene in enumerate(("small_10_plain", "small_70_plain", "big_70_plain", "sphere_plain")): four.paste(picture(scene, 2), (k*670, 0))
four.save(OUT / "scenes.png", optimize=True)

pic = picture("small_10_plain", S)
over = Image.new("RGBA", (W, H), (0, 0, 0, 0)); d = ImageDraw.Draw(over)
for i in range(1, 20): d.line([(i*T, 0), (i*T, H)], fill=(255, 255, 255, 95), width=2)
for i in range(1, 15): d.line([(0, i*T), (W, i*T)], fill=(255, 255, 255, 95), width=2)
pic = Image.alpha_composite(pic.convert("RGBA"), over).convert("RGB")

counts = [int(l) for l in open(R / "small_10_plain.counts")]
grid = Image.new("RGB", (W, H), "white"); d = ImageDraw.Draw(grid)
font = ImageFont.truetype("/System/Library/Fonts/Helvetica.ttc", 27, index=1)
light, dark = (226, 246, 241), (0, 92, 74)      # one hue, light to dark: more triangles are darker
for i, c in enumerate(counts):
    x, y = i % 20 * T, i // 20 * T; k = (c - 1) / (max(counts) - 1) if c else 0
    fill = tuple(round(a + (b - a) * k) for a, b in zip(light, dark)) if c else (255, 255, 255)
    d.rectangle([x, y, x + T, y + T], fill=fill, outline=(205, 205, 205), width=1)
    if c: d.text((x + T/2, y + T/2 + 1), str(c), font=font, fill="white" if k > 0.45 else (25, 25, 25), anchor="mm")
d.rectangle([0, 0, W - 1, H - 1], outline=(120, 120, 120), width=2)
both = Image.new("RGB", (2*W + GAP, H), "white"); both.paste(pic, (0, 0)); both.paste(grid, (W + GAP, 0)); both.save(OUT / "tiles.png", optimize=True)
print("tiles.png", both.size, "average", sum(counts)/300, "longest", max(counts))
