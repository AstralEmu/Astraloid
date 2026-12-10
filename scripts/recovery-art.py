#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""Draw the Astraloid recovery pictures from the LineageOS ones (Apache-2.0).

Usage: recovery-art.py <bootable/recovery of a synced tree> <logo.svg> <output dir>

The background stays black. The LineageOS purple becomes midnight blue (primary),
its pink becomes the yellow of the logo (secondary), and every LineageOS mark,
install animation included, becomes the Astraloid logo. Needs Pillow and
rsvg-convert; the results are committed, so the build needs neither.
"""

import colorsys
import functools
import io
import math
import pathlib
import subprocess
import sys

from PIL import Image

PRIMARY = (0x3D, 0x56, 0xC4)
SECONDARY = (0xF2, 0xD9, 0x74)


def accents(pixel: tuple[int, ...]) -> tuple[int, ...]:
    hue, saturation, value = colorsys.rgb_to_hsv(*(channel / 255 for channel in pixel))
    if saturation > 0.2 and 0.65 < hue < 0.95:
        color = PRIMARY if hue < 0.76 else SECONDARY
        return tuple(int(channel * value) for channel in color)
    return pixel


def fade(factor: float, alpha: int) -> int:
    """Scale one alpha value; a named function keeps the loop variable out of a closure."""
    return int(alpha * factor)


def recolored(path: pathlib.Path) -> Image.Image:
    image = Image.open(path).convert("RGB")
    image.putdata([accents(pixel) for pixel in image.get_flattened_data()])
    return image


def render(logo: str, size: int) -> Image.Image:
    png = subprocess.run(
        ["rsvg-convert", "-w", str(size), "-h", str(size), logo],
        check=True,
        capture_output=True,
    ).stdout
    return Image.open(io.BytesIO(png)).convert("RGBA")


def stamp(image: Image.Image, mark: Image.Image) -> None:
    image.paste(
        mark,
        ((image.width - mark.width) // 2, (image.height - mark.height) // 2),
        mark,
    )


def main(recovery: str, logo: str, output: str) -> None:
    for source in sorted(pathlib.Path(recovery).glob("res-*dpi/images")):
        target = pathlib.Path(output) / source.parent.name
        target.mkdir(parents=True, exist_ok=True)
        for name in ("logo_image.png", "logo_image_switch.png", "fastbootd.png"):
            # fastbootd keeps its own orange, which tells the two modes apart.
            image = recolored(source / name)
            width, height = image.size
            # The LineageOS mark sits in the middle of the pill.
            image.paste(
                (0, 0, 0),
                (width * 36 // 100, height * 39 // 100, width * 64 // 100, height * 61 // 100),
            )
            stamp(image, render(logo, height * 36 // 100))
            image.save(target / name, optimize=True)
        # Install animation: the logo breathes, one period over all the frames.
        frames = sorted(source.glob("loop*.png"))
        for index, frame in enumerate(frames):
            with Image.open(frame) as upstream:
                canvas = Image.new("RGB", upstream.size, (0, 0, 0))
            phase = (1 - math.cos(2 * math.pi * index / len(frames))) / 2
            mark = render(logo, int(canvas.width * (0.40 + 0.08 * phase)))
            mark.putalpha(mark.getchannel("A").point(functools.partial(fade, 0.65 + 0.35 * phase)))
            stamp(canvas, mark)
            canvas.quantize(64).save(target / frame.name, optimize=True)


if __name__ == "__main__":
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    main(*sys.argv[1:])
