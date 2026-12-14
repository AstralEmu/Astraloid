#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""Write one GitHub or GitLab app as <id>.json, the layout of Obtainium's app_data.

The entry carries no version: Obtainium resolves the latest stable release itself
on the device. An entry of the same id (from the emulation pack) is replaced.

The source is a GitHub owner/name, or the https://gitlab.com/ URL of a project.
An optional regular expression selects one APK among those of a release, and an
optional note is shown with the app in Obtainium. A last argument "release" is for
an APK whose version name does not follow the release tag: Obtainium then records
the tag it installed instead of comparing it with the installed version name.
"""

import json
import os
import re
import sys

# Same rule as split-pack.py: a safe file name and a word of PRODUCT_COPY_FILES.
APP_ID = re.compile(r"[A-Za-z0-9_][A-Za-z0-9._-]*")
REPO = re.compile(r"[A-Za-z0-9._-]+/[A-Za-z0-9._-]+")
GITLAB = "https://gitlab.com/"


def source(repo: str) -> tuple[str, str, str]:
    """Return the Obtainium source name, the project URL and its owner."""
    path = repo.removeprefix(GITLAB)
    if not REPO.fullmatch(path) or ".." in path:
        raise ValueError(f"not a GitHub owner/name or a GitLab project URL: {repo!r}")
    owner = path.split("/", 1)[0]
    if path == repo:
        return "GitHub", f"https://github.com/{repo}", owner
    return "GitLab", repo, owner


def entry(
    app_id: str,
    repo: str,
    name: str,
    category: str,
    apk_filter: str = "",
    about: str = "",
    track: str = "",
) -> dict[str, object]:
    if not APP_ID.fullmatch(app_id):
        raise ValueError(f"unsafe app id: {app_id!r}")
    provider, url, author = source(repo)
    if track not in ("", "release"):
        raise ValueError(f"unknown version tracking: {track!r}")
    try:
        re.compile(apk_filter)
    except re.error as error:
        raise ValueError(f"invalid APK filter {apk_filter!r}: {error}") from error
    if not name or not category:
        raise ValueError("the name and the category are required")
    settings = {
        "includePrereleases": False,
        "fallbackToOlderReleases": True,
        "filterReleaseTitlesByRegEx": "",
        "filterReleaseNotesByRegEx": "",
        "verifyLatestTag": False,
        "sortMethodChoice": "date",
        "useLatestAssetDateAsReleaseDate": False,
        "releaseTitleAsVersion": False,
        "github-creds": "",
        "GHReqPrefix": "",
        "trackOnly": False,
        "versionExtractionRegEx": "",
        "matchGroupToUse": "",
        "versionDetection": track != "release",
        "releaseDateAsVersion": False,
        "useVersionCodeAsOSVersion": False,
        "apkFilterRegEx": apk_filter,
        "invertAPKFilter": False,
        "autoApkFilterByArch": True,
        "appName": "",
        "appAuthor": "",
        "shizukuPretendToBeGooglePlay": False,
        "allowInsecure": False,
        "exemptFromBackgroundUpdates": False,
        "skipUpdateNotifications": False,
        "about": about,
        "refreshBeforeDownload": True,
        "includeZips": False,
        "zippedApkFilterRegEx": "",
    }
    return {
        "id": app_id,
        "url": url,
        "author": author,
        "name": name,
        "preferredApkIndex": 0,
        "additionalSettings": json.dumps(settings),
        "categories": [category],
        "allowIdChange": False,
        "overrideSource": provider,
        "installedVersion": None,
        "latestVersion": None,
        "apkUrls": "[]",
        "otherAssetUrls": "[]",
        "lastUpdateCheck": None,
        "pinned": False,
        "releaseDate": None,
        "changeLog": None,
        "releaseUrl": None,
        "pendingRepoRenameUrl": None,
    }


def main(argv: list[str]) -> int:
    if len(argv) not in (6, 7, 8, 9):
        sys.stderr.write(
            f"usage: {os.path.basename(argv[0])} <directory> <app id> <owner/name|gitlab URL> <name> <category> [APK regex] [note] [release]\n"
        )
        return 2
    directory, app_id, repo, name, category = argv[1:6]
    try:
        data = entry(app_id, repo, name, category, *argv[6:])
        os.makedirs(directory, exist_ok=True)
        with open(os.path.join(directory, app_id + ".json"), "w", encoding="utf-8") as stream:
            json.dump(data, stream)
    except (OSError, ValueError) as error:
        sys.stderr.write(f"error: {error}\n")
        return 1
    print(f"listed {app_id} from {repo}")
    return 0


if __name__ == "__main__":  # pragma: no cover
    sys.exit(main(sys.argv))
