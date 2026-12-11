#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""Brand colours of the first-boot setup wizard.

The wizard theme (SudThemeGlifExpressive over Material3 DynamicColors) takes every accent colour
from app resources that point at the system palette, so the overlay has to replace each of them.

    wizard-colors.py generate <res directory of the overlay>
    wizard-colors.py check <aapt2> <framework-res.apk> <wizard.apk> <overlay.apk>

"check" fails when the built wizard still takes an accent colour from the system, or when the
overlay names a colour the wizard does not have.
"""

import re
import subprocess  # nosec B404
import sys
from pathlib import Path

BLUE = "#3D56C4"  # midnight blue of the branding (overlay/branding/recovery/colors.patch)
YELLOW = "#F2D974"  # yellow of the logo
WHITE = "#FFFFFF"
BLACK = "#000000"
SHADES = (0, 10, 50, 100, 200, 300, 400, 500, 600, 700, 800, 900, 1000)
SUD_SHADES = {1: (0, 100, 200, 300, 600, 800), 2: (100, 200, 600, 900), 3: (100, 200, 600)}
FAMILIES = ("primary", "secondary", "tertiary")
SEEDS = {"primary": BLUE, "secondary": YELLOW, "tertiary": YELLOW}
ACCENT = re.compile(
    r"color/(system_(on_)?(primary|secondary|tertiary|accent[123]|control_activated"
    r"|palette_key_color_(primary|secondary|tertiary)|inverse_primary|surface_tint)|accent_)"
)
PALETTE = re.compile(r"color/m3_ref_palette_dynamic_(primary|secondary|tertiary)\d+$")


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


def shade(accent: int, number: int) -> str:
    """system_accent<accent>_<number> of the branded palette: shade 0 is white, 1000 black."""
    return tone(SEEDS[FAMILIES[accent - 1]], 100 - number / 10)


def roles(family: str, night: bool) -> dict[str, str]:
    """Material roles of one family. The primary is the branding blue in both themes."""
    seed = SEEDS[family]
    if family == "primary":
        base, on_base = BLUE, WHITE
    elif night:
        base, on_base = YELLOW, tone(YELLOW, 10)
    else:
        base, on_base = tone(YELLOW, 40), WHITE
    return {
        "": base,
        "on_": on_base,
        "_container": tone(seed, 30 if night else 90),
        "on__container": tone(seed, 90 if night else 10),
        "_fixed": tone(seed, 90),
        "_fixed_dim": tone(seed, 80),
        "on__fixed": tone(seed, 10),
        "on__fixed_variant": tone(seed, 30),
        "_dim": tone(seed, 35),
        "_inverse": tone(seed, 40 if night else 80),
    }


def role(family: str, kind: str, night: bool) -> str:
    return roles(family, night)[kind]


def camel(family: str, kind: str) -> str:
    on = "On" if kind.startswith("on_") else ""
    suffix = kind.removeprefix("on_").title().replace("_", "")
    return on + family.title() + suffix


def colours() -> tuple[dict[str, str], dict[str, str]]:
    """The values/ and values-night/ colours."""
    day: dict[str, str] = {}
    night: dict[str, str] = {}

    def both(name: str, light: str, dark: str) -> None:
        day[name] = light
        night[name] = dark

    for number, family in enumerate(FAMILIES, 1):
        for m3 in (0, 10, 20, 30, 40, 50, 60, 70, 80, 90, 95, 98, 99, 100):
            day[f"m3_ref_palette_dynamic_{family}{m3}"] = shade(number, (100 - m3) * 10)
        for sud in SUD_SHADES[number]:
            day[f"sud_system_accent{number}_{sud}"] = shade(number, sud)
        for theme, dark in (("light", False), ("dark", True)):
            for kind in ("", "on_", "_container", "on__container"):
                name = f"{kind[:3] if kind.startswith('on_') else ''}{family}"
                name += kind.removeprefix("on_")
                value = role(family, kind, dark)
                day[f"m3_sys_color_dynamic_{theme}_{name}"] = value
                day[f"sud_system_{name}_{theme}"] = value
            for kind in ("_fixed", "_fixed_dim", "on__fixed", "on__fixed_variant"):
                name = ("on_" if kind.startswith("on_") else "") + family + kind.removeprefix("on_")
                day[f"sud_system_{name}_{theme}"] = role(family, kind, dark)
        for kind in ("_fixed", "_fixed_dim", "on__fixed", "on__fixed_variant"):
            name = ("on_" if kind.startswith("on_") else "") + family + kind.removeprefix("on_")
            day[f"m3_sys_color_dynamic_{name}"] = role(family, kind, False)
            day[f"settingslib_materialColor{camel(family, kind)}"] = role(family, kind, False)
            both(
                f"materialColor{camel(family, kind)}",
                role(family, kind, False),
                role(family, kind, True),
            )
        for kind in ("", "on_", "_container", "on__container"):
            for prefix in ("materialColor", "settingslib_materialColor"):
                both(
                    prefix + camel(family, kind),
                    role(family, kind, False),
                    role(family, kind, True),
                )
        both(
            f"materialColor{family.title()}Dim",
            role(family, "_dim", False),
            role(family, "_dim", True),
        )
        both(f"materialColorPaletteKeyColor{family.title()}", SEEDS[family], SEEDS[family])
    for theme, dark in (("light", False), ("dark", True)):
        day[f"m3_sys_color_dynamic_{theme}_inverse_primary"] = role("primary", "_inverse", dark)
        day[f"sud_system_primary_inverse_{theme}"] = role("primary", "_inverse", dark)
    inverse = (role("primary", "_inverse", False), role("primary", "_inverse", True))
    both("materialColorInversePrimary", *inverse)
    both("settingslib_materialColorPrimaryInverse", *inverse)
    both("materialColorControlActivated", BLUE, BLUE)
    both("materialColorSurfaceTint", BLUE, BLUE)
    both("setup_compat_footer_primary_button_bg_color", BLUE, BLUE)
    both("setup_compat_footer_primary_button_text_color", WHITE, WHITE)
    day["settingslib_accent_device_default_dark"] = shade(1, 100)
    day["settingslib_accent_device_default_light"] = shade(1, 600)
    day["settingslib_accent_primary_device_default"] = shade(1, 100)
    day["settingslib_accent_secondary_device_default"] = shade(2, 100)
    both("settingslib_accent_primary_variant", shade(1, 600), shade(1, 300))
    both("themed_badge_icon_background_color", shade(1, 100), shade(1, 200))
    both("themed_badge_icon_color", shade(1, 700), shade(2, 800))
    both("themed_icon_adaptive_background_color", shade(1, 500), shade(1, 800))
    both("themed_icon_background_color", shade(1, 100), shade(2, 800))
    both("themed_icon_color", shade(1, 700), shade(1, 200))
    # Drawn by the finish page of the wizard itself, over the wallpaper.
    day["finish_swipe_arrow"] = YELLOW
    return day, night


def render(values: dict[str, str]) -> str:
    lines = [
        '<?xml version="1.0" encoding="utf-8"?>',
        "<!-- SPDX-License-Identifier: MPL-2.0 -->",
        "<!-- Generated by scripts/wizard-colors.py: do not edit. -->",
        "<resources>",
    ]
    lines += [f'    <color name="{name}">{values[name]}</color>' for name in sorted(values)]
    return "\n".join([*lines, "</resources>", ""])


def generate(res: str) -> None:
    for directory, values in zip(("values", "values-night"), colours(), strict=True):
        Path(res, directory, "colors.xml").write_text(render(values), encoding="ascii")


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
            current[value[1]] = value[2]
    return resources, names


def check(aapt2: str, framework: str, wizard: str, overlay: str) -> None:
    system = dump(aapt2, framework)[1]
    target = dump(aapt2, wizard)[0]
    ours = dump(aapt2, overlay)[0]
    problems = []
    accents = 0
    for name, configs in target.items():
        if not name.startswith("color/"):
            continue
        for config, value in configs.items():
            # Tone 98 is a colour state list file, not a reference: recognised by its name.
            follows = value.startswith("@0x01") and ACCENT.match(system.get(value[1:], ""))
            if follows or (value.startswith("(file)") and PALETTE.match(name)):
                accents += 1
                if config not in ours.get(name, {}):
                    problems.append(
                        f"{name} ({config or 'default'}) still follows the system palette"
                    )
    problems += [
        f"{name} is not a colour of the wizard"
        for name in ours
        if name.startswith("color/") and name not in target
    ]
    if not accents:
        problems.append("no system accent colour found in the wizard: the check reads nothing")
    if problems:
        raise SystemExit("setup wizard colours:\n" + "\n".join(problems))
    print(f"setup wizard colours: {accents} system accent values replaced")


def main(argv: list[str]) -> None:
    if len(argv) == 2 and argv[0] == "generate":
        generate(argv[1])
    elif len(argv) == 5 and argv[0] == "check":
        check(*argv[1:])
    else:
        raise SystemExit(
            "usage: wizard-colors.py generate <res> | check <aapt2> <framework-res> <wizard> <overlay>"
        )


if __name__ == "__main__":
    main(sys.argv[1:])
