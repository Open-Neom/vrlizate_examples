#!/usr/bin/env python3
"""Point this development host at an extracted VRlizate SDK, before pub get."""

import argparse
import json
from pathlib import Path
import re


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--sdk-root', type=Path, required=True)
    args = parser.parse_args()
    sdk = args.sdk_root.expanduser().resolve()
    manifest = json.loads((sdk / 'sdk.manifest.json').read_text())
    available = manifest['packages']
    packages = ['vrlizate', 'vrlizate_physics', 'vrlizate_joystick', 'vrlizate_cast', 'vrlizate_search']
    if not set(packages).issubset(set(available)):
        parser.error('SDK is missing required controller packages.')
    if not isinstance(packages, list) or not all(isinstance(n, str) for n in packages):
        parser.error('SDK manifest must contain package names.')
    if len(packages) != len(set(packages)):
        parser.error('SDK manifest must contain unique package names.')
    entries = []
    for name in packages:
        if not isinstance(name, str) or not re.fullmatch(r'[a-z][a-z0-9_]*', name):
            parser.error('Invalid SDK package name.')
        source = sdk / name
        pubspec = source / 'pubspec.yaml'
        if not pubspec.is_file():
            parser.error(f'Missing pubspec for {name}.')
        declared = re.search(r'^name:\s*([a-z][a-z0-9_]*)\s*$', pubspec.read_text(), re.M)
        if declared is None or declared.group(1) != name:
            parser.error(f'Package identity mismatch for {name}.')
        entries.append(f'  {name}:\n    path: {json.dumps(str(source))}\n')
    project = Path(__file__).resolve().parents[1]
    (project / 'pubspec_overrides.yaml').write_text(
        '# Generated local configuration; do not commit.\n'
        'dependency_overrides:\n' + ''.join(entries)
    )
    print(f'Configured {len(packages)} SDK package overrides; ready for flutter pub get.')


if __name__ == '__main__':
    main()
