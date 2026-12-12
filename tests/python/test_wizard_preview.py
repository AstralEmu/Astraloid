"""The setup wizard preview picture is the centre of the Astraloid default wallpaper.

Upstream SetupWizard shows packages/apps/SetupWizard/.../theme_preview_wallpaper.jpg (412x412,
teal gradient) behind the notification demo of the Theme step. AstraloidSetupWizardOverlay
replaces it with the centred square of the default wallpaper, resized to the same 412x412.

Regenerate: crop the centred square of the wallpaper (box_for), resize to 412 with LANCZOS,
save as JPEG quality 95, subsampling 0.
"""

from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[2]
BRANDING = ROOT / "overlay" / "branding"
WALLPAPER = BRANDING / "wallpaper" / "res" / "drawable-nodpi" / "default_wallpaper.jpg"
PREVIEW = BRANDING / "setupwizard" / "res" / "drawable-nodpi" / "theme_preview_wallpaper.jpg"
SIZE = 412
TOLERANCE = 24  # worst channel error allowed between two JPEG encodings of the same crop


def box_for(width: int, height: int) -> tuple[int, int, int, int]:
    side = min(width, height)
    left = (width - side) // 2
    top = (height - side) // 2
    return (left, top, left + side, top + side)


def jpeg_size(data: bytes) -> tuple[int, int]:
    """Read width and height from the first start-of-frame marker, without a codec."""
    assert data[:2] == b"\xff\xd8"
    index = 2
    while index < len(data):
        assert data[index] == 0xFF
        marker = data[index + 1]
        length = int.from_bytes(data[index + 2 : index + 4], "big")
        if marker in (0xC0, 0xC1, 0xC2):
            height = int.from_bytes(data[index + 5 : index + 7], "big")
            width = int.from_bytes(data[index + 7 : index + 9], "big")
            return width, height
        index += 2 + length
    raise AssertionError("no start-of-frame marker")


def test_box_for() -> None:
    assert box_for(2560, 1440) == (560, 0, 2000, 1440)
    assert box_for(100, 100) == (0, 0, 100, 100)
    assert box_for(1440, 2560) == (0, 560, 1440, 2000)


def test_preview_size() -> None:
    assert jpeg_size(PREVIEW.read_bytes()) == (SIZE, SIZE)


def test_preview_is_the_wallpaper_centre() -> None:
    image_module = pytest.importorskip(
        "PIL.Image", reason="Pillow is needed to decode the pictures"
    )
    with image_module.open(WALLPAPER) as source, image_module.open(PREVIEW) as preview:
        expected = (
            source.convert("RGB")
            .crop(box_for(*source.size))
            .resize((SIZE, SIZE), image_module.LANCZOS)
        )
        actual = preview.convert("RGB")
    assert actual.size == expected.size
    worst = max(
        abs(a - b)
        for pa, pb in zip(actual.getdata(), expected.getdata(), strict=True)
        for a, b in zip(pa, pb, strict=True)
    )
    assert worst <= TOLERANCE
