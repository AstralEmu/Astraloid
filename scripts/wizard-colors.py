#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""Colours of the first-boot setup wizard.

Two kinds of colour live in the wizard (packages/apps/SetupWizard and the libraries it links):

- colours Android derives from the wallpaper (system_* and accent_* of the framework, reached
  through the Material 3 dynamic theme): they follow the wallpaper in light and dark and the
  overlay must never replace them with a literal;
- fixed colours of the upstream brand (teal of LineageOS, Google blue of the navigation lessons):
  the overlay replaces each of them with the midnight blue or the yellow of the logo.

    wizard-colors.py generate <res directory of the overlay> [<SetupWizard directory>]
    wizard-colors.py audit <SetupWizard directory> <res directory of the overlay>
    wizard-colors.py check <aapt2> <framework-res.apk> <wizard.apk> <overlay.apk>

"generate" writes the colour resources (and, given the app sources, the recoloured lessons).
"audit" reads every colour of the app sources and fails on a fixed upstream colour the overlay
leaves. "check" reads the built APKs: it fails on a fixed upstream colour left in the app, and on
an overlay value that freezes a wallpaper colour.
"""

import colorsys
import json
import re
import subprocess  # nosec B404
import sys
import xml.etree.ElementTree as ET  # nosec B405
from pathlib import Path
from typing import Any

BLUE = "#3D56C4"  # midnight blue of the branding (overlay/branding/recovery/colors.patch)
YELLOW = "#F2D974"  # yellow of the logo
WHITE = "#FFFFFF"
BLACK = "#000000"
CHROMA = 0.08  # saturation under which a colour is a grey
RED = 15  # degrees around red kept as the error colour
TOLERANCE = 6  # degrees of hue of a tone of the Astraloid seeds
# Android resources that follow the wallpaper.
SYSTEM = re.compile(r"color/(system_|accent_)")
PALETTE = re.compile(r"color/m3_ref_palette_dynamic_(primary|secondary|tertiary)\d+$")
# Colours of the libraries (Material, Setup Design, SettingsLib, AppCompat, Leanback) and
# semantic colours (error, success, warning, skin tones): not brand, only used when the theme
# does not take the wallpaper colours.
LIBRARY = re.compile(
    r"color/(m3|material|design|abc|sud|suc|settingslib|lb|bt|mtrl|illo|warm_skin|banner|badge|advanced_icon"
    r"|call_notification|error_color|success_color|fallback_color|homepage|qr_|settings_bar"
    r"|important_conversation|batterymeter|highlighted_text|preference_fallback)"
)
# Night overlay of the app colours that upstream points at the light system colour only.
# Roles of the Material 3 dynamic scheme: the accents the wizard theme draws with. They are
# frozen to the Astraloid palette on purpose (owner order 2026-12-11: "je pensais au bleu nuit et
# au jaune du logo pour les couleur primary et secondary de l'interface"). Letting the wallpaper
# decide them made the wizard open on whatever palette the first boot had, which is never the
# brand one: right after a factory reset it drew the lavender derived from the wallpaper.
# Background, surface, outline and error roles keep following the wallpaper.
# role -> (seed, light tone, dark tone), tones being CIE L* values as in Material 3.
ROLES = {
    "primary": (BLUE, 40, 80),
    "on_primary": (BLUE, 100, 20),
    "primary_container": (BLUE, 90, 30),
    "on_primary_container": (BLUE, 10, 90),
    "inverse_primary": (BLUE, 80, 40),
    "secondary": (YELLOW, 40, 80),
    "on_secondary": (YELLOW, 100, 20),
    "secondary_container": (YELLOW, 90, 30),
    "on_secondary_container": (YELLOW, 10, 90),
    "tertiary": (YELLOW, 40, 80),
    "on_tertiary": (YELLOW, 100, 20),
    "tertiary_container": (YELLOW, 90, 30),
    "on_tertiary_container": (YELLOW, 10, 90),
    "surface_tint": (BLUE, 40, 80),
}
NIGHT = {
    "materialColorPrimary": "system_primary",
    "materialColorOnPrimary": "system_on_primary",
    "setup_compat_footer_primary_button_bg_color": "system_primary",
    "setup_compat_footer_primary_button_text_color": "system_on_primary",
}
VALUES = re.compile(r"values(-night)?$")
HEX = re.compile(
    r"(?<![0-9A-Za-z&])#([0-9a-fA-F]{8}|[0-9a-fA-F]{6}|[0-9a-fA-F]{3,4})(?![0-9A-Za-z])"
)
HEX0X = re.compile(r"\b0x([0-9a-fA-F]{8})\b")

RGBA = tuple[int, int, int, int]


def parse(value: str) -> RGBA | None:
    """RGBA of #RGB, #ARGB, #RRGGBB or #AARRGGBB; None for anything else."""
    found = HEX.fullmatch(value.strip())
    if not found:
        return None
    digits = found[1]
    if len(digits) in (3, 4):
        digits = "".join(c * 2 for c in digits)
    if len(digits) == 6:
        digits = "ff" + digits
    a, r, g, b = (int(digits[i : i + 2], 16) for i in (0, 2, 4, 6))
    return r, g, b, a


def hsv(rgb: RGBA) -> tuple[float, float, float]:
    h, s, v = colorsys.rgb_to_hsv(*(c / 255 for c in rgb[:3]))
    return h * 360, s, v


def hexa(rgb: tuple[int, int, int]) -> str:
    return "#%02X%02X%02X" % rgb  # noqa: UP031


def hue_distance(a: float, b: float) -> float:
    return abs((a - b + 180) % 360 - 180)


def kind(colour: RGBA) -> str:
    """neutral (grey or transparent), semantic (red), astraloid (tone of a seed) or foreign."""
    hue, sat, value = hsv(colour)
    if colour[3] == 0 or sat < CHROMA or value < 0.05:
        return "neutral"
    if hue_distance(hue, 0) <= RED:
        return "semantic"
    for seed in (BLUE, YELLOW):
        seed_rgb = parse(seed)
        if seed_rgb and hue_distance(hue, hsv(seed_rgb)[0]) <= TOLERANCE:
            return "astraloid"
    return "foreign"


def lightness(colour: str) -> float:
    """CIE L* of an sRGB colour, the scale of the Material tones."""
    channels = [int(colour[i : i + 2], 16) / 255 for i in (1, 3, 5)]
    linear = [c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4 for c in channels]
    y = 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
    return float(116 * y ** (1 / 3) - 16 if y > 216 / 24389 else y * 24389 / 27)


def mix(colour: str, other: str, share: float) -> str:
    pairs = ((int(colour[i : i + 2], 16), int(other[i : i + 2], 16)) for i in (1, 3, 5))
    return "#" + "".join(f"{round(a + (b - a) * share):02X}" for a, b in pairs)


def tone(seed: str, target: float) -> str:
    """The seed lightened or darkened until it reaches the tone."""
    other = WHITE if target > lightness(seed) else BLACK
    low, high = 0.0, 1.0
    for _ in range(20):
        middle = (low + high) / 2
        if (lightness(mix(seed, other, middle)) < target) == (other == WHITE):
            low = middle
        else:
            high = middle
    return mix(seed, other, high)


def replacement(colour: RGBA) -> RGBA:
    """The Astraloid tone of a foreign colour: same lightness, blue (yellow for the yellows)."""
    hue = hsv(colour)[0]
    seed = YELLOW if 30 <= hue <= 70 else BLUE
    new = parse(tone(seed, lightness(hexa(colour[:3]))))
    assert new is not None  # nosec B101
    return new[0], new[1], new[2], colour[3]


def recolour(node: Any) -> Any:
    """A Lottie animation with its foreign fills and strokes in Astraloid tones."""
    if isinstance(node, list):
        return [recolour(item) for item in node]
    if not isinstance(node, dict):
        return node
    out = {key: recolour(value) for key, value in node.items()}
    if out.get("ty") in ("fl", "st") and isinstance(out.get("c"), dict):
        out["c"] = {**out["c"], "k": recolour_value(out["c"].get("k"))}
    return out


def is_colour(value: Any) -> bool:
    """A Lottie colour: [r, g, b(, a)] of 0..1."""
    return (
        isinstance(value, list)
        and len(value) >= 3
        and all(isinstance(c, (int, float)) for c in value)
    )


def lottie_rgba(value: list[float]) -> RGBA:
    r, g, b = (round(c * 255) for c in value[:3])
    return r, g, b, 255


def recolour_value(value: Any) -> Any:
    """A colour of a Lottie shape, or the list of keyframes holding such colours."""
    if is_colour(value):
        colour = lottie_rgba(value)
        if kind(colour) != "foreign":
            return value
        new = replacement(colour)
        return [*(round(c / 255, 9) for c in new[:3]), *value[3:]]
    if not isinstance(value, list):
        return value
    return [
        {**item, **{k: recolour_value(item[k]) for k in ("s", "e") if k in item}} for item in value
    ]


def lottie_colours(node: Any) -> list[RGBA]:
    found: list[RGBA] = []
    if isinstance(node, list):
        for item in node:
            found += lottie_colours(item)
    elif isinstance(node, dict):
        if node.get("ty") in ("fl", "st") and isinstance(node.get("c"), dict):
            found += [lottie_rgba(v) for v in keyframe_values(node["c"].get("k"))]
        for value in node.values():
            found += lottie_colours(value)
    return found


def keyframe_values(value: Any) -> list[list[float]]:
    if is_colour(value):
        return [value]
    return [v for item in value for k in ("s", "e") if k in item for v in keyframe_values(item[k])]


def colours_in(path: Path) -> list[RGBA]:
    """Every literal colour of a resource or source file."""
    text = path.read_text(encoding="utf-8", errors="replace")
    if path.suffix == ".json":
        return lottie_colours(json.loads(text))
    if path.suffix not in (".xml", ".java", ".kt"):
        return []
    found = [parse("#" + m[1]) for m in HEX.finditer(text)]
    found += [parse("#" + m[1]) for m in HEX0X.finditer(text)]
    return [c for c in found if c]


def colours() -> tuple[dict[str, str], dict[str, str]]:
    """The values/ and values-night/ colours."""
    day = {
        # Brand tint of the logo (the logo itself is replaced) and the arrow drawn on the
        # finish page over the wallpaper.
        "lineage_accent": BLUE,
        "finish_swipe_arrow": YELLOW,
    }
    night = {}
    for name, system in NIGHT.items():
        day[name] = f"@*android:color/{system}_light"
        night[name] = f"@*android:color/{system}_dark"
    return day, night


def dynamic_colours() -> dict[str, str]:
    """The accent roles of the wizard theme, frozen to the Astraloid palette.

    Light and dark are distinct resources of the wizard (not a night qualifier), so both are
    written into values/: the platform picks the dark one when the theme is dark."""
    return {
        f"m3_sys_color_dynamic_{scheme}_{role}": tone(seed, dark if scheme == "dark" else light)
        for scheme in ("light", "dark")
        for role, (seed, light, dark) in ROLES.items()
    }


def render(values: dict[str, str]) -> str:
    lines = [
        '<?xml version="1.0" encoding="utf-8"?>',
        "<!-- SPDX-License-Identifier: MPL-2.0 -->",
        "<!-- Generated by scripts/wizard-colors.py: do not edit. -->",
        "<resources>",
    ]
    lines += [f'    <color name="{name}">{values[name]}</color>' for name in sorted(values)]
    return "\n".join([*lines, "</resources>", ""])


def lessons(source: Path) -> list[Path]:
    return sorted((source / "app/src/main/res/raw").glob("lottie_system_nav_*.json"))


def lesson_text(path: Path) -> str:
    animation = recolour(json.loads(path.read_text(encoding="utf-8")))
    return json.dumps(animation, separators=(",", ":")) + "\n"


def generate(res: str, source: str | None = None) -> None:
    for directory, values in zip(("values", "values-night"), colours(), strict=True):
        Path(res, directory, "colors.xml").write_text(render(values), encoding="ascii")
    Path(res, "values", "dynamic.xml").write_text(render(dynamic_colours()), encoding="ascii")
    for path in lessons(Path(source)) if source else []:
        target = Path(res, "raw", path.name)
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(lesson_text(path), encoding="ascii")


def source_files(source: Path) -> list[Path]:
    """Resources that are not translations, and the code, of the app."""
    main = source / "app/src/main"
    files = []
    for path in sorted(p for p in main.rglob("*") if p.is_file()):
        parts = path.relative_to(main).parts
        if parts[0] == "res" and parts[1].startswith("values") and not VALUES.fullmatch(parts[1]):
            continue
        if parts[0] in ("res", "java"):
            files.append(path)
    return files


def named_colours(path: Path) -> dict[str, str]:
    return {
        e.get("name", ""): (e.text or "").strip()
        for e in ET.parse(path).getroot().iter("color")  # nosec B314
    }


def audit(source: str, res: str) -> None:
    """Every foreign colour of the app sources has an Astraloid replacement in the overlay."""
    root, ours = Path(source), Path(res)
    problems = []
    seen = 0
    for path in source_files(root):
        rel = path.relative_to(root / "app/src/main")
        foreign = [c for c in colours_in(path) if kind(c) == "foreign"]
        if not foreign:
            continue
        seen += len(foreign)
        if rel.parts[0] == "java":
            problems.append(f"{rel}: fixed colour in the code, needs a patch")
            continue
        replaced = ours.joinpath(*rel.parts[1:])
        if rel.parts[-1] == "colors.xml":
            mine = named_colours(replaced) if replaced.is_file() else {}
            for name, value in named_colours(path).items():
                parsed = parse(value)
                if parsed and kind(parsed) == "foreign":
                    ok = parse(mine.get(name, ""))
                    if not ok or kind(ok) == "foreign":
                        problems.append(f"{rel}: {name} {value} is left")
        elif not replaced.is_file():
            problems.append(f"{rel}: {len(foreign)} fixed colours, no replacement")
        elif any(kind(c) == "foreign" for c in colours_in(replaced)):
            problems.append(f"{rel}: the replacement still has a fixed upstream colour")
        elif path in lessons(root) and replaced.read_text(encoding="ascii") != lesson_text(path):
            problems.append(f"{rel}: the replacement is stale, run wizard-colors.py generate")
    if not seen:
        problems.append("no fixed colour found in the sources: the audit reads nothing")
    if problems:
        raise SystemExit("setup wizard colour audit:\n" + "\n".join(problems))
    print(f"setup wizard colour audit: {seen} fixed colours, all replaced")


def dump(aapt2: str, apk: str) -> tuple[dict[str, dict[str, str]], dict[str, str]]:
    """Resources of an APK as name -> {configuration: value}, and id -> name."""
    out = subprocess.run(  # nosec B603
        [aapt2, "dump", "resources", apk], check=True, capture_output=True, text=True
    ).stdout
    resources: dict[str, dict[str, str]] = {}
    names: dict[str, str] = {}
    current: dict[str, str] = {}
    for line in out.splitlines():
        found = re.match(r"\s*resource (0x[0-9a-f]+) (\S+)", line)
        if found:
            names[found[1]] = found[2]
            current = resources.setdefault(found[2], {})
            continue
        value = re.match(r"\s*\(([^)]*)\) (.*)", line)
        if value:
            # An APK built from sources names the file each value came from: not part of it.
            current[value[1]] = value[2].split(" src=")[0]
    return resources, names


def dynamic(name: str, value: str, system: dict[str, str]) -> bool:
    """A colour that follows the wallpaper: a system colour, or the dynamic palette files."""
    if value.startswith("@0x01"):
        return bool(SYSTEM.match(system.get(value[1:], "")))
    # A package linked against the framework keeps the name of the system colour it points at.
    for prefix in ("@*android:color/", "@android:color/"):
        if value.startswith(prefix):
            return bool(SYSTEM.match("color/" + value[len(prefix) :]))
    return value.startswith("(file)") and bool(PALETTE.match(name))


def check(aapt2: str, framework: str, wizard: str, overlay: str) -> None:
    system = dump(aapt2, framework)[1]
    target = dump(aapt2, wizard)[0]
    ours = dump(aapt2, overlay)[0]
    problems = []
    kept = replaced = branded = 0
    brand = {f"color/{name}": value for name, value in dynamic_colours().items()}
    for name, configs in target.items():
        if not name.startswith("color/"):
            continue
        for config, value in configs.items():
            label = f"{name} ({config or 'default'})"
            if name in brand:
                # The accent roles are Astraloid by design: the wizard keeps the brand palette
                # whatever the wallpaper is, so a factory reset cannot open it on another one.
                if parse(ours.get(name, {}).get(config, "")) != parse(brand[name]):
                    problems.append(f"{label} is not frozen to the Astraloid palette")
                else:
                    branded += 1
                continue
            if dynamic(name, value, system):
                kept += 1
                continue
            colour = parse(value)
            if colour is None or LIBRARY.match(name) or kind(colour) != "foreign":
                continue
            mine = parse(ours.get(name, {}).get(config, ""))
            if mine is None or kind(mine) == "foreign":
                problems.append(f"{label} is a fixed colour of the upstream brand")
            else:
                replaced += 1
    # The overlay may restore a wallpaper colour in another configuration, never freeze one.
    for name, configs in ours.items():
        if not name.startswith("color/") or name in brand:
            continue
        if name not in target:
            problems.append(f"{name} is not a colour of the wizard")
            continue
        for config, value in configs.items():
            upstream = target[name].get(config, target[name].get("", ""))
            if dynamic(name, upstream, system) and not dynamic(name, value, system):
                problems.append(f"{name} ({config or 'default'}) freezes a wallpaper colour")
    if not kept:
        problems.append("no wallpaper colour found in the wizard: the check reads nothing")
    if problems:
        raise SystemExit("setup wizard colours:\n" + "\n".join(problems))
    print(
        f"setup wizard colours: {kept} follow the wallpaper, {replaced} fixed ones replaced, "
        f"{branded} frozen to the Astraloid palette"
    )


def main(argv: list[str]) -> None:
    if argv[:1] == ["generate"] and len(argv) in (2, 3):
        generate(*argv[1:])
    elif len(argv) == 3 and argv[0] == "audit":
        audit(*argv[1:])
    elif len(argv) == 5 and argv[0] == "check":
        check(*argv[1:])
    else:
        raise SystemExit(
            "usage: wizard-colors.py generate <res> [<SetupWizard>] | audit <SetupWizard> <res>"
            " | check <aapt2> <framework-res> <wizard> <overlay>"
        )


if __name__ == "__main__":
    main(sys.argv[1:])
