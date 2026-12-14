import json
from collections.abc import Callable
from pathlib import Path
from typing import Any

import pytest


def write_pack(tmp_path: Path, apps: object) -> Path:
    pack = tmp_path / "pack.json"
    pack.write_text(json.dumps({"apps": apps}), encoding="utf-8")
    return pack


def test_one_file_per_app(script: Callable[[str], Any], tmp_path: Path) -> None:
    module = script("split-pack.py")
    out = tmp_path / "apps"
    out.mkdir()
    (out / "stale.json").write_text("{}", encoding="utf-8")
    pack = write_pack(tmp_path, [{"id": "a.b", "n": 1}, {"id": "a.b", "n": 2}, {"id": "12"}])
    assert module.main(["split-pack.py", str(pack), str(out)]) == 0
    assert sorted(path.name for path in out.iterdir()) == ["12.json", "a.b.json"]
    assert json.loads((out / "a.b.json").read_text(encoding="utf-8")) == {"id": "a.b", "n": 1}


@pytest.mark.parametrize("apps", [[], [{"id": "../x"}], [{"id": ".x"}], [{"id": 3}], [{}], 3])
def test_bad_pack_is_refused(script: Callable[[str], Any], tmp_path: Path, apps: object) -> None:
    module = script("split-pack.py")
    pack = write_pack(tmp_path, apps)
    out = tmp_path / "apps"
    assert module.main(["split-pack.py", str(pack), str(out)]) == 1
    assert not out.exists()


def test_usage(script: Callable[[str], Any]) -> None:
    assert script("split-pack.py").main(["split-pack.py"]) == 2
