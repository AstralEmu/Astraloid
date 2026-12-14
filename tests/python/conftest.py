"""Fixtures shared by the tests of the Python build helpers.

The scripts carry a hyphen in their file name, so they cannot be imported by
name: load_script loads one by path. The Pillow stub replaces PIL before
scripts/recovery-art.py runs, so the suite needs neither Pillow nor an image
codec; the generated pictures are committed.
"""

import importlib.util
import sys
from collections.abc import Callable
from pathlib import Path
from types import ModuleType
from typing import Any

import pil_stub
import pytest

ROOT = Path(__file__).resolve().parents[2]
SCRIPTS = ROOT / "scripts"


def load_script(name: str) -> Any:
    """Load scripts/<name> as a fresh module."""
    path = SCRIPTS / name
    module_name = name.removesuffix(".py").replace("-", "_")
    spec = importlib.util.spec_from_file_location(module_name, path)
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


@pytest.fixture
def script() -> Callable[[str], Any]:
    return load_script


@pytest.fixture
def scripts_dir() -> Path:
    return SCRIPTS


@pytest.fixture
def pil(monkeypatch: pytest.MonkeyPatch) -> ModuleType:
    """Install the Pillow stub as PIL and PIL.Image for the duration of a test."""
    package = pil_stub.build()
    monkeypatch.setitem(sys.modules, "PIL", package)
    monkeypatch.setitem(sys.modules, "PIL.Image", package.Image)
    return package
