#!/usr/bin/env python3
"""Enforce BADAN's Android offline contract on textual merged manifests."""
from __future__ import annotations

import argparse
from pathlib import Path
import sys
import xml.etree.ElementTree as ET

ANDROID_NAME = "{http://schemas.android.com/apk/res/android}name"
PERMISSION_TAGS = {"uses-permission", "uses-permission-sdk-23", "uses-permission-sdk-m"}
INTERNET = "android.permission.INTERNET"


def declares_internet(root: ET.Element) -> bool:
    return any(
        child.tag in PERMISSION_TAGS and child.get(ANDROID_NAME) == INTERNET
        for child in root
    )


def check_manifest(path: Path) -> None:
    root = ET.parse(path).getroot()
    if root.tag != "manifest":
        raise ValueError("Expected an Android manifest root")
    if declares_internet(root):
        raise ValueError("Android offline contract forbids a merged INTERNET permission")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path, nargs="+")
    args = parser.parse_args()
    for path in args.manifest:
        try:
            check_manifest(path)
        except (OSError, ET.ParseError, ValueError) as error:
            print(f"::error::{path}: {error}", file=sys.stderr)
            return 1
        print(f"ok: {path} declares no INTERNET permission")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
