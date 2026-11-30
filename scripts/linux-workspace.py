#!/usr/bin/env python3
"""Stage or inspect the Linux workspace and its packaged Rust dependencies."""

import argparse
import json
from pathlib import Path
import re
import shutil
import subprocess
import tomllib


MAC_MEMBERS = {"crates/addict-ffi", "crates/uniffi-bindgen"}
MAC_PATHS = MAC_MEMBERS | {"macos"}
BRIDGE = re.compile(r"(?:addict[-_]ffi|uniffi)(?:[-_][\w-]+)?", re.IGNORECASE)


def read_toml(path):
    with path.open("rb") as source:
        return tomllib.load(source)


def packages(root):
    return read_toml(root / "Cargo.lock")["package"]


def pins(root):
    return {
        (p["name"], p["version"], p.get("source"), p.get("checksum"))
        for p in packages(root)
    }


def check(root, vendor=None):
    for relative in sorted(MAC_PATHS):
        path = root / relative
        if path.exists() or path.is_symlink():
            raise SystemExit(f"macOS source in Linux workspace: {relative}")
    members = set(read_toml(root / "Cargo.toml")["workspace"]["members"])
    local_packages = {
        str(path.parent.relative_to(root)) for path in root.glob("crates/*/Cargo.toml")
    }
    if members != local_packages or "crates/addict-app" not in members:
        raise SystemExit("Linux workspace members do not match the staged crates")

    locked = packages(root)
    for package in locked:
        if BRIDGE.fullmatch(package["name"]):
            raise SystemExit(f"bridge dependency in Linux workspace: {package['name']}")

    if vendor is not None:
        expected = {
            (p["name"], p["version"], p["checksum"]) for p in locked if "source" in p
        }
        actual = set()
        for directory in sorted(vendor.iterdir()):
            package = read_toml(directory / "Cargo.toml")["package"]
            checksum = json.loads((directory / ".cargo-checksum.json").read_text())["package"]
            crate = (package["name"], package["version"], checksum)
            if crate not in expected or crate in actual:
                raise SystemExit(f"unexpected vendored crate: {directory.name}")
            actual.add(crate)
        if actual != expected:
            missing = ", ".join(f"{name} {version}" for name, version, _ in sorted(expected - actual))
            raise SystemExit(f"missing vendored crates: {missing}")


def stage(root):
    """Project an already disposable source tree, keeping Cargo's original pins."""
    manifest = root / "Cargo.toml"
    original = manifest.read_text()
    expected = tomllib.loads(original)
    expected["workspace"]["members"] = [
        member for member in expected["workspace"]["members"] if member not in MAC_MEMBERS
    ]
    projected = "".join(
        line for line in original.splitlines(keepends=True)
        if line.strip().removesuffix(",").strip('"') not in MAC_MEMBERS
    )
    if tomllib.loads(projected) != expected:
        raise SystemExit("could not project Linux members from Cargo.toml")
    previous = pins(root)
    manifest.write_text(projected)
    for relative in MAC_PATHS:
        path = root / relative
        if path.is_symlink():
            path.unlink()
        elif path.is_dir():
            shutil.rmtree(path)
    # Let Cargo recalculate the dependency edges and remove unused pins.
    subprocess.run(["cargo", "update", "--workspace", "--quiet"], cwd=root, check=True)
    if not pins(root) <= previous:
        raise SystemExit("Linux workspace resolved dependencies outside the committed lock")
    check(root)


def check_notices(path):
    names = re.findall(r"^  ([\w-]+) [0-9]\S*$", path.read_text(), re.MULTILINE)
    if not names:
        raise SystemExit(f"missing crate inventory: {path}")
    for name in names:
        if BRIDGE.fullmatch(name):
            raise SystemExit(f"bridge dependency in Linux notices: {name}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("stage").add_argument("root", type=Path)
    inspect = commands.add_parser("check")
    inspect.add_argument("root", type=Path)
    inspect.add_argument("vendor", type=Path, nargs="?")
    commands.add_parser("notices").add_argument("path", type=Path)
    args = parser.parse_args()
    if args.command == "stage":
        stage(args.root)
    elif args.command == "check":
        check(args.root, args.vendor)
    else:
        check_notices(args.path)


if __name__ == "__main__":
    main()
