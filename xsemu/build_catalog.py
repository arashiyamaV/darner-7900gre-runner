#!/usr/bin/env python3
"""Builds xsemu/catalog.json: XSEmu's own runner catalog with the darner-7900gre entry added.

XSEmu Launcher reads one runner catalog. Pointing its `runners/catalogUrl` setting at this file's raw
URL gives the launcher every runner XSEmu lists plus this one, so nothing is lost. The GitHub workflow
.github/workflows/xsemu-catalog.yml runs this daily, so XSEmu's own pins keep moving here too.

  python3 xsemu/build_catalog.py                    merge, keep this entry's pin
  python3 xsemu/build_catalog.py --repin            also move the pin to Darner's newest release
                                                    that publishes a SHA-256 for darner.exe
  python3 xsemu/build_catalog.py --upstream FILE    merge with a local copy instead of fetching

Standard library only. The output is written the way XSEmu's scripts/runner_catalog.py writes its own
catalog (two-space indents, a list or object on one line when it fits in 120 columns).
"""

from __future__ import annotations

import argparse
import json
import os
import re
import sys
import urllib.request
from pathlib import Path

HERE = Path(__file__).resolve().parent
ENTRY = HERE / "darner-7900gre.json"
OUT = HERE / "catalog.json"
UPSTREAM = "https://raw.githubusercontent.com/zortos293/XSEmu/main/runners/catalog.json"
RELEASES = "https://api.github.com/repos/{repo}/releases?per_page=10"
# The oldest release this entry's arguments were checked against (FSR frame generation at relay 0 on AMD).
MIN_TAG = "v2026.12.03.02"
WIDTH = 120


def fetch(url: str) -> bytes:
    headers = {"User-Agent": "darner-7900gre-runner", "Accept": "application/vnd.github+json"}
    token = os.environ.get("GITHUB_TOKEN")
    if token and "api.github.com" in url:
        headers["Authorization"] = f"Bearer {token}"
    with urllib.request.urlopen(urllib.request.Request(url, headers=headers), timeout=30) as response:
        return response.read()


def dumps(value) -> str:
    return _dump(value, 0, 0) + "\n"


def _dump(value, indent: int, used: int) -> str:
    flat = json.dumps(value, ensure_ascii=False, separators=(", ", ": "))
    if not isinstance(value, (list, dict)) or not value or indent + used + len(flat) <= WIDTH:
        return flat
    pad = " " * (indent + 2)
    if isinstance(value, list):
        items = [pad + _dump(item, indent + 2, 0) for item in value]
        return "[\n" + ",\n".join(items) + "\n" + " " * indent + "]"
    items = []
    for key, item in value.items():
        head = json.dumps(key, ensure_ascii=False) + ": "
        items.append(pad + head + _dump(item, indent + 2, len(head)))
    return "{\n" + ",\n".join(items) + "\n" + " " * indent + "}"


def tag_key(tag: str):
    """v2026.12.03.02 -> (2026, 12, 3, 2); anything else sorts first."""
    m = re.fullmatch(r"v(\d{4})\.(\d\d)\.(\d\d)\.(\d\d)", tag)
    return tuple(int(x) for x in m.groups()) if m else (0,)


def repin(entry: dict) -> str | None:
    """Moves entry's pin to the newest plain release (vYYYY.MM.DD.NN, not a draft, a pre-release or a
    -test build) whose darner.exe has a published SHA-256. Returns a line saying what moved, or None."""
    releases = json.loads(fetch(RELEASES.format(repo=entry["repo"])))
    best = None
    for release in releases:
        tag = release.get("tag_name", "")
        if release.get("draft") or release.get("prerelease") or tag_key(tag) == (0,):
            continue
        asset = next((a for a in release.get("assets", []) if a.get("name") == entry["assetName"]), None)
        digest = (asset or {}).get("digest") or ""
        if not digest.startswith("sha256:") or not re.fullmatch(r"[0-9a-f]{64}", digest[7:]):
            continue
        if best is None or tag_key(tag) > tag_key(best[0]):
            best = (tag, digest[7:])
    if best is None or tag_key(best[0]) <= tag_key(entry["releaseTag"]) or tag_key(best[0]) < tag_key(MIN_TAG):
        return None
    old = entry["releaseTag"]
    entry["releaseTag"], entry["assetSha256"] = best
    return f"darner-7900gre: {old} -> {best[0]} (sha256 {best[1]})"


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--repin", action="store_true", help="move the pin to Darner's newest release with a digest")
    parser.add_argument("--upstream", type=Path, help="a local copy of XSEmu's runners/catalog.json")
    args = parser.parse_args()

    upstream = json.loads(args.upstream.read_text(encoding="utf-8") if args.upstream else fetch(UPSTREAM))
    if upstream.get("schemaVersion") != 1 or not isinstance(upstream.get("runners"), list) or not upstream["runners"]:
        print("XSEmu's catalog is not schemaVersion 1 with runners; nothing written", file=sys.stderr)
        return 1
    entry = json.loads(ENTRY.read_text(encoding="utf-8"))
    if args.repin:
        moved = repin(entry)
        if moved:
            ENTRY.write_text(dumps(entry), encoding="utf-8")
            print(moved)
    runners = [r for r in upstream["runners"] if r.get("id") != entry["id"]]
    runners.append(entry)
    catalog = dict(upstream)
    catalog["runners"] = runners
    text = dumps(catalog)
    if OUT.exists() and OUT.read_text(encoding="utf-8") == text:
        print(f"unchanged: {len(runners)} runners")
        return 0
    OUT.write_text(text, encoding="utf-8")
    print(f"wrote {OUT.name}: {len(runners)} runners")
    return 0


if __name__ == "__main__":
    sys.exit(main())
