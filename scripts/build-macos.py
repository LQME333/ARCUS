#!/usr/bin/env python3
"""Build and ad-hoc sign a local Arcus.app using the macOS command line tools."""
import argparse
import json
from pathlib import Path
import platform
import plistlib
import shutil
import subprocess
import tempfile

PROJECT = Path(__file__).resolve().parents[1]
ROOT = PROJECT / "macOS"
ICONS = PROJECT / "assets" / "Arco-AppIcon"


def localize(resources):
    for catalog in (ROOT / "Resources").glob("*.xcstrings"):
        content = json.loads(catalog.read_text())
        localized = {}
        for key, entry in content["strings"].items():
            for language, translation in entry["localizations"].items():
                localized.setdefault(language, {})[key] = translation["stringUnit"]["value"]
        for language, values in localized.items():
            directory = resources / f"{language}.lproj"
            directory.mkdir(exist_ok=True)
            with (directory / f"{catalog.stem}.strings").open("wb") as stream:
                plistlib.dump(values, stream, fmt=plistlib.FMT_BINARY)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path, help="Destination for the new Arcus.app bundle")
    output = parser.parse_args().output.resolve()
    if output.suffix != ".app":
        parser.error("The destination must end in .app")
    if output.exists():
        parser.error("The destination already exists")
    output.parent.mkdir(parents=True, exist_ok=True)
    # Sign outside the destination filesystem, where File Provider can add Finder metadata.
    with tempfile.TemporaryDirectory(prefix="arcus-build-") as directory:
        app = Path(directory) / "Arcus.app"
        contents = app / "Contents"
        executable = contents / "MacOS" / "Arcus"
        executable.parent.mkdir(parents=True)
        resources = contents / "Resources"
        resources.mkdir()
        shutil.copyfile(ROOT / "Info.plist", contents / "Info.plist")
        localize(resources)
        shutil.copyfile(ICONS / "macos" / "AppIcon.icns", resources / "AppIcon.icns")
        for filename in ("MenuBarIcon.png", "MenuBarIcon@2x.png", "MenuBarIcon@3x.png"):
            shutil.copyfile(ICONS / "menubar" / filename, resources / filename)
        sources = sorted(ROOT.glob("*/*.swift"))
        subprocess.run(["swiftc", "-O", "-swift-version", "6", "-strict-concurrency=complete",
                        "-target", f"{platform.machine()}-apple-macosx26.0",
                        *sources, "-o", executable], check=True)
        subprocess.run(["xattr", "-cr", app], check=True)
        subprocess.run(["codesign", "--force", "--sign", "-", "--options", "runtime",
                        "--entitlements", ROOT / "Arcus.entitlements", app], check=True)
        with tempfile.TemporaryDirectory(prefix="arcus-install-", dir=output.parent) as install:
            staged = Path(install) / output.name
            subprocess.run(["ditto", "--norsrc", "--noextattr", app, staged], check=True)
            subprocess.run(["xattr", "-cr", staged], check=True)
            subprocess.run(["codesign", "--verify", "--strict", staged], check=True)
            staged.rename(output)
    subprocess.run(["codesign", "--verify", "--strict", output], check=True)
    print(output)


if __name__ == "__main__":
    main()
