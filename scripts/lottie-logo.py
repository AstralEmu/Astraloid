#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""Build the welcome animation of the setup wizard from the logo.

Usage: lottie-logo.py <logo.svg> <output.json>

Same canvas and pulse as the LineageOS animation (512x260, 2.5 s), with the logo
embedded as a picture. Needs rsvg-convert; the result is committed, so the build
does not need it.
"""

import base64
import json
import subprocess
import sys

WIDTH, HEIGHT, FPS, FRAMES = 512, 260, 60, 150
# Rendered larger than shown, so it stays sharp when the view scales the canvas up.
PICTURE = 1024
LOGO = 220


def pulse(rest: list[float], peak: list[float]) -> dict[str, object]:
    ease = {"o": {"x": [0.33], "y": [0]}, "i": {"x": [0.67], "y": [1]}}
    return {
        "a": 1,
        "k": [
            {"t": 0, "s": rest, **ease},
            {"t": FRAMES // 2, "s": peak, **ease},
            {"t": FRAMES, "s": rest},
        ],
    }


def main(svg: str, out: str) -> None:
    png = subprocess.run(
        ["rsvg-convert", "-w", str(PICTURE), "-h", str(PICTURE), "-a", svg],
        check=True,
        capture_output=True,
    ).stdout
    scale = 100 * LOGO / PICTURE
    animation: dict[str, object] = {
        "v": "5.7.0",
        "fr": FPS,
        "ip": 0,
        "op": FRAMES,
        "w": WIDTH,
        "h": HEIGHT,
        "nm": "astraloid_welcome",
        "ddd": 0,
        "assets": [
            {
                "id": "logo",
                "w": PICTURE,
                "h": PICTURE,
                "u": "",
                "e": 1,
                "p": "data:image/png;base64," + base64.b64encode(png).decode("ascii"),
            }
        ],
        "layers": [
            {
                "ddd": 0,
                "ind": 1,
                "ty": 2,
                "nm": "logo",
                "refId": "logo",
                "sr": 1,
                "ip": 0,
                "op": FRAMES,
                "st": 0,
                "bm": 0,
                "ks": {
                    "o": pulse([100.0], [90.0]),
                    "r": {"a": 0, "k": 0},
                    "p": {"a": 0, "k": [WIDTH / 2, HEIGHT / 2, 0]},
                    "a": {"a": 0, "k": [PICTURE / 2, PICTURE / 2, 0]},
                    "s": pulse([scale, scale, 100.0], [scale * 1.04, scale * 1.04, 100.0]),
                },
            }
        ],
    }
    with open(out, "w", encoding="ascii") as handle:
        json.dump(animation, handle, separators=(",", ":"))
        handle.write("\n")


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    main(sys.argv[1], sys.argv[2])
