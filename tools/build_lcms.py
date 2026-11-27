# SPDX-License-Identifier: MIT
"""Compile the locked MIT Little CMS core for Mine's guest ColorSync."""
import hashlib
import json


def build_lcms(root, build, source, component, compile_file, run, archiver):
    recipe = json.loads((root / component['recipe']).read_text())
    for rel, expected in recipe['source_sha256'].items():
        path = source / rel
        if not path.is_file() or hashlib.sha256(path.read_bytes()).hexdigest() != expected:
            raise SystemExit('missing or changed Little CMS source; run tools/fetch_sources.py lcms2')
    license_path = root / component['license_file']
    if hashlib.sha256(license_path.read_bytes()).hexdigest() != recipe['source_sha256']['LICENSE']:
        raise SystemExit('Little CMS license differs from the locked release')
    flags = ['-I', str(root / 'src/frameworks/ColorSync/compat'),
             '-I', str(source / 'include'), *recipe['flags']]
    objects = [compile_file(source / rel, 'lcms2-' + (source / rel).stem, extra=flags)
               for rel in recipe['sources']]
    archive = build / 'guest-objects/liblcms2.a'
    archive.unlink(missing_ok=True)
    run([archiver, '--format=darwin', 'rcsD', str(archive), *map(str, objects)])
    record = {**component, 'source_root': str(source),
              'source_files': [{'path': rel, 'sha256': digest}
                               for rel, digest in recipe['source_sha256'].items()]}
    return source / 'include', archive, record
