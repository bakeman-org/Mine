#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Verify the offline Swift cache, or explicitly download its locked archives."""
import argparse
import hashlib
import json
from pathlib import Path
import urllib.request


def digest(path):
    value = hashlib.sha256()
    with path.open('rb') as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b''):
            value.update(chunk)
    return value.hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--download', action='store_true', help='allow network downloads; never enabled by the build')
    parser.add_argument('--cache', type=Path)
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[1]
    cache = args.cache or root / '.cache/downloads'
    lock = json.loads((root / 'third_party/swift-runtime.lock.json').read_text())
    for item in lock['artifacts']:
        output = cache / item['archive']
        if not output.exists():
            if not args.download:
                raise SystemExit('offline cache missing: ' + str(output))
            output.parent.mkdir(parents=True, exist_ok=True)
            temporary = output.with_suffix(output.suffix + '.partial')
            with urllib.request.urlopen(item['url'], timeout=60) as source, temporary.open('wb') as target:
                while chunk := source.read(1024 * 1024):
                    target.write(chunk)
            if digest(temporary) != item['sha256']:
                raise SystemExit('download SHA-256 mismatch: ' + str(temporary))
            temporary.replace(output)
        if digest(output) != item['sha256']:
            raise SystemExit('cached archive SHA-256 mismatch: ' + str(output))
        print(item['name'] + ' verified: ' + str(output))


if __name__ == '__main__':
    main()
