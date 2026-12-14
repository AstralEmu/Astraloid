#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""Write each app of the emulation pack as <id>.json, the layout of Obtainium's app_data."""

import json
import os
import re
import shutil
import sys

# Also keeps the name safe as a file name and as a word of PRODUCT_COPY_FILES.
APP_ID = re.compile(r"[A-Za-z0-9_][A-Za-z0-9._-]*")


def split(pack: str, destination: str) -> int:
    with open(pack, encoding="utf-8") as stream:
        apps = json.load(stream)["apps"]
    entries: dict[str, object] = {}
    for app in apps:
        identifier = app["id"]
        if not isinstance(identifier, str) or not APP_ID.fullmatch(identifier):
            raise ValueError(f"unsafe app id in {pack}: {identifier!r}")
        entries.setdefault(identifier, app)
    if not entries:
        raise ValueError(f"no app in {pack}")
    shutil.rmtree(destination, ignore_errors=True)
    os.makedirs(destination)
    for identifier, app in entries.items():
        with open(os.path.join(destination, identifier + ".json"), "w", encoding="utf-8") as stream:
            json.dump(app, stream)
    return len(entries)


def main(argv: list[str]) -> int:
    if len(argv) != 3:
        sys.stderr.write(f"usage: {os.path.basename(argv[0])} <pack.json> <directory>\n")
        return 2
    try:
        count = split(argv[1], argv[2])
    except (OSError, ValueError, KeyError, TypeError) as error:
        sys.stderr.write(f"error: {error}\n")
        return 1
    print(f"emulation pack: {count} app entries")
    return 0


if __name__ == "__main__":  # pragma: no cover
    sys.exit(main(sys.argv))
