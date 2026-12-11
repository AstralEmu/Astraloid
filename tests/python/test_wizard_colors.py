"""Tests of scripts/wizard-colors.py."""

import runpy
import sys
from collections.abc import Callable
from pathlib import Path
from typing import Any

import pytest

ROOT = Path(__file__).resolve().parents[2]
RES = ROOT / "overlay" / "branding" / "setupwizard" / "res"

FRAMEWORK = """  type color id=06
    resource 0x01060060 color/system_primary_light
      () #ff000000
"""


def table(name: str, *values: str) -> str:
    return "\n".join([f"    resource 0x7f060001 color/{name}", *(f"      {v}" for v in values), ""])


def run(module: Any, tmp_path: Path, wizard: str, overlay: str) -> None:
    """Run "check" with a stand-in for aapt2 that prints the text of the apk it is given."""
    for name, text in {"fw": FRAMEWORK, "wizard": wizard, "overlay": overlay}.items():
        (tmp_path / name).write_text(text, encoding="ascii")
    tool = tmp_path / "aapt2"
    tool.write_text('#!/bin/sh\ncat "$3"\n', encoding="ascii")
    tool.chmod(0o755)
    module.main(["check", str(tool), *(str(tmp_path / n) for n in ("fw", "wizard", "overlay"))])


def test_committed_colours_are_generated(script: Callable[[str], Any], tmp_path: Path) -> None:
    for directory in ("values", "values-night"):
        (tmp_path / directory).mkdir()
    script("wizard-colors.py").main(["generate", str(tmp_path)])
    for directory in ("values", "values-night"):
        generated = (tmp_path / directory / "colors.xml").read_text(encoding="ascii")
        assert generated == (RES / directory / "colors.xml").read_text(encoding="ascii")


def test_brand_colours(script: Callable[[str], Any]) -> None:
    module = script("wizard-colors.py")
    day, night = module.colours()
    for values in (day, night):
        assert values["materialColorPrimary"] == module.BLUE
    assert night["materialColorSecondary"] == module.YELLOW
    assert day["m3_sys_color_dynamic_light_primary"] == module.BLUE
    assert day["sud_system_primary_dark"] == module.BLUE
    assert module.shade(1, 0) == module.WHITE
    assert module.shade(1, 1000) == module.BLACK
    assert module.lightness(module.tone(module.BLUE, 90)) == pytest.approx(90, abs=1)


def test_check_passes_when_every_accent_is_replaced(
    script: Callable[[str], Any], tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    wizard = table("a", "() @0x01060060", "(night) @0x01060060") + table("b", "() #ff000000")
    wizard += '    resource 0x7f010000 string/os_name\n      () "LineageOS"\n'
    run(script("wizard-colors.py"), tmp_path, wizard, table("a", "() #1", "(night) #1"))
    assert "2 system accent values replaced" in capsys.readouterr().out


@pytest.mark.parametrize(
    ("wizard", "overlay", "message"),
    [
        (table("a", "(night) @0x01060060"), table("a", "() #1"), r"color/a \(night\) still"),
        (table("a", "() @0x01060060"), table("b", "() #1"), "color/b is not a colour"),
        (table("m3_ref_palette_dynamic_primary98", "() (file) r.xml"), "", "primary98 .* still"),
        (table("a", "() #ff000000"), "", "reads nothing"),
    ],
)
def test_check_fails(
    script: Callable[[str], Any], tmp_path: Path, wizard: str, overlay: str, message: str
) -> None:
    with pytest.raises(SystemExit, match=message):
        run(script("wizard-colors.py"), tmp_path, wizard, overlay)


def test_usage(script: Callable[[str], Any], monkeypatch: pytest.MonkeyPatch) -> None:
    with pytest.raises(SystemExit, match="usage"):
        script("wizard-colors.py").main([])
    monkeypatch.setattr(sys, "argv", ["wizard-colors.py"])
    with pytest.raises(SystemExit, match="usage"):
        runpy.run_path(str(ROOT / "scripts" / "wizard-colors.py"), run_name="__main__")
