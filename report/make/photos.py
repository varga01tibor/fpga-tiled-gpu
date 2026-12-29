"""Builds the photo figures: images/setup.jpg (board and monitor), images/photos.jpg (six scenes with block RAM) and
images/photos-dram.jpg (70 big cubes with block RAM and with DRAM). No location data gets in."""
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
# Six photos in two rows: the three versions next to each other. The strip under the screen is cut off
W, h, GAP, TOP = 760, 416, 18, 66; font = ImageFont.truetype("/System/Library/Fonts/Helvetica.ttc", 37, index=1)
def six(numbers, name, rows=()):
    left = 66 if rows else 0                # room for the names of the rows
    s = Image.new("RGB", (left + 3*W + 2*GAP, TOP + 2*h + GAP), "white"); d = ImageDraw.Draw(s)
    for k, title in enumerate(("Basic", "Tiles", "Tiles + sorter")): d.text((left + k*(W + GAP) + W/2, 30), title, font=font, fill=(25, 25, 25), anchor="mm")
    for k, title in enumerate(rows):
        t = Image.new("RGB", (h, 60), "white"); ImageDraw.Draw(t).text((h/2, 30), title, font=font, fill=(25, 25, 25), anchor="mm"); s.paste(t.rotate(90, expand=True), (0, TOP + k*(h + GAP)))
    for k, n in enumerate(numbers):
        im = Image.open(f"{src}/flat_{n}.png").convert("RGB"); im = im.crop((0, 0, im.width, round(im.height * 0.931))).resize((W, h), Image.LANCZOS)
        s.paste(im, (left + k % 3 * (W + GAP), TOP + k // 3 * (h + GAP)))
    save(s, name)
six(range(2343, 2349), "photos.jpg")                                                        # small and big cubes, block RAM
six([2346, 2347, 2348, 2355, 2356, 2357], "photos-dram.jpg", ["Block RAM", "DRAM"])         # Figure 7: the same big cubes twice
