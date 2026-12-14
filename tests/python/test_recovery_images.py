"""Tests of scripts/recovery-images.py."""

import runpy
import struct
import sys
import zlib
from collections.abc import Callable
from pathlib import Path
from typing import Any

import pytest

SIGNATURE = b"\x89PNG\r\n\x1a\n"


def chunk(kind: bytes, body: bytes) -> bytes:
    return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body))


def png(color_type: int, palette: bytes | None = None) -> bytes:
    header = struct.pack(">IIBBBBB", 1, 1, 8, color_type, 0, 0, 0)
    data = SIGNATURE + chunk(b"IHDR", header)
    if palette is not None:
        data += chunk(b"PLTE", palette)
    return data + chunk(b"IDAT", b"\x00") + chunk(b"IEND", b"")


def palette_of(data: bytes) -> bytes:
    offset = len(SIGNATURE)
    while offset < len(data):
        length = struct.unpack_from(">I", data, offset)[0]
        if data[offset + 4 : offset + 8] == b"PLTE":
            return data[offset + 8 : offset + 8 + length]
        offset += 12 + length
    raise AssertionError("no PLTE chunk")


def test_primary(script: Callable[[str], Any]) -> None:
    module = script("recovery-images.py")
    assert module.primary(bytes((0, 0, 255))) == bytes((0x3D, 0x56, 0xC4))
    assert module.primary(bytes((0, 255, 0))) == bytes((0, 255, 0))


def test_recolor_palette(script: Callable[[str], Any]) -> None:
    module = script("recovery-images.py")
    assert module.recolor_palette(b"not a png") is None
    assert module.recolor_palette(png(2)) is None
    data = png(3, bytes((0, 0, 255, 255, 255, 0)))
    recolored = module.recolor_palette(data)
    assert recolored is not None
    palette = palette_of(recolored)
    assert palette[:3] == bytes((0x3D, 0x56, 0xC4))
    assert palette[3:6] == bytes((255, 255, 0))
    assert (
        recolored[len(SIGNATURE) : len(SIGNATURE) + 8] == data[len(SIGNATURE) : len(SIGNATURE) + 8]
    )


def test_main_requires_pictures(script: Callable[[str], Any], tmp_path: Path) -> None:
    module = script("recovery-images.py")
    art = tmp_path / "art"
    art.mkdir()
    with pytest.raises(SystemExit) as exit_info:
        module.main(str(art), str(tmp_path / "recovery"))
    assert "no recovery picture" in str(exit_info.value.code)


def test_main_requires_the_upstream_picture(script: Callable[[str], Any], tmp_path: Path) -> None:
    module = script("recovery-images.py")
    art = tmp_path / "art" / "res-mdpi"
    art.mkdir(parents=True)
    (art / "logo.png").write_bytes(b"ours")
    recovery = tmp_path / "recovery"
    (recovery / "res-mdpi" / "images").mkdir(parents=True)
    with pytest.raises(SystemExit) as exit_info:
        module.main(str(art.parent), str(recovery))
    assert "no longer has" in str(exit_info.value.code)


def test_main_replaces_and_recolors(script: Callable[[str], Any], tmp_path: Path) -> None:
    module = script("recovery-images.py")
    art = tmp_path / "art" / "res-mdpi"
    art.mkdir(parents=True)
    (art / "logo.png").write_bytes(b"ours")
    images = tmp_path / "recovery" / "res-mdpi" / "images"
    images.mkdir(parents=True)
    (images / "logo.png").write_bytes(b"upstream")
    (images / "back.png").write_bytes(png(3, bytes((0, 0, 255))))
    (images / "plain.png").write_bytes(png(2))
    module.main(str(art.parent), str(tmp_path / "recovery"))
    assert (images / "logo.png").read_bytes() == b"ours"
    assert palette_of((images / "back.png").read_bytes())[:3] == bytes((0x3D, 0x56, 0xC4))
    assert (images / "plain.png").read_bytes() == png(2)


def test_usage(scripts_dir: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr(sys, "argv", ["recovery-images.py"])
    with pytest.raises(SystemExit) as exit_info:
        runpy.run_path(str(scripts_dir / "recovery-images.py"), run_name="__main__")
    assert isinstance(exit_info.value.code, str)


def test_entry_point(scripts_dir: Path, monkeypatch: pytest.MonkeyPatch, tmp_path: Path) -> None:
    art = tmp_path / "art" / "res-mdpi"
    art.mkdir(parents=True)
    (art / "logo.png").write_bytes(b"ours")
    images = tmp_path / "recovery" / "res-mdpi" / "images"
    images.mkdir(parents=True)
    (images / "logo.png").write_bytes(b"upstream")
    monkeypatch.setattr(
        sys, "argv", ["recovery-images.py", str(art.parent), str(tmp_path / "recovery")]
    )
    runpy.run_path(str(scripts_dir / "recovery-images.py"), run_name="__main__")
    assert (images / "logo.png").read_bytes() == b"ours"
