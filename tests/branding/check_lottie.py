#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""Check the generated welcome animation: canvas, single layer, embedded PNG of the stated size."""

import base64
import json
import struct
import sys

with open(sys.argv[1], encoding="ascii") as handle:
    animation = json.load(handle)
assert (animation["w"], animation["h"]) == (512, 260), (
    "canvas differs from the animation it replaces"
)
(asset,), (layer,) = animation["assets"], animation["layers"]
assert layer["refId"] == asset["id"] and asset["e"] == 1, (
    "the layer does not show the embedded picture"
)
header = (
    b"\x89PNG\r\n\x1a\n"
    + struct.pack(">I", 13)
    + b"IHDR"
    + struct.pack(">II", asset["w"], asset["h"])
)
# 24 header bytes are a whole number of base64 groups, so the encoded text is a stable prefix.
expected = "data:image/png;base64," + base64.b64encode(header).decode("ascii")
assert asset["p"].startswith(expected), "the embedded picture is not a PNG of the declared size"
