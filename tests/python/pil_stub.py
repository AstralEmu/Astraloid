"""A small Pillow stand-in for the recovery-art tests.

It implements only the calls scripts/recovery-art.py makes and records them, so
the suite behaves the same with or without Pillow installed.
"""

from __future__ import annotations

from collections.abc import Callable, Iterable, Sequence
from pathlib import Path
from types import ModuleType
from typing import Any

Pixel = tuple[int, ...]


class Image:
    """An in-memory picture: pixels for RGB/L, call records for the rest."""

    def __init__(
        self,
        width: int = 8,
        height: int = 6,
        mode: str = "RGB",
        data: Iterable[Any] | None = None,
    ) -> None:
        self.width = width
        self.height = height
        self.mode = mode
        self.data: list[Any] = list(data) if data is not None else []
        self.pasted: list[tuple[Any, Any, Any]] = []
        self.alpha: Any = None
        self.quantized: int | None = None

    @property
    def size(self) -> tuple[int, int]:
        return self.width, self.height

    def convert(self, mode: str = "RGB") -> Image:
        return Image(self.width, self.height, mode, self.data)

    def get_flattened_data(self) -> list[Pixel]:
        return list(self.data)

    def putdata(self, data: Iterable[Pixel]) -> None:
        self.data = list(data)

    def paste(self, source: Any, box: Any = None, mask: Any = None) -> None:
        self.pasted.append((source, box, mask))

    def save(self, path: Any, **options: Any) -> None:
        Path(path).write_bytes(b"stub png")

    def getchannel(self, channel: str) -> Image:
        return Image(self.width, self.height, "L", [128] * (self.width * self.height))

    def putalpha(self, alpha: Any) -> None:
        self.alpha = alpha

    def point(self, lut: Callable[[int], int]) -> Image:
        assert callable(lut), "the scripts only pass a callable lookup table"
        return Image(self.width, self.height, self.mode, [lut(value) for value in self.data])

    def quantize(self, colors: int = 256) -> Image:
        quantized = Image(self.width, self.height, "P", self.data)
        quantized.quantized = colors
        return quantized

    def __enter__(self) -> Image:
        return self

    def __exit__(self, *exc_info: object) -> None:
        return None


def open_image(fp: Any, mode: str = "r", formats: Sequence[str] | None = None) -> Image:
    """Stand-in for Image.open: a fixed picture for a file, a blank one for bytes."""
    if isinstance(fp, Path):
        return Image(4, 3, "RGB", [(156, 39, 176), (255, 0, 255), (1, 2, 3)])
    return Image(4, 4, "RGBA")


def new_image(mode: str, size: tuple[int, int], color: Any = None) -> Image:
    """Stand-in for Image.new."""
    return Image(size[0], size[1], mode)


def build() -> Any:
    """Return a fresh PIL package holding one PIL.Image module."""
    package: Any = ModuleType("PIL")
    image: Any = ModuleType("PIL.Image")
    image.Image = Image
    image.open = open_image
    image.new = new_image
    package.Image = image
    return package
