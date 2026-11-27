#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Inventory an unmodified app's complete Mach-O closure, imports and hashes."""
import argparse
from collections import Counter
import json
from pathlib import Path
import plistlib
import subprocess
from fetch_sources import sha256

MAGIC = {b'\xcf\xfa\xed\xfe', b'\xca\xfe\xba\xbe', b'\xca\xfe\xba\xbf'}

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('bundle', type=Path)
    parser.add_argument('--mine', type=Path, required=True)
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    root = args.bundle.resolve()
    info = plistlib.loads((root / 'Contents/Info.plist').read_bytes())
    files, images, failures, system, symbols = [], [], [], Counter(), Counter()
    for path in sorted(root.rglob('*')):
        rel = path.relative_to(root).as_posix()
        if path.is_symlink():
            files.append({'path': rel, 'symlink': str(path.readlink())})
            continue
        if not path.is_file():
            continue
        digest = sha256(path)
        files.append({'path': rel, 'sha256': digest, 'size': path.stat().st_size})
        with path.open('rb') as file:
            magic = file.read(4)
        if magic not in MAGIC:
            continue
        result = subprocess.run([str(args.mine.resolve()), 'inspect', str(path)], text=True, capture_output=True)
        if result.returncode:
            failures.append({'path': rel, 'error': result.stderr})
            continue
        image = json.loads(result.stdout)
        image['path'] = rel
        image['sha256'] = digest
        images.append(image)
        system.update(d['name'] for d in image['dependencies'] if d['name'].startswith(('/usr/lib/', '/System/Library/')))
        symbols.update(s['name'] for s in image['imports'])
    report = {'schema': 1, 'bundle': root.name, 'identifier': info.get('CFBundleIdentifier'),
              'version': info.get('CFBundleShortVersionString'), 'bundle_minimum_os': info.get('LSMinimumSystemVersion'),
              'executable': info.get('CFBundleExecutable'), 'files': files, 'images': images,
              'inspection_failures': failures, 'system_dependencies': dict(sorted(system.items())),
              'import_counts': dict(sorted(symbols.items())), 'execution_verified': False}
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(report, indent=2, ensure_ascii=False) + '\n')
    print(json.dumps({'images': len(images), 'files': len(files), 'unique_imports': len(symbols),
                      'system_dependencies': len(system), 'failures': len(failures), 'output': str(args.output)}))
    if failures:
        raise SystemExit(1)

if __name__ == '__main__':
    main()
