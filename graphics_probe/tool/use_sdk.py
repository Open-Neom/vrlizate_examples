#!/usr/bin/env python3
"""Generate ignored local overrides for the complete extracted/public SDK."""
import argparse
import json
from pathlib import Path
import re


def configure(sdk):
    sdk = sdk.expanduser().resolve()
    manifest = json.loads((sdk / "sdk.manifest.json").read_text())
    packages = manifest.get("packages")
    required = {"vrlizate", "vrlizate_apps", "vrlizate_scene", "vrlizate_world"}
    if (not isinstance(packages, list) or any(not isinstance(n, str) for n in packages)
            or len(set(packages)) != len(packages) or not required.issubset(packages)):
        raise ValueError("SDK manifest is missing required or unique packages")
    entries = []
    for name in packages:
        if not re.fullmatch(r"[a-z][a-z0-9_]*", name):
            raise ValueError("Invalid SDK package name")
        source = sdk / name
        pubspec = source / "pubspec.yaml"
        if (not source.is_dir() or source.is_symlink()
                or re.search(r"^name:\s*" + re.escape(name) + r"\s*$", pubspec.read_text(), re.M) is None):
            raise ValueError("SDK package identity mismatch: " + name)
        entries.append("  " + name + ":\n    path: " + json.dumps(str(source)) + "\n")
    return "# Generated local configuration; do not commit.\ndependency_overrides:\n" + "".join(entries)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sdk-root", type=Path, required=True)
    args = parser.parse_args()
    try:
        result = configure(args.sdk_root)
    except (ValueError, OSError) as error:
        parser.exit(1, str(error) + "\n")
    (Path(__file__).resolve().parents[1] / "pubspec_overrides.yaml").write_text(result)
    print("Generated local SDK overrides; run Flutter pub get only when the build slot is free.")


if __name__ == "__main__":
    main()
