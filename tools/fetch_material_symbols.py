#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Project InfinityX Desktop contributors
"""Fetch the exact Material Symbols Outlined set from Google Fonts."""

from __future__ import annotations

import argparse
import concurrent.futures
import os
from pathlib import Path
import re
import sys
import urllib.error
import urllib.request


ROOT = Path(__file__).resolve().parents[1]
MANIFEST = ROOT / "tools" / "material-symbols.txt"
DESTINATION = ROOT / "assets" / "material-symbols"
URL = (
    "https://fonts.gstatic.com/s/i/short-term/release/"
    "materialsymbolsoutlined/{name}/default/24px.svg"
)
VALID_NAME = re.compile(r"^[a-z0-9_]+$")


def names_from_manifest() -> list[str]:
    names = [line.strip() for line in MANIFEST.read_text().splitlines()]
    names = [name for name in names if name and not name.startswith("#")]
    invalid = [name for name in names if not VALID_NAME.fullmatch(name)]
    if invalid:
        raise ValueError(f"Invalid symbol names: {', '.join(invalid)}")
    if len(names) != len(set(names)):
        raise ValueError("Duplicate symbol name in manifest")
    return sorted(names)


def valid_svg(data: bytes) -> bool:
    text = data.lstrip()
    return text.startswith(b"<svg") and b"viewBox=" in text and b"<path" in text


def fetch(name: str, force: bool) -> tuple[str, str]:
    target = DESTINATION / f"{name}.svg"
    if not force and target.exists() and valid_svg(target.read_bytes()):
        return name, "cached"

    request = urllib.request.Request(
        URL.format(name=name),
        headers={"User-Agent": "Material Symbols fetcher/1.0"},
    )
    with urllib.request.urlopen(request, timeout=30) as response:
        data = response.read()
    if not valid_svg(data):
        raise ValueError(f"Google returned invalid SVG for {name}")

    temporary = target.with_suffix(".svg.tmp")
    temporary.write_bytes(data)
    os.replace(temporary, target)
    return name, "downloaded"


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--force", action="store_true", help="redownload existing SVGs")
    parser.add_argument("--jobs", type=int, default=12, help="parallel downloads")
    args = parser.parse_args()

    names = names_from_manifest()
    DESTINATION.mkdir(parents=True, exist_ok=True)
    failures: list[str] = []
    downloaded = 0

    with concurrent.futures.ThreadPoolExecutor(max_workers=max(1, args.jobs)) as pool:
        futures = {pool.submit(fetch, name, args.force): name for name in names}
        for future in concurrent.futures.as_completed(futures):
            name = futures[future]
            try:
                _, status = future.result()
                downloaded += status == "downloaded"
            except (OSError, ValueError, urllib.error.URLError) as error:
                failures.append(f"{name}: {error}")

    if failures:
        print("Material Symbols fetch failed:", file=sys.stderr)
        print("\n".join(f"  {failure}" for failure in sorted(failures)), file=sys.stderr)
        return 1

    print(f"Material Symbols ready: {len(names)} ({downloaded} downloaded)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
