#!/usr/bin/env python3
"""Checks the exported push shape without printing signing material."""

import argparse
import plistlib
import subprocess
import sys
from pathlib import Path

APP_ID = "com.matthewyjiang.rho"
EXTENSION_ID = "com.matthewyjiang.rho.notifications"
PRODUCTION = "production"


def plist(path):
    try:
        with path.open("rb") as opened:
            return plistlib.load(opened)
    except (OSError, ValueError, plistlib.InvalidFileException):
        return None


def signed_entitlements(app):
    try:
        result = subprocess.run(
            ["codesign", "-d", "--entitlements", "-", "--xml", str(app)],
            check=False,
            capture_output=True,
        )
    except OSError:
        return None
    if result.returncode != 0 or not result.stdout:
        return None
    try:
        return plistlib.loads(result.stdout)
    except ValueError:
        return None


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("app", type=Path)
    # Lets a local synthetic fixture prove this check without signing it.
    parser.add_argument("--entitlements", type=Path)
    args = parser.parse_args()

    failures = []
    app_info = plist(args.app / "Info.plist")
    if not isinstance(app_info, dict) or app_info.get("CFBundleIdentifier") != APP_ID:
        failures.append("the exported app's bundle identifier is missing or mismatched")

    extension = args.app / "PlugIns" / "RhoNotifications.appex"
    extension_info = plist(extension / "Info.plist")
    if not isinstance(extension_info, dict) or extension_info.get("CFBundleIdentifier") != EXTENSION_ID:
        failures.append("the embedded notification extension's bundle identifier is missing or mismatched")

    entitlements = plist(args.entitlements) if args.entitlements else signed_entitlements(args.app)
    if not isinstance(entitlements, dict) or entitlements.get("aps-environment") != PRODUCTION:
        failures.append("the exported app's aps-environment is missing or mismatched")

    if failures:
        for failure in failures:
            print(f"::error::{failure}")
        return 1

    print(f"verified app CFBundleIdentifier: {APP_ID}")
    print(f"verified extension CFBundleIdentifier: {EXTENSION_ID}")
    print(f"verified app aps-environment: {PRODUCTION}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
