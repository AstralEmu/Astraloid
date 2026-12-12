#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""Write one GitHub app as <id>.json, the layout of Obtainium's app_data.

The entry carries no version: Obtainium resolves the latest stable release itself
on the device. An entry of the same id (from the emulation pack) is replaced.
"""

import json
import os
import re
import sys

# Same rule as split-pack.py: a safe file name and a word of PRODUCT_COPY_FILES.
APP_ID = re.compile(r"[A-Za-z0-9_][A-Za-z0-9._-]*")
REPO = re.compile(r"[A-Za-z0-9._-]+/[A-Za-z0-9._-]+")


def entry(app_id: str, repo: str, name: str, category: str) -> dict[str, object]:
    if not APP_ID.fullmatch(app_id):
        raise ValueError(f"unsafe app id: {app_id!r}")
    if not REPO.fullmatch(repo) or ".." in repo:
        raise ValueError(f"not a GitHub owner/name repository: {repo!r}")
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
        "versionDetection": True,
        "releaseDateAsVersion": False,
        "useVersionCodeAsOSVersion": False,
        "apkFilterRegEx": "",
        "invertAPKFilter": False,
        "autoApkFilterByArch": True,
        "appName": "",
        "appAuthor": "",
        "shizukuPretendToBeGooglePlay": False,
        "allowInsecure": False,
        "exemptFromBackgroundUpdates": False,
        "skipUpdateNotifications": False,
        "about": "",
        "refreshBeforeDownload": True,
        "includeZips": False,
        "zippedApkFilterRegEx": "",
    }
    return {
        "id": app_id,
        "url": f"https://github.com/{repo}",
        "author": repo.split("/", 1)[0],
        "name": name,
        "preferredApkIndex": 0,
        "additionalSettings": json.dumps(settings),
        "categories": [category],
        "allowIdChange": False,
        "overrideSource": "GitHub",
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
    if len(argv) != 6:
        sys.stderr.write(
            f"usage: {os.path.basename(argv[0])} <directory> <app id> <owner/name> <name> <category>\n"
        )
        return 2
    directory, app_id, repo, name, category = argv[1:]
    try:
        data = entry(app_id, repo, name, category)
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
