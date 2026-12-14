"""Tests of scripts/lottie-logo.py."""

import base64
import json
import runpy
import subprocess
import sys
from collections.abc import Callable
from pathlib import Path
from typing import Any

import pytest


class _Done:
    stdout = b"rendered png"
    returncode = 0


def fake_rsvg(argv: list[str], **options: Any) -> _Done:
    assert argv[:1] == ["rsvg-convert"]
    assert options == {"check": True, "capture_output": True}
    return _Done()


def test_pulse(script: Callable[[str], Any]) -> None:
    module = script("lottie-logo.py")
    animation = module.pulse([100.0], [90.0])
    assert animation["a"] == 1
    frames = animation["k"]
    assert [frame["t"] for frame in frames] == [0, 75, 150]
    assert frames[0]["s"] == [100.0]
    assert frames[1]["s"] == [90.0]
    assert frames[0]["o"] == {"x": [0.33], "y": [0]}
    assert frames[0]["i"] == {"x": [0.67], "y": [1]}
    assert "o" not in frames[2] and "i" not in frames[2]


def test_main_writes_the_animation(
    script: Callable[[str], Any], monkeypatch: pytest.MonkeyPatch, tmp_path: Path
) -> None:
    module = script("lottie-logo.py")
    monkeypatch.setattr(module.subprocess, "run", fake_rsvg)
    out = tmp_path / "welcome.json"
    module.main("logo.svg", str(out))
    animation = json.loads(out.read_text(encoding="ascii"))
    assert (animation["w"], animation["h"]) == (512, 260)
    assert (animation["fr"], animation["ip"], animation["op"]) == (60, 0, 150)
    assert animation["nm"] == "astraloid_welcome"
    (asset,) = animation["assets"]
    assert asset["id"] == "logo"
    assert asset["p"] == "data:image/png;base64," + base64.b64encode(b"rendered png").decode()
    (layer,) = animation["layers"]
    assert layer["refId"] == "logo"
    assert layer["ip"] == 0 and layer["op"] == 150
    assert layer["ks"]["p"]["k"] == [256, 130, 0]
    assert layer["ks"]["a"]["k"] == [512, 512, 0]
    scale = 100 * 220 / 1024
    first, peak, last = layer["ks"]["s"]["k"]
    assert first["s"] == [scale, scale, 100]
    assert peak["s"] == [scale * 1.04, scale * 1.04, 100]
    assert last["s"] == [scale, scale, 100]
    assert out.read_bytes().endswith(b"\n")


def test_usage(scripts_dir: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr(sys, "argv", ["lottie-logo.py"])
    with pytest.raises(SystemExit) as exit_info:
        runpy.run_path(str(scripts_dir / "lottie-logo.py"), run_name="__main__")
    assert isinstance(exit_info.value.code, str)
    assert "Usage:" in exit_info.value.code


def test_entry_point(scripts_dir: Path, monkeypatch: pytest.MonkeyPatch, tmp_path: Path) -> None:
    monkeypatch.setattr(subprocess, "run", fake_rsvg)
    out = tmp_path / "welcome.json"
    monkeypatch.setattr(sys, "argv", ["lottie-logo.py", "logo.svg", str(out)])
    runpy.run_path(str(scripts_dir / "lottie-logo.py"), run_name="__main__")
    assert json.loads(out.read_text(encoding="ascii"))["w"] == 512
