#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""Brand the pictures of a recovery source tree (standard library only).

Usage: recovery-images.py <art dir> <bootable/recovery>

A picture of <art dir>/res-*/ replaces the upstream one. Every other palette
picture (the selected back button) gets the LineageOS purple turned midnight blue.
"""
import colorsys
import pathlib
import shutil
import struct
import sys
import zlib

PRIMARY = (0x3D, 0x56, 0xC4)
SIGNATURE = b"\x89PNG\r\n\x1a\n"


def primary(color):
    hue, saturation, value = colorsys.rgb_to_hsv(*(c / 255 for c in color))
    if saturation > 0.2 and 0.65 < hue < 0.76:
        return bytes(int(c * value) for c in PRIMARY)
    return color


def recolor_palette(data):
    """Return the PNG with its purple palette entries turned midnight blue, or None."""
    if not data.startswith(SIGNATURE) or data[25] != 3:
        return None
    out, offset = [SIGNATURE], len(SIGNATURE)
    while offset < len(data):
        length = struct.unpack_from(">I", data, offset)[0]
        kind = data[offset + 4:offset + 8]
        body = data[offset + 8:offset + 8 + length]
        if kind == b"PLTE":
            body = b"".join(primary(body[i:i + 3]) for i in range(0, len(body), 3))
        out.append(struct.pack(">I", length) + kind + body + struct.pack(">I", zlib.crc32(kind + body)))
        offset += 12 + length
    return b"".join(out)


def main(art, recovery):
    art, recovery = pathlib.Path(art), pathlib.Path(recovery)
    ours = sorted(art.glob("res-*/*.png"))
    if not ours:
        sys.exit("error: no recovery picture in %s" % art)
    replaced = set()
    for picture in ours:
        target = recovery / picture.parent.name / "images" / picture.name
        if not target.is_file():
            sys.exit("error: the recovery no longer has %s" % target)
        shutil.copyfile(picture, target)
        replaced.add(target)
    for target in sorted(recovery.glob("res-*/images/*.png")):
        if target in replaced:
            continue
        recolored = recolor_palette(target.read_bytes())
        if recolored is not None:
            target.write_bytes(recolored)


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    main(*sys.argv[1:])
