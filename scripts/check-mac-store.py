#!/usr/bin/env python3
"""Verify the Mac App Store product, including the entitlements Xcode adds at signing."""

import argparse
import plistlib
import subprocess
from pathlib import Path


def check_entitlements(bundle, required):
    signed = subprocess.check_output(["codesign", "-d", "--entitlements", "-", "--xml", bundle])
    entitlements = plistlib.loads(signed)
    for key in required:
        if entitlements.get(key) is not True:
            raise SystemExit(f"{bundle.name} is missing {key}")


parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("app", type=Path)
parser.add_argument("--unsigned", action="store_true", help="Check bundle contents before signing")
args = parser.parse_args()
contents = args.app / "Contents"
info = plistlib.loads((contents / "Info.plist").read_bytes())
if info.get("LSApplicationCategoryType") != "public.app-category.graphics-design":
    raise SystemExit("Expected the Graphics & Design category")
if info.get("LocalAgentProcesses") or "SUFeedURL" in info or "SUPublicEDKey" in info:
    raise SystemExit("Direct-download settings found in the store app")
if (contents / "Frameworks/Sparkle.framework").exists():
    raise SystemExit("Sparkle must be excluded from the store app")
if any((contents / "Resources/MotionSwift_MotionCompiler.bundle").rglob("*.tgz")):
    raise SystemExit("Native MotionSwift toolchains found in the store app")
extension = contents / "PlugIns/QuickLookMac.appex"
if not extension.is_dir():
    raise SystemExit("Missing Quick Look extension")

if not args.unsigned:
    subprocess.run(["codesign", "--verify", "--deep", "--strict", args.app], check=True)
    check_entitlements(args.app, [
        "com.apple.security.app-sandbox",
        "com.apple.security.network.client",
        "com.apple.security.files.user-selected.read-write",
        "com.apple.security.files.bookmarks.app-scope",
    ])
    check_entitlements(extension, ["com.apple.security.app-sandbox"])
print(f"Verified Mac App Store bundle at {args.app}")
