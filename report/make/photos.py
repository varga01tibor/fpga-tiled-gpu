"""Builds the two photo figures: images/setup.jpg (board and monitor) and images/photos.jpg (six scenes). No location data gets in."""
import sys
from PIL import Image, ImageDraw, ImageFont, ImageOps
src, out = sys.argv[1], sys.argv[2]
load = lambda n: ImageOps.exif_transpose(Image.open(f"{src}/{n}.jpg")).convert("RGB")
def save(im, name):
    clean = Image.new("RGB", im.size); clean.paste(im); clean.save(f"{out}/{name}", quality=86, optimize=True); print(name, clean.size)
# Figure 1: the board in front of the monitor, and the board alone (turned, so that you can read it)
H = 900
a = load("IMG_2353").crop((0, 0, 3945, 2268)); a = a.resize((round(a.width * H / a.height), H), Image.LANCZOS)
b = load("extra").transpose(Image.Transpose.ROTATE_90).crop((560, 60, 3330, 2190)); b = b.resize((round(b.width * H / b.height), H), Image.LANCZOS)
s = Image.new("RGB", (a.width + 30 + b.width, H), "white"); s.paste(a, (0, 0)); s.paste(b, (a.width + 30, 0)); save(s, "setup.jpg")
# Figure 8: small and big cubes on the three versions. The strip under the screen is cut off
W, h, GAP, TOP = 760, 416, 18, 66; font = ImageFont.truetype("/System/Library/Fonts/Helvetica.ttc", 37, index=1)
s = Image.new("RGB", (3*W + 2*GAP, TOP + 2*h + GAP), "white"); d = ImageDraw.Draw(s)
for k, name in enumerate(("Basic", "Tiles", "Tiles + sorter")): d.text((k*(W + GAP) + W/2, 30), name, font=font, fill=(25, 25, 25), anchor="mm")
for k, n in enumerate(range(2343, 2349)):
    im = Image.open(f"{src}/flat_{n}.png").convert("RGB"); im = im.crop((0, 0, im.width, round(im.height * 0.931))).resize((W, h), Image.LANCZOS)
    s.paste(im, (k % 3 * (W + GAP), TOP + k // 3 * (h + GAP)))
save(s, "photos.jpg")
