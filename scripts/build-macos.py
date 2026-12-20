#!/usr/bin/env python3
"""Build and ad-hoc sign a local Arcus.app using the macOS command line tools."""
import argparse
import fcntl
import json
import os
from pathlib import Path
import platform
import plistlib
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time

PROJECT = Path(__file__).resolve().parents[1]
ROOT = PROJECT / "macOS"
ICONS = PROJECT / "assets" / "Arco-AppIcon"
# The copy in use: /Applications, unless only an older per-user copy exists. One copy avoids duplicates in Spotlight.
LOCAL_APP = (Path.home() / "Applications" / "Arcus.app"
             if not Path("/Applications/Arcus.app").exists() and (Path.home() / "Applications" / "Arcus.app").exists()
             else Path("/Applications/Arcus.app"))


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


def check_xcode_project(sources):
    """Warn when macOS/Arcus.xcodeproj misses a Swift file that this script compiles."""
    listed = set(re.findall(r'path = "([^"]+\.swift)"', (ROOT / "Arcus.xcodeproj" / "project.pbxproj").read_text()))
    missing = [str(source.relative_to(ROOT)) for source in sources if str(source.relative_to(ROOT)) not in listed]
    if missing:
        print("warning: the Xcode project does not list " + ", ".join(missing), file=sys.stderr)


def running_instances(output):
    executable = str(output / "Contents" / "MacOS" / "Arcus")
    rows = subprocess.check_output(["ps", "-axo", "pid=,comm="], text=True)
    return [int(pid) for pid, command in (row.split(maxsplit=1) for row in rows.splitlines())
            if command == executable]


def stop_local_app(output):
    instances = running_instances(output)
    for pid in instances:
        transfers = subprocess.run(
            ["lsof", "-t", "-a", "-p", str(pid), "-iTCP:53317", "-sTCP:ESTABLISHED"],
            stdout=subprocess.PIPE, text=True, check=False,
        )
        if transfers.stdout.strip():
            raise SystemExit("Arcus has an active connection on the file transfer port. Retry after it finishes.")
        if transfers.returncode not in (0, 1):
            raise SystemExit("Could not check whether Arcus is transferring files.")
    for pid in instances:
        try:
            os.kill(pid, signal.SIGTERM)
        except ProcessLookupError:
            continue
    for _ in range(30):
        if not running_instances(output):
            return bool(instances)
        time.sleep(0.1)
    raise SystemExit("Arcus did not exit. Close it before updating.")


def install_local(staged, output):
    lock = os.open(output.parent, os.O_RDONLY)
    try:
        fcntl.flock(lock, fcntl.LOCK_EX)
        previous = staged.parent / "previous"
        was_running = False
        if output.is_symlink():
            raise SystemExit(f"The installation path {output} is a symbolic link.")
        if output.exists():
            try:
                info = plistlib.loads((output / "Contents" / "Info.plist").read_bytes())
            except (OSError, plistlib.InvalidFileException):
                raise SystemExit(f"Could not identify the application at {output}.")
            if info.get("CFBundleIdentifier") != "app.arcus.transfer":
                raise SystemExit(f"The application at {output} is not Arcus.")
            was_running = stop_local_app(output)
        published = False
        try:
            if output.exists():
                output.rename(previous)
            staged.rename(output)
            published = True
            subprocess.run(["codesign", "--verify", "--deep", output], check=True)
            subprocess.run(["open", output], check=True)
        except (OSError, subprocess.CalledProcessError):
            if published:
                output.rename(staged)
            if previous.exists():
                previous.rename(output)
            if was_running:
                subprocess.run(["open", output], check=False)
            raise
    finally:
        os.close(lock)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", nargs="?", type=Path,
                        help=f"Export to a new .app path. Omit to update and open {LOCAL_APP}.")
    destination = parser.parse_args().output
    output = LOCAL_APP if destination is None else destination.resolve()
    if output.suffix != ".app":
        parser.error("The destination must end in .app")
    if destination is None and output.is_symlink():
        parser.error("The local installation path must not be a symbolic link")
    if destination is not None and output.exists():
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
        check_xcode_project(sources)
        subprocess.run(["swiftc", "-O", "-swift-version", "6", "-strict-concurrency=complete",
                        "-target", f"{platform.machine()}-apple-macosx26.0",
                        *sources, "-o", executable], check=True)
        subprocess.run(["xattr", "-cr", app], check=True)
        subprocess.run(["codesign", "--force", "--sign", "-", "--options", "runtime",
                        "--entitlements", ROOT / "Arcus.entitlements", app], check=True)
        with tempfile.TemporaryDirectory(prefix=".arcus-install-", dir=output.parent) as install:
            staged = Path(install) / output.name
            subprocess.run(["ditto", "--norsrc", "--noextattr", app, staged], check=True)
            subprocess.run(["xattr", "-cr", staged], check=True)
            subprocess.run(["codesign", "--verify", "--strict", staged], check=True)
            if destination is None:
                install_local(staged, output)
            else:
                staged.rename(output)
                subprocess.run(["codesign", "--verify", "--strict", output], check=True)
    print(output)


if __name__ == "__main__":
    main()
