import json
from collections.abc import Callable
from pathlib import Path
from typing import Any

import pytest


def test_entry_replaces_the_pack_entry(script: Callable[[str], Any], tmp_path: Path) -> None:
    module = script("list-entry.py")
    (tmp_path / "com.example.app.json").write_text("{}", encoding="utf-8")
    argv = ["list-entry.py", str(tmp_path), "com.example.app", "owner/name", "Name", "Frontend"]
    assert module.main(argv) == 0
    data = json.loads((tmp_path / "com.example.app.json").read_text(encoding="utf-8"))
    assert data["id"] == "com.example.app"
    assert data["url"] == "https://github.com/owner/name"
    assert data["categories"] == ["Frontend"]
    assert data["installedVersion"] is None
    settings = json.loads(data["additionalSettings"])
    assert settings["includePrereleases"] is False
    assert settings["trackOnly"] is False


@pytest.mark.parametrize(
    ("app_id", "repo", "name", "category"),
    [
        ("../x", "owner/name", "N", "C"),
        ("a.b", "owner", "N", "C"),
        ("a.b", "owner/../name", "N", "C"),
        ("a.b", "owner/name", "", "C"),
        ("a.b", "owner/name", "N", ""),
    ],
)
def test_bad_input_is_refused(
    script: Callable[[str], Any], tmp_path: Path, app_id: str, repo: str, name: str, category: str
) -> None:
    out = tmp_path / "apps"
    argv = ["list-entry.py", str(out), app_id, repo, name, category]
    assert script("list-entry.py").main(argv) == 1
    assert not out.exists()


def test_gitlab_project_with_an_apk_filter(script: Callable[[str], Any], tmp_path: Path) -> None:
    url = "https://gitlab.com/owner/name"
    argv = ["list-entry.py", str(tmp_path), "a.b", url, "N", "C", r"^N-[0-9.]+\.apk$"]
    assert script("list-entry.py").main(argv) == 0
    data = json.loads((tmp_path / "a.b.json").read_text(encoding="utf-8"))
    assert (data["url"], data["author"], data["overrideSource"]) == (url, "owner", "GitLab")
    assert json.loads(data["additionalSettings"])["apkFilterRegEx"] == r"^N-[0-9.]+\.apk$"


@pytest.mark.parametrize(
    ("repo", "apk_filter"),
    [
        ("https://example.org/owner/name", ""),
        ("https://gitlab.com/owner", ""),
        ("https://gitlab.com/owner/..", ""),
        ("owner/name", "("),
    ],
)
def test_bad_source_or_filter_is_refused(
    script: Callable[[str], Any], tmp_path: Path, repo: str, apk_filter: str
) -> None:
    out = tmp_path / "apps"
    argv = ["list-entry.py", str(out), "a.b", repo, "N", "C", apk_filter]
    assert script("list-entry.py").main(argv) == 1
    assert not out.exists()


def test_note_is_shown_with_the_app(script: Callable[[str], Any], tmp_path: Path) -> None:
    argv = ["list-entry.py", str(tmp_path), "a.b", "owner/name", "N", "C", "", "Optional."]
    assert script("list-entry.py").main(argv) == 0
    data = json.loads((tmp_path / "a.b.json").read_text(encoding="utf-8"))
    assert json.loads(data["additionalSettings"])["about"] == "Optional."


def test_version_tracked_by_release_tag(script: Callable[[str], Any], tmp_path: Path) -> None:
    argv = ["list-entry.py", str(tmp_path), "a.b", "owner/name", "N", "C", "", "", "release"]
    assert script("list-entry.py").main(argv) == 0
    data = json.loads((tmp_path / "a.b.json").read_text(encoding="utf-8"))
    assert json.loads(data["additionalSettings"])["versionDetection"] is False
    assert script("list-entry.py").main([*argv[:-1], "tag"]) == 1


def test_unwritable_directory(script: Callable[[str], Any], tmp_path: Path) -> None:
    blocker = tmp_path / "file"
    blocker.write_text("", encoding="utf-8")
    argv = ["list-entry.py", str(blocker / "apps"), "a.b", "owner/name", "N", "C"]
    assert script("list-entry.py").main(argv) == 1


def test_usage(script: Callable[[str], Any]) -> None:
    assert script("list-entry.py").main(["list-entry.py"]) == 2
