#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""Draw the Astraloid recovery pictures from the LineageOS ones (Apache-2.0).

Usage: recovery-art.py <bootable/recovery of a synced tree> <logo.svg> <output dir>

Black becomes midnight blue, the purple accents become the logo gold and the
LineageOS mark is replaced by the Astraloid logo. Needs Pillow and rsvg-convert;
the results are committed, so the build needs neither.
"""
import colorsys
import io
import pathlib
import subprocess
import sys

from PIL import Image

NIGHT = (0x0B, 0x12, 0x30)
GOLD = (0xF2, 0xD9, 0x74)


def over_night(color):
    return tuple(n + c * (255 - n) // 255 for c, n in zip(color, NIGHT))


def gold_accents(pixel):
    hue, saturation, value = colorsys.rgb_to_hsv(*(c / 255 for c in pixel))
    if saturation > 0.2 and 0.65 < hue < 0.95:
        return tuple(int(c * value) for c in GOLD)
    return pixel


def main(recovery, logo, output):
    for source in sorted(pathlib.Path(recovery).glob("res-*dpi/images")):
        target = pathlib.Path(output) / source.parent.name
        target.mkdir(parents=True, exist_ok=True)
        for name in ("logo_image.png", "logo_image_switch.png", "fastbootd.png"):
            image = Image.open(source / name).convert("RGB")
            width, height = image.size
            if name != "fastbootd.png":
                image.putdata([gold_accents(p) for p in image.get_flattened_data()])
                # The LineageOS mark sits in the middle of the pill.
                image.paste((0, 0, 0), (width * 36 // 100, height * 39 // 100,
                                        width * 64 // 100, height * 61 // 100))
            image.putdata([over_night(p) for p in image.get_flattened_data()])
            if name != "fastbootd.png":
                size = height * 36 // 100
                png = subprocess.run(["rsvg-convert", "-w", str(size), "-h", str(size), logo],
                                     check=True, capture_output=True).stdout
                mark = Image.open(io.BytesIO(png)).convert("RGBA")
                image.paste(mark, ((width - size) // 2, (height - size) // 2), mark)
            image.save(target / name, optimize=True)


if __name__ == "__main__":
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    main(*sys.argv[1:])
