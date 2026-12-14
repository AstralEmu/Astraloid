"""Tests of scripts/svg-to-vector.py."""

import runpy
import sys
from collections.abc import Callable
from pathlib import Path
from typing import Any

import pytest

SIMPLE = """<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 200">
  <path fill="#aabbcc" fill-rule="evenodd" d="M0 0h10v10z"/>
  <path fill="#112233" d="M1 1h2v2z"/>
</svg>
"""


def svg(tmp_path: Path, body: str) -> str:
    path = tmp_path / "input.svg"
    path.write_text(body, encoding="utf-8")
    return str(path)


def test_convert_adaptive_icon(script: Callable[[str], Any], tmp_path: Path) -> None:
    module = script("svg-to-vector.py")
    text = module.convert(svg(tmp_path, SIMPLE))
    assert 'android:width="108dp"' in text
    assert 'android:height="108dp"' in text
    assert 'android:viewportWidth="108"' in text
    assert 'android:viewportHeight="108"' in text
    assert 'android:scaleX="0.305000"' in text
    assert 'android:translateX="38.7500"' in text
    assert 'android:translateY="23.5000"' in text
    assert 'android:fillColor="#AABBCC"' in text
    assert 'android:fillType="evenOdd"' in text
    assert 'android:fillColor="#112233"' in text
    assert 'android:fillType="nonZero"' in text
    assert 'android:pathData="M0 0h10v10z" />' in text
    assert text.startswith('<?xml version="1.0" encoding="utf-8"?>\n')


def test_convert_plain(script: Callable[[str], Any], tmp_path: Path) -> None:
    module = script("svg-to-vector.py")
    source = svg(
        tmp_path,
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="10 20 50 50"><path fill="#010203" d="M0 0"/></svg>',
    )
    text = module.convert(source, plain=True)
    assert 'android:width="256dp"' in text
    assert 'android:height="256dp"' in text
    assert 'android:viewportWidth="50"' in text
    assert 'android:viewportHeight="50"' in text
    assert 'android:translateX="-10.0000"' in text
    assert 'android:translateY="-20.0000"' in text
    assert 'android:scaleX="1.000000"' in text


WIDE = (
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="10 20 50 40">'
    '<path fill="#010203" d="M0 0"/></svg>'
)


def test_convert_pad_width(script: Callable[[str], Any], tmp_path: Path) -> None:
    module = script("svg-to-vector.py")
    text = module.convert(svg(tmp_path, WIDE), plain=True, pad_width=2.5)
    assert 'android:width="256dp"' in text
    assert 'android:height="102.4dp"' in text
    assert 'android:viewportWidth="100"' in text
    assert 'android:viewportHeight="40"' in text
    assert 'android:translateX="15.0000"' in text
    assert 'android:translateY="-20.0000"' in text


@pytest.mark.parametrize(
    ("plain", "ratio", "message"),
    [(False, 2.5, "needs --plain"), (True, 1.0, "it would be cut")],
)
def test_convert_pad_width_rejects(
    script: Callable[[str], Any], tmp_path: Path, plain: bool, ratio: float, message: str
) -> None:
    module = script("svg-to-vector.py")
    with pytest.raises(SystemExit) as exit_info:
        module.convert(svg(tmp_path, WIDE), plain=plain, pad_width=ratio)
    assert message in str(exit_info.value.code)


def test_main_pad_width(
    script: Callable[[str], Any], monkeypatch: pytest.MonkeyPatch, tmp_path: Path
) -> None:
    module = script("svg-to-vector.py")
    out = tmp_path / "out.xml"
    argv = ["svg-to-vector.py", "--plain", "--pad-width", "2.5", svg(tmp_path, WIDE), str(out)]
    monkeypatch.setattr(sys, "argv", argv)
    module.main()
    assert 'android:viewportWidth="100"' in out.read_text(encoding="utf-8")


@pytest.mark.parametrize(
    ("argv", "message"),
    [
        (["--pad-width"], "usage: svg-to-vector.py"),
        (["--pad-width", "wide", "a.svg", "b.xml"], "invalid --pad-width: wide"),
        (["--pad-width", "0", "a.svg", "b.xml"], "invalid --pad-width: 0"),
    ],
)
def test_main_pad_width_rejects(
    script: Callable[[str], Any], monkeypatch: pytest.MonkeyPatch, argv: list[str], message: str
) -> None:
    module = script("svg-to-vector.py")
    monkeypatch.setattr(sys, "argv", ["svg-to-vector.py", *argv])
    with pytest.raises(SystemExit) as exit_info:
        module.main()
    assert message in str(exit_info.value.code)


@pytest.mark.parametrize(
    ("body", "message"),
    [
        ('<foo xmlns="http://www.w3.org/2000/svg"/>', "not an SVG document"),
        ('<svg xmlns="http://www.w3.org/2000/svg"/>', "no viewBox"),
        (
            '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1 1"><path d="M0 0"/></svg>',
            "unsupported path",
        ),
        (
            '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1 1">'
            '<path fill="red" d="M0 0"/></svg>',
            "unsupported path",
        ),
        (
            '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1 1">'
            '<path fill="#000000" fill-rule="foo" d="M0 0"/></svg>',
            "unsupported fill-rule",
        ),
        ('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1 1"/>', "no path"),
    ],
)
def test_convert_rejects(
    script: Callable[[str], Any], tmp_path: Path, body: str, message: str
) -> None:
    module = script("svg-to-vector.py")
    with pytest.raises(SystemExit) as exit_info:
        module.convert(svg(tmp_path, body))
    assert message in str(exit_info.value.code)


def test_main(
    script: Callable[[str], Any], monkeypatch: pytest.MonkeyPatch, tmp_path: Path
) -> None:
    module = script("svg-to-vector.py")
    source = svg(tmp_path, SIMPLE)
    out = tmp_path / "out.xml"
    monkeypatch.setattr(sys, "argv", ["svg-to-vector.py", "--plain", source, str(out)])
    module.main()
    assert out.read_text(encoding="utf-8").endswith("</vector>\n")


@pytest.mark.parametrize("argv", [["svg-to-vector.py"], ["svg-to-vector.py", "--plain"]])
def test_usage(
    script: Callable[[str], Any], monkeypatch: pytest.MonkeyPatch, argv: list[str]
) -> None:
    module = script("svg-to-vector.py")
    monkeypatch.setattr(sys, "argv", argv)
    with pytest.raises(SystemExit) as exit_info:
        module.main()
    assert "usage: svg-to-vector.py" in str(exit_info.value.code)


def test_usage_as_program(scripts_dir: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr(sys, "argv", ["svg-to-vector.py"])
    with pytest.raises(SystemExit) as exit_info:
        runpy.run_path(str(scripts_dir / "svg-to-vector.py"), run_name="__main__")
    assert "usage: svg-to-vector.py" in str(exit_info.value.code)


def test_entry_point(scripts_dir: Path, monkeypatch: pytest.MonkeyPatch, tmp_path: Path) -> None:
    source = svg(tmp_path, SIMPLE)
    out = tmp_path / "out.xml"
    monkeypatch.setattr(sys, "argv", ["svg-to-vector.py", source, str(out)])
    runpy.run_path(str(scripts_dir / "svg-to-vector.py"), run_name="__main__")
    assert 'android:width="108dp"' in out.read_text(encoding="utf-8")
