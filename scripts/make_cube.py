"""Spin two cubes through each other: work out the triangles for every frame, and write one
triangle list per frame.

This is the CPU's part of the job. The GPU only ever sees the finished lists.
Usage: python scripts/make_cube.py build/cube
"""
import sys
from pathlib import Path

import numpy as np

from check_gpu import ONE, depth_steps
from check_rasteriser import HEIGHT, WIDTH

FPS = 60
SECONDS = 6            # how long one full turn takes

SIZE = 1.4             # how wide each cube is
DISTANCE = 4.0         # from the camera to the middle of the scene
ZOOM = 230             # makes everything bigger on the screen
NEAR, FAR = 2.0, 6.0   # the distances that get the smallest and the largest depth

# A cube's eight corners, numbered 0 to 7. x points right, y up and z towards the camera.
X, Y, Z = 0, 1, 2
CORNERS = np.array([(x, y, z) for x in (-0.5, 0.5) for y in (-0.5, 0.5) for z in (-0.5, 0.5)]) * SIZE

# Each face is four corner numbers, anticlockwise when you look at it from outside the cube.
# A face on the far side then comes out clockwise on the screen, so the GPU doesn't draw it.
# The last number picks one of the cube's three colours. Opposite faces share a colour,
# because you can never see both at once.
FACES = [
    (3, 1, 5, 7, 0), (6, 4, 0, 2, 0),   # front and back
    (7, 5, 4, 6, 1), (2, 0, 1, 3, 1),   # right and left
    (2, 3, 7, 6, 2), (1, 0, 4, 5, 2),   # top and bottom
]
WARM = (15, 5, 4), (15, 9, 2), (15, 14, 5)   # red, orange, yellow
COOL = (4, 9, 15), (5, 13, 6), (13, 6, 15)   # blue, green, purple
LIGHT = np.array((-0.4, 0.5, 0.77))   # the direction the light comes from, one unit long


def turn(points, degrees, a, b):
    """Turn points from axis a towards axis b."""
    c, s = np.cos(np.radians(degrees)), np.sin(np.radians(degrees))
    turned = points.copy()
    turned[:, a] = c * points[:, a] - s * points[:, b]
    turned[:, b] = s * points[:, a] + c * points[:, b]
    return turned


def spin(degrees, lean):
    """The corners of one cube in the middle of the scene, turned by some degrees."""
    points = turn(CORNERS, 45, X, Y)        # tip it onto an edge,
    points = turn(points, 30, Y, Z)         # then nearly onto a corner
    points = turn(points, degrees, Z, X)    # spin it
    return turn(points, lean, X, Y)         # lean the whole spin over


def scene_at(time):
    """Both cubes at one moment. time goes from 0 to 1, and at 1 everything is back at the start.

    They circle round each other and spin in opposite directions. The circle is wide but not deep,
    so each time they pass, one cuts through the other. They take turns to be the one in front.
    """
    angle = 2 * np.pi * time
    away = np.array([1.15 * np.cos(angle), 0, 0.3 * np.sin(angle)])
    return (spin(360 * time, 25) + away, WARM), (spin(60 - 360 * time, -25) - away, COOL)


def to_screen(corner):
    """Where a corner lands on the screen, and its depth."""
    x, y, z = corner
    distance = DISTANCE - z
    screen_x = round(WIDTH / 2 + ZOOM * x / distance)    # twice as far away looks half the size
    screen_y = round(HEIGHT / 2 - ZOOM * y / distance)   # minus, because y goes down on a screen
    # The depth uses 1/distance, because that's what changes evenly from pixel to pixel
    depth = round(1 + 65533 * (1 / NEAR - 1 / distance) / (1 / NEAR - 1 / FAR))
    if not (0 <= screen_x < WIDTH and 0 <= screen_y < HEIGHT and 1 <= depth <= 65534):
        sys.exit(f"A corner landed off the screen, at ({screen_x}, {screen_y}) with depth {depth}. "
                 "The two cubes should stay on the screen, so make them smaller or move them.")
    return screen_x, screen_y, depth


def shade(colour, a, b, c):
    """Make a face darker the more it's turned away from the light. a, b and c are its corners."""
    outwards = np.cross(b - a, c - a) / np.linalg.norm(np.cross(b - a, c - a))
    brightness = 0.35 + 0.65 * max(0, outwards @ LIGHT)
    red, green, blue = (round(channel * brightness) for channel in colour)
    return red << 8 | green << 4 | blue


def pack(a, b, c, colour):
    """One 168-bit entry of the triangle list, in the order gpu.sv unpacks it in Fetch."""
    z_right, z_down = depth_steps(a, b, c)
    word = 0
    for value, bits in ((a[0], 10), (a[1], 10), (b[0], 10), (b[1], 10), (c[0], 10), (c[1], 10),
                        (a[2] * ONE, 32), (z_right, 32), (z_down, 32), (colour, 12)):
        word = word << bits | value & ((1 << bits) - 1)
    return f"{word:042x}"


def triangles_of(corners, colours):
    """The 12 triangles of one cube, two for each face."""
    points = [to_screen(corner) for corner in corners]
    for i, j, k, l, n in FACES:
        colour = shade(colours[n], corners[i], corners[j], corners[k])
        yield points[i], points[j], points[k], colour
        yield points[i], points[k], points[l], colour


def main():
    folder = Path(sys.argv[1])
    frames = FPS * SECONDS
    with open(folder / "triangles.txt", "w") as text:
        for frame in range(frames):
            # The first cube always comes first in the list, whether it's in front or not.
            # Sorting that out is the depth buffer's job.
            triangles = [t for cube in scene_at(frame / frames) for t in triangles_of(*cube)]
            (folder / f"list_{frame:04d}.hex").write_text("".join(pack(*t) + "\n" for t in triangles))
            for a, b, c, colour in triangles:
                print(frame, *a, *b, *c, f"{colour:03x}", file=text)   # for check_cube.py
    print(f"Wrote {frames} triangle lists of {len(triangles)} triangles: "
          f"one turn in {SECONDS} seconds at {FPS} fps")


if __name__ == "__main__":
    main()
