"""Make the comparison video: both GPUs draw the same spinning cubes, side by side.

First comes one full turn. Each side shows the newest picture its GPU has finished, so the one that
needs longer for a frame moves less smoothly. After that, a single frame is shown in slow motion.
Usage: python scripts/video_compare.py build/compare
"""
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont

from check_gpu import read_pixels
from check_rasteriser import HEIGHT, WIDTH
from make_cube import FPS, SECONDS
from to_video import SCALE, write_video

# How many clocks a GPU waits for each trip. In the simulation the big memory answers right away,
# but DRAM is slower. On a Zynq-7000, the kind of chip on the PYNQ-Z1, single accesses to DRAM were
# measured 36 clocks apart at 150 MHz. That's 240 ns, or 24 clocks at 100 MHz. It's on page 24 of
# https://indico.ictp.it/event/8342/session/18/contribution/112/material/slides/0.pdf
WAIT = 24
CLOCKS_PER_SECOND = 100_000_000

SLOW = 60          # the slow-motion frame, the same number as in tb_compare.sv
SLOWDOWN = 110     # how much slower than real it's shown
HOLD = 2           # seconds to look at the end result

NAMES = ("Without tiles", "gpu.sv, one triangle at a time"), ("With tiles", "tile_gpu.sv, one tile at a time")
MEMORIES = ("Depth buffer", "#338ced"), ("Framebuffer", "#e76624"), ("Triangle list", "#00a888")
SURFACE, TEXT, QUIET, UNWRITTEN = "#191919", "#efefef", "#9c9c9c", 0x38

# Where everything goes, in pixels. Each side is as wide as one picture.
SIDE, TALL = WIDTH * SCALE, HEIGHT * SCALE
TOP, MARGIN = 88, 40
SIZE = 2 * SIDE, 1080
BAR = SIDE - 2 * MARGIN


def font(size, bold=False):
    return ImageFont.truetype("/System/Library/Fonts/HelveticaNeue.ttc", size, index=int(bold))


BIG, MEDIUM, SMALL = font(46, bold=True), font(28), font(26)


def enlarge(pixels):
    """One frame as a large picture. Pixels that haven't been written yet are -1, and become grey."""
    image = np.stack([pixels >> 8 & 15, pixels >> 4 & 15, pixels & 15], axis=2) * 17
    image[pixels < 0] = UNWRITTEN
    return Image.fromarray(image.astype(np.uint8)).resize((SIDE, TALL), Image.Resampling.NEAREST)


def compose(sides, caption, most):
    """One frame of the video. Each side is: its pixels, the text in the corner, its trips to each
    of the three memories, and a label. A bar for the most trips is as wide as the picture."""
    image = Image.new("RGB", SIZE, SURFACE)
    pen = ImageDraw.Draw(image)
    for (name, detail), left, (pixels, corner, trips, label) in zip(NAMES, (0, SIDE), sides):
        image.paste(enlarge(pixels), (left, TOP))
        left += MARGIN
        pen.text((left, 60), name, TEXT, BIG, anchor="ls")
        pen.text((left + BIG.getlength(name) + 18, 60), detail, QUIET, MEDIUM, anchor="ls")
        pen.text((left + BAR, 60), corner, TEXT, BIG, anchor="rs")
        total = f"{sum(trips):,}"
        pen.text((left, 868), total, TEXT, BIG, anchor="ls")
        pen.text((left + BIG.getlength(total) + 18, 868), label, QUIET, MEDIUM, anchor="ls")

        bar_x, legend_x = left, left
        for (memory, colour), count in zip(MEMORIES, trips):
            width = count / most * BAR
            if width >= 6:   # with a gap of 4 pixels after each part
                pen.rectangle((bar_x, 894, bar_x + width - 5, 941), colour)
            bar_x += width
            pen.rectangle((legend_x, 966, legend_x + 19, 985), colour)
            pen.text((legend_x + 30, 985), memory, QUIET, SMALL, anchor="ls")
            legend_x += 30 + SMALL.getlength(memory + " ")
            pen.text((legend_x, 985), f"{count:,}", TEXT, SMALL, anchor="ls")
            legend_x += SMALL.getlength("000,000") + 34
    pen.line((SIDE, 0, SIDE, 1000), "#383838", 2)
    pen.text((SIZE[0] / 2, 1048), caption, QUIET, SMALL, anchor="ms")
    return image


def newest_finished(seconds):
    """The number of the frame on the screen, for every frame of the video. The GPU always starts on
    the scene as it is at that moment, and shows it when it's done. seconds is how long each takes."""
    now, finished = -SECONDS, []   # start one turn early, so there's a picture from the beginning
    while now < SECONDS:
        frame = int(now * FPS) % len(seconds)
        now += seconds[frame]
        finished.append((now, frame))
    times, frames = np.array(finished).T
    return frames[np.searchsorted(times, np.arange(FPS * SECONDS) / FPS, side="right") - 1].astype(int)


def one_turn(folder, seconds, trips):
    """The cubes spinning, at the speed each GPU manages."""
    pictures = [read_pixels(folder / f"frame_{i:04d}.hex").astype(np.int16) for i in range(len(trips))]
    shown = [newest_finished(seconds[:, gpu]) for gpu in (0, 1)]
    speeds = [f"{round(1 / seconds[:, gpu].mean())} fps" for gpu in (0, 1)]
    for i in range(FPS * SECONDS):
        if i % 30 == 0:   # new numbers twice a second, so you can read them
            counts = [trips[shown[gpu][i], gpu] for gpu in (0, 1)]
        yield compose([(pictures[shown[gpu][i]], speeds[gpu], counts[gpu], "memory trips per frame") for gpu in (0, 1)],
                      f"Simulated at 100 MHz, with the same memory for both: every trip takes {WAIT * 10} ns",
                      trips.sum(axis=2).max())


def one_frame(folder, seconds, trips):
    """A single frame in slow motion, with every pixel appearing when it's written to the framebuffer."""
    writes = [np.loadtxt(folder / f"slow_{gpu}.txt", dtype=int) for gpu in (0, 1)]
    times = [(w[:, 0] + WAIT * w[:, 1:4].sum(axis=1)) / CLOCKS_PER_SECOND for w in writes]
    pixels = [np.full((HEIGHT, WIDTH), -1) for gpu in (0, 1)]
    done = [0, 0]
    for i in range(int((seconds[SLOW].max() * SLOWDOWN + HOLD) * FPS)):
        now, sides = i / FPS / SLOWDOWN, []
        for gpu in (0, 1):
            until = np.searchsorted(times[gpu], now, side="right")
            new = writes[gpu][done[gpu]:until]
            pixels[gpu].flat[new[:, 4]] = new[:, 5]
            done[gpu] = until
            if now >= seconds[SLOW, gpu]:
                clock, counts, label = seconds[SLOW, gpu], trips[SLOW, gpu], "memory trips, finished"
            else:
                clock, label = now, "memory trips so far"
                counts = writes[gpu][until - 1][[2, 1, 3]] if until else (0, 0, 0)
            sides.append((pixels[gpu], f"{clock * 1000:.1f} ms", counts, label))
        yield compose(sides, f"One frame, {SLOWDOWN} times slower. Grey pixels haven't been written yet.",
                      trips.sum(axis=2).max())


def main():
    folder = Path(sys.argv[1])
    # The columns of trips.txt are: frame, GPU, clocks, colours, depths, triangles
    table = np.loadtxt(folder / "trips.txt", dtype=int).reshape(-1, 2, 6)
    trips = table[:, :, [4, 3, 5]]   # in the order of MEMORIES
    seconds = (table[:, :, 2] + WAIT * trips.sum(axis=2)) / CLOCKS_PER_SECOND

    images = (image for part in (one_turn, one_frame) for image in part(folder, seconds, trips))
    write_video(folder / "basic_vs_tiles_60fps.mp4", (image.tobytes("raw", "BGRX") for image in images), *SIZE, FPS)


if __name__ == "__main__":
    main()
