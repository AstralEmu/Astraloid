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
    assert day["lineage_accent"] == module.BLUE
    assert day["finish_swipe_arrow"] == module.YELLOW
    assert module.lightness(module.tone(module.BLUE, 90)) == pytest.approx(90, abs=1)


def test_source_named_values_and_framework_references(
    script: Callable[[str], Any], tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    """An overlay built from sources names its files, and keeps system colours by name."""
    module = script("wizard-colors.py")
    wizard = table("a", "() @0x01060060")
    ours = table("a", "() @*android:color/system_primary_light src=values/colors.xml:3")
    run(module, tmp_path, wizard, ours)
    assert "0 frozen to the Astraloid palette" in capsys.readouterr().out


def test_accent_roles_are_frozen_to_the_brand(script: Callable[[str], Any]) -> None:
    """The wizard draws its accents with the dynamic role colours: they are the brand ones."""
    module = script("wizard-colors.py")
    brand = module.dynamic_colours()
    assert brand["m3_sys_color_dynamic_light_primary"] == module.tone(module.BLUE, 40)
    assert brand["m3_sys_color_dynamic_dark_primary"] == module.tone(module.BLUE, 80)
    assert brand["m3_sys_color_dynamic_light_secondary"] == module.tone(module.YELLOW, 40)
    assert len(brand) == 2 * len(module.ROLES)
    assert not any(
        role in name for name in brand for role in ("background", "surface_variant", "outline")
    )


def test_check_requires_the_brand_roles(
    script: Callable[[str], Any], tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    """An accent role left on the wallpaper is refused; the brand tone passes."""
    module = script("wizard-colors.py")
    wizard = table("m3_sys_color_dynamic_light_primary", "() @0x01060060") + table(
        "surface", "() @0x01060060"
    )
    with pytest.raises(SystemExit, match="not frozen to the Astraloid palette"):
        run(module, tmp_path, wizard, "")
    ours = table("m3_sys_color_dynamic_light_primary", f"() {module.tone(module.BLUE, 40)}")
    run(module, tmp_path, wizard, ours)
    assert "1 frozen to the Astraloid palette" in capsys.readouterr().out


def test_wallpaper_colours_stay_dynamic(script: Callable[[str], Any]) -> None:
    """The only app colours the overlay points elsewhere follow the system, light and dark."""
    module = script("wizard-colors.py")
    day, night = module.colours()
    for name, system in module.NIGHT.items():
        assert day[name] == f"@*android:color/{system}_light"
        assert night[name] == f"@*android:color/{system}_dark"
    literals = {n: v for n, v in {**day, **night}.items() if not v.startswith("@*android:color/")}
    assert set(literals) == {"lineage_accent", "finish_swipe_arrow"}


@pytest.mark.parametrize(
    ("colour", "expected"),
    [
        ("#ff167c80", "foreign"),  # teal of LineageOS
        ("#ff1a73e8", "foreign"),  # Google blue
        ("#ff3d56c4", "astraloid"),
        ("#fff2d974", "astraloid"),
        ("#ffff5151", "semantic"),
        ("#ff1e1e1e", "neutral"),
        ("#00167c80", "neutral"),
    ],
)
def test_kind(script: Callable[[str], Any], colour: str, expected: str) -> None:
    module = script("wizard-colors.py")
    assert module.kind(module.parse(colour)) == expected


def test_parse(script: Callable[[str], Any]) -> None:
    module = script("wizard-colors.py")
    assert module.parse("#33f") == (51, 51, 255, 255)
    assert module.parse("#ff00") == (255, 0, 0, 255)
    assert module.parse("#80ff0000") == (255, 0, 0, 128)
    assert module.parse("@color/a") is None


def test_recolour_keeps_lightness_and_the_rest(script: Callable[[str], Any]) -> None:
    module = script("wizard-colors.py")
    blue = [0.102, 0.451, 0.91, 1]
    animation = {
        "layers": [
            {"ty": "fl", "c": {"a": 0, "k": blue}},
            {"ty": "st", "c": {"a": 1, "k": [{"t": 0, "s": [0.4, 0.62, 0.96, 1], "e": blue}]}},
            {"ty": "fl", "c": {"k": [1, 0.31, 0.31, 1]}},
            {"ty": "fl", "c": {"k": [0.91, 0.92, 0.93, 1]}},
            {"ty": "sh", "c": {"k": blue}},
            {"ty": "fl", "c": {"k": None}},
        ]
    }
    out = module.recolour(animation)["layers"]
    assert out[2:] == animation["layers"][2:]
    for before, after in ((blue, out[0]["c"]["k"]), (blue, out[1]["c"]["k"][0]["e"])):
        old = module.hexa(tuple(round(c * 255) for c in before[:3]))
        new = module.hexa(tuple(round(c * 255) for c in after[:3]))
        assert module.kind(module.parse(new)) == "astraloid"
        assert module.lightness(new) == pytest.approx(module.lightness(old), abs=1)
    assert (
        module.kind(
            module.parse(module.hexa(tuple(round(c * 255) for c in out[1]["c"]["k"][0]["s"][:3])))
        )
        == "astraloid"
    )


def test_check_passes(
    script: Callable[[str], Any], tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    wizard = table("a", "() @0x01060060", "(night) @0x01060060") + table("b", "() #ff167c80")
    wizard += table("sud_link", "() #ff1a73e8") + table("c", "() #ff000000")
    wizard += '    resource 0x7f010000 string/os_name\n      () "LineageOS"\n'
    overlay = table("a", "() @0x01060060", "(night) @0x01060060") + table("b", "() #ff3d56c4")
    overlay += '    resource 0x7f010000 string/os_name\n      () "Astraloid"\n'
    run(script("wizard-colors.py"), tmp_path, wizard, overlay)
    assert "2 follow the wallpaper, 1 fixed ones replaced" in capsys.readouterr().out


@pytest.mark.parametrize(
    ("wizard", "overlay", "message"),
    [
        (table("a", "() @0x01060060"), table("a", "() #ff3d56c4"), r"color/a \(default\) freezes"),
        (
            table("a", "() @0x01060060", "(night) @0x01060060"),
            table("a", "() @0x01060060", "(night) #ff3d56c4"),
            r"color/a \(night\) freezes",
        ),
        (table("a", "() @0x01060060"), table("b", "() #ff3d56c4"), "color/b is not a colour"),
        (
            table("m3_ref_palette_dynamic_primary98", "() (file) r.xml"),
            table("m3_ref_palette_dynamic_primary98", "() #ff3d56c4"),
            "primary98 .* freezes",
        ),
        (
            table("a", "() @0x01060060") + table("b", "() #ff167c80"),
            "",
            r"color/b \(default\) is a fixed",
        ),
        (
            table("a", "() @0x01060060") + table("b", "() #ff167c80"),
            table("b", "() #ff1a73e8"),
            r"color/b \(default\) is a fixed",
        ),
        (table("a", "() #ff000000"), "", "reads nothing"),
    ],
)
def test_check_fails(
    script: Callable[[str], Any], tmp_path: Path, wizard: str, overlay: str, message: str
) -> None:
    with pytest.raises(SystemExit, match=message):
        run(script("wizard-colors.py"), tmp_path, wizard, overlay)


def source(root: Path, files: dict[str, str]) -> Path:
    for rel, text in files.items():
        path = root / "app/src/main" / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="ascii")
    return root


COLORS = '<resources><color name="{}">{}</color></resources>'
LESSON = '{"layers":[{"ty":"fl","c":{"k":[0.102,0.451,0.91,1]}}]}'
KEYFRAMES = (
    '{"layers":[{"ty":"st","c":{"k":[{"t":0,"s":[0.102,0.451,0.91,1],"e":[0.4,0.62,0.96,1]},'
    '{"t":9}]}}]}'
)


def test_audit_passes(
    script: Callable[[str], Any], tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    module = script("wizard-colors.py")
    app = source(
        tmp_path / "app",
        {
            "res/values/colors.xml": '<resources><color name="accent">#167C80</color>'
            '<color name="alias">@color/accent</color><color name="grey">#1E1E1E</color></resources>',
            "res/values-fr/colors.xml": COLORS.format("accent", "#167C80"),
            "res/drawable/icon.xml": '<path android:fillColor="#167C80"/><path c="#1e1e1e"/>',
            "res/raw/lottie_system_nav_x.json": LESSON,
            "res/raw/lottie_system_nav_y.json": KEYFRAMES,
            "AndroidManifest.xml": "<manifest/>",
            "res/drawable/picture.png": "not text",
            "java/A.kt": "val grey = 0xFF1E1E1E",
        },
    )
    res = tmp_path / "res"
    for directory in ("values", "values-night", "drawable"):
        (res / directory).mkdir(parents=True)
    (res / "values/colors.xml").write_text(COLORS.format("accent", "#3D56C4"), encoding="ascii")
    (res / "drawable/icon.xml").write_text('<path android:fillColor="#F2D974"/>', encoding="ascii")
    module.generate(str(res), str(app))
    (res / "values/colors.xml").write_text(COLORS.format("accent", "#3D56C4"), encoding="ascii")
    module.main(["audit", str(app), str(res)])
    assert "5 fixed colours, all replaced" in capsys.readouterr().out


@pytest.mark.parametrize(
    ("files", "ours", "message"),
    [
        ({"res/values/colors.xml": COLORS.format("a", "#167C80")}, {}, "a #167C80 is left"),
        (
            {"res/values/colors.xml": COLORS.format("a", "#167C80")},
            {"values/colors.xml": COLORS.format("a", "#1A73E8")},
            "a #167C80 is left",
        ),
        ({"res/drawable/i.xml": '<a c="#167C80"/>'}, {}, "no replacement"),
        (
            {"res/drawable/i.xml": '<a c="#167C80"/>'},
            {"drawable/i.xml": '<a c="#167C80"/>'},
            "still has a fixed",
        ),
        ({"java/A.kt": 'Color.parseColor("#167C80")'}, {}, "needs a patch"),
        (
            {"res/raw/lottie_system_nav_x.json": LESSON},
            {"raw/lottie_system_nav_x.json": "{}"},
            "stale",
        ),
        ({"res/values/colors.xml": COLORS.format("a", "#1E1E1E")}, {}, "reads nothing"),
    ],
)
def test_audit_fails(
    script: Callable[[str], Any],
    tmp_path: Path,
    files: dict[str, str],
    ours: dict[str, str],
    message: str,
) -> None:
    app = source(tmp_path / "app", files)
    res = tmp_path / "res"
    for rel, text in ours.items():
        (res / rel).parent.mkdir(parents=True, exist_ok=True)
        (res / rel).write_text(text, encoding="ascii")
    with pytest.raises(SystemExit, match=message):
        script("wizard-colors.py").audit(str(app), str(res))


def test_usage(script: Callable[[str], Any], monkeypatch: pytest.MonkeyPatch) -> None:
    with pytest.raises(SystemExit, match="usage"):
        script("wizard-colors.py").main([])
    monkeypatch.setattr(sys, "argv", ["wizard-colors.py"])
    with pytest.raises(SystemExit, match="usage"):
        runpy.run_path(str(ROOT / "scripts" / "wizard-colors.py"), run_name="__main__")
