#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""Every translatable string Astraloid adds or rebrands exists in every Android locale."""

import json
import os
import re
import sys
import unicodedata
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(sys.argv[1])
OVERLAY = ROOT / "overlay"
UI = OVERLAY / "thor-assistant/ui/src/lib"
# Product names are the same in every language.
BRANDS = {"Thor Assistant", "Thor EQ", "Shizuku"}
# Overlays of LineageOS apps also need the locales only LineageOS translates.
LINEAGE_OVERLAYS = {
    OVERLAY / "branding" / n / "res" for n in ("parts", "sdk", "setupwizard", "updater")
}
# Upstream projects the overlays replace strings of, relative to the synced tree.
UPSTREAM = (
    "packages/apps/LineageParts/res",
    "lineage-sdk/lineage/res/res",
    "packages/apps/SetupWizard/app/src/main/res",
    "packages/apps/Updater/app/src/main/res",
)
LOCALE_DIR = re.compile(r"values-([a-z]{2,3}(-r[A-Z]{2})?|b\+[a-z]{2,3}(\+[A-Za-z0-9]+)+)")
PLACEHOLDER = re.compile(r"%(?:\d+\$)?[sd]|\{\w+\}")

errors: list[str] = []


def listed(name: str) -> list[str]:
    lines = (ROOT / "tests/i18n" / name).read_text().splitlines()
    return [line for line in lines if line and not line.startswith("#")]


AOSP = listed("locales.txt")
LINEAGE = listed("locales-lineage.txt")


def ui_tag(locale: str) -> str | None:
    """The UI translation file serving an Android locale; None means the English source."""
    if locale.startswith("en"):
        return None
    if locale == "b+sr+Latn":
        return "sr-Latn"
    base, _, region = locale.partition("-r")
    if base == "zh":
        return {"CN": "zh-CN", "HK": "zh-HK"}.get(region, "zh-TW")
    if base == "pt":
        return "pt-PT" if region == "PT" else "pt-BR"
    if base == "es":
        return "es" if region in ("", "ES") else "es-US"
    if base == "fr":
        return "fr-CA" if region == "CA" else "fr"
    return base


def strings(path: Path) -> dict[str, str]:
    """Translatable strings of one resource file, xliff children included."""
    found = {}
    for node in ET.parse(path).getroot().iter("string"):
        if node.get("translatable") != "false":
            found[node.get("name", "")] = "".join(node.itertext())
    return found


def resource_strings(directory: Path) -> dict[str, str]:
    found: dict[str, str] = {}
    for path in sorted(directory.glob("*strings*.xml")):
        found.update(strings(path))
    return found


def compare(where: str, source: dict[str, str], translated: dict[str, str]) -> None:
    missing = sorted(set(source) - set(translated))
    if missing:
        errors.append(f"{where}: missing {len(missing)} key(s): {', '.join(missing[:5])}")
    unknown = sorted(set(translated) - set(source))
    if unknown:
        errors.append(f"{where}: unknown key(s): {', '.join(unknown[:5])}")
    for key in set(source) & set(translated):
        if sorted(PLACEHOLDER.findall(source[key])) != sorted(PLACEHOLDER.findall(translated[key])):
            errors.append(f"{where}: {key}: placeholders differ from the English source")
        if not translated[key].strip():
            errors.append(f"{where}: {key}: empty")


def check_resources() -> set[str]:
    declared: set[str] = set()
    directories = sorted({p.parent.parent for p in OVERLAY.rglob("res/values/*strings*.xml")})
    for res in directories:
        source = resource_strings(res / "values")
        declared |= set(source)
        if not source:
            continue
        wanted = AOSP + (LINEAGE if res in LINEAGE_OVERLAYS else [])
        for locale in wanted:
            directory = res / f"values-{locale}"
            compare(str(directory.relative_to(ROOT)), source, resource_strings(directory))
    return declared


def check_patches(declared: set[str]) -> None:
    """Strings a patch adds to an app are translated by a static overlay, never by the patch."""
    for patch in sorted(OVERLAY.rglob("*.patch")):
        target = ""
        for line in patch.read_text().splitlines():
            if line.startswith("+++ "):
                target = line[4:]
                if "/res/values-" in target and "string" in target:
                    errors.append(f"{patch.name}: translation inside a patch: {target}")
                continue
            added = re.match(r'\+\s*<string name="(\w+)"(?![^>]*translatable="false")', line)
            if added and "/res/values/" in target and added[1] not in declared:
                errors.append(f"{patch.name}: {added[1]} has no overlay in overlay/")


def check_ui() -> None:
    source_text = (UI / "i18n.ts").read_text()
    block = source_text.split("const en = {", 1)[1].split("} as const", 1)[0]
    pairs = re.findall(r"""^\s*'([\w.]+)':\s*(?:'([^'\n]*)'|"([^"\n]*)"),$""", block, re.M)
    source = {key: single or double for key, single, double in pairs}
    if not source:
        errors.append("i18n.ts: no English source string found")
    for tag in sorted({t for t in map(ui_tag, AOSP) if t}):
        path = UI / "locales" / f"{tag}.json"
        if not path.is_file():
            errors.append(f"{path.relative_to(ROOT)}: missing")
            continue
        compare(str(path.relative_to(ROOT)), source, json.loads(path.read_text()))


def check_literals() -> None:
    """Java and manifests show resources, not literals."""
    call = re.compile(r'set(?:ContentTitle|ContentText|Title|Text)\(\s*"([^"]*)"')
    for path in sorted(OVERLAY.rglob("*.java")):
        for text in call.findall(path.read_text()):
            if text and text not in BRANDS:
                errors.append(f"{path.relative_to(ROOT)}: literal shown to the user: {text!r}")
    for path in sorted(OVERLAY.rglob("AndroidManifest.xml")):
        for text in re.findall(r'android:(?:label|description)="([^@"][^"]*)"', path.read_text()):
            if text not in BRANDS:
                errors.append(f"{path.relative_to(ROOT)}: literal label: {text!r}")


def width(text: str) -> int:
    """Columns a label takes: East Asian wide characters count twice, combining marks not
    at all; placeholders are filled at run time and are not counted."""
    total = 0
    for char in PLACEHOLDER.sub("", text):
        if unicodedata.category(char) not in ("Mn", "Me", "Cf"):
            total += 2 if unicodedata.east_asian_width(char) in ("W", "F") else 1
    return total


def shown(value: str) -> str:
    """A resource value as Android displays it: \\uXXXX, \\' and \\" resolved."""
    value = re.sub(r"\\u([0-9a-fA-F]{4})", lambda m: chr(int(m[1], 16)), value)
    value = re.sub(r"\\(.)", r"\1", value)
    return value.encode("utf-16", "surrogatepass").decode("utf-16")


def check_lengths() -> None:
    """Every label stays a short one: within its budget, without a sentence period."""
    budgets = json.loads((ROOT / "tests/i18n/budgets.json").read_text())
    labels = []
    for path in sorted(OVERLAY.rglob("res/values*/*strings*.xml")):
        for key, value in strings(path).items():
            # A string built of xliff parts is a version or a date, not a label.
            if "<xliff:g" not in path.read_text() or key in budgets:
                labels.append((str(path.relative_to(ROOT)), key, shown(value)))
    source_text = (UI / "i18n.ts").read_text()
    block = source_text.split("const en = {", 1)[1].split("} as const", 1)[0]
    for key, single, double in re.findall(
        r"""^\s*'([\w.]+)':\s*(?:'([^'\n]*)'|"([^"\n]*)"),$""", block, re.M
    ):
        labels.append(("i18n.ts", key, single or double))
    for path in sorted((UI / "locales").glob("*.json")):
        for key, value in json.loads(path.read_text()).items():
            labels.append((str(path.relative_to(ROOT)), key, value))
    for where, key, value in labels:
        if key not in budgets:
            errors.append(f"{where}: {key}: no length budget in tests/i18n/budgets.json")
        elif width(value) > budgets[key]:
            errors.append(f"{where}: {key}: {width(value)} columns, budget {budgets[key]}: {value}")
        if value.rstrip().endswith((".", "\u3002", "\u0589", "\u0964")):
            errors.append(f"{where}: {key}: a label has no period: {value}")


def check_tree() -> None:
    """The tracked locale lists still match the synced tree, when this host has one."""
    home = os.environ.get("ASTRALOID_HOME") or os.path.join(
        os.environ.get("XDG_CACHE_HOME") or os.path.expanduser("~/.cache"), "astraloid"
    )
    tree = Path(home, "tree")
    framework = tree / "frameworks/base/core/res/res"
    if not framework.is_dir():
        print("i18n: no synced tree here: the tracked locale lists were not compared with it")
        return
    aosp = {p.name[7:] for p in framework.iterdir() if LOCALE_DIR.fullmatch(p.name)}
    if aosp != set(AOSP):
        errors.append(f"locales.txt differs from the tree: {sorted(aosp ^ set(AOSP))}")
    for upstream in UPSTREAM:
        for p in (tree / upstream).glob("values-*"):
            if (
                LOCALE_DIR.fullmatch(p.name)
                and list(p.glob("*strings*.xml"))
                and p.name[7:] not in AOSP + LINEAGE
            ):
                errors.append(f"{upstream}/{p.name}: locale missing from locales-lineage.txt")


check_patches(check_resources())
check_ui()
check_lengths()
check_literals()
check_tree()
if errors:
    print("\n".join(errors[:40]), file=sys.stderr)
    sys.exit(f"error: {len(errors)} i18n problem(s)")
