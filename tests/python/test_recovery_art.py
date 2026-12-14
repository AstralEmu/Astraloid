"""Tests of scripts/recovery-art.py, with the Pillow stub standing in for PIL."""

import runpy
import sys
from collections.abc import Callable
from pathlib import Path
from types import ModuleType
from typing import Any

import pytest


class _Done:
    stdout = b"rendered png"
    returncode = 0


def fake_rsvg(argv: list[str], **options: Any) -> _Done:
    assert argv[:1] == ["rsvg-convert"]
    assert options == {"check": True, "capture_output": True}
    return _Done()


def test_accents(script: Callable[[str], Any], pil: ModuleType) -> None:
    module = script("recovery-art.py")
    assert module.accents((0, 0, 255)) == (0x3D, 0x56, 0xC4)
    assert module.accents((255, 0, 255)) == (0xF2, 0xD9, 0x74)
    assert module.accents((128, 128, 128)) == (128, 128, 128)
    assert module.accents((255, 255, 0)) == (255, 255, 0)


def test_fade(script: Callable[[str], Any], pil: ModuleType) -> None:
    module = script("recovery-art.py")
    assert module.fade(0.5, 255) == 127
    assert module.fade(1.0, 128) == 128


def test_recolored(script: Callable[[str], Any], pil: ModuleType, tmp_path: Path) -> None:
    module = script("recovery-art.py")
    image = module.recolored(tmp_path / "logo.png")
    assert image.mode == "RGB"
    assert image.data == [
        module.accents((156, 39, 176)),
        module.accents((255, 0, 255)),
        module.accents((1, 2, 3)),
    ]


def test_render(
    script: Callable[[str], Any], pil: ModuleType, monkeypatch: pytest.MonkeyPatch
) -> None:
    module = script("recovery-art.py")
    monkeypatch.setattr(module.subprocess, "run", fake_rsvg)
    image = module.render("logo.svg", 64)
    assert image.mode == "RGBA"


def test_stamp(script: Callable[[str], Any], pil: ModuleType) -> None:
    module = script("recovery-art.py")
    image = pil.Image.Image(10, 10, "RGB")
    mark = pil.Image.Image(4, 2, "RGBA")
    module.stamp(image, mark)
    assert image.pasted == [(mark, (3, 4), mark)]


def test_main(
    script: Callable[[str], Any],
    pil: ModuleType,
    monkeypatch: pytest.MonkeyPatch,
    tmp_path: Path,
) -> None:
    module = script("recovery-art.py")
    monkeypatch.setattr(module.subprocess, "run", fake_rsvg)
    images = tmp_path / "recovery" / "res-hdpi" / "images"
    images.mkdir(parents=True)
    for name in ("logo_image.png", "logo_image_switch.png", "fastbootd.png"):
        (images / name).write_bytes(b"upstream")
    (images / "loop00000.png").write_bytes(b"upstream")
    (images / "loop00001.png").write_bytes(b"upstream")
    output = tmp_path / "output"
    module.main(str(tmp_path / "recovery"), "logo.svg", str(output))
    for name in (
        "logo_image.png",
        "logo_image_switch.png",
        "fastbootd.png",
        "loop00000.png",
        "loop00001.png",
    ):
        assert (output / "res-hdpi" / name).read_bytes() == b"stub png"


def test_usage(scripts_dir: Path, pil: ModuleType, monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr(sys, "argv", ["recovery-art.py"])
    with pytest.raises(SystemExit) as exit_info:
        runpy.run_path(str(scripts_dir / "recovery-art.py"), run_name="__main__")
    assert isinstance(exit_info.value.code, str)
    assert "Usage:" in exit_info.value.code


def test_entry_point(
    scripts_dir: Path,
    pil: ModuleType,
    monkeypatch: pytest.MonkeyPatch,
    tmp_path: Path,
) -> None:
    monkeypatch.setattr(sys.modules["subprocess"], "run", fake_rsvg)
    images = tmp_path / "recovery" / "res-mdpi" / "images"
    images.mkdir(parents=True)
    for name in ("logo_image.png", "fastbootd.png", "loop00000.png"):
        (images / name).write_bytes(b"upstream")
    output = tmp_path / "output"
    monkeypatch.setattr(
        sys,
        "argv",
        ["recovery-art.py", str(tmp_path / "recovery"), "logo.svg", str(output)],
    )
    runpy.run_path(str(scripts_dir / "recovery-art.py"), run_name="__main__")
    assert (output / "res-mdpi" / "loop00000.png").is_file()
