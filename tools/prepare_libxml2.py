# SPDX-License-Identifier: MIT
"""Configure the locked libxml2 sources for Mine's Darwin guest SDK."""
import hashlib
import re

def prepare_libxml2(root, build, source, component, recipe):
    for name, expected in recipe['source_sha256'].items():
        path = source / name
        if not path.is_file() or hashlib.sha256(path.read_bytes()).hexdigest() != expected:
            raise SystemExit('missing or changed locked libxml2 source; run tools/fetch_sources.py libxml2')
    license_file = root / component['license_file']
    if hashlib.sha256(license_file.read_bytes()).hexdigest() != recipe['source_sha256']['Copyright']:
        raise SystemExit('libxml2 license differs from the locked release')

    configuration = build / 'guest-libxml2'
    include = configuration / 'libxml'
    include.mkdir(parents=True, exist_ok=True)
    config = ''.join(f'#define {name} {value}\n' for name, value in recipe['config'].items())
    (configuration / 'config.h').write_text(config)
    values = recipe['version_template']
    template = (source / 'include/libxml/xmlversion.h.in').read_text()
    header = re.sub(r'@(\w+)@', lambda match: str(values[match[1]]), template)
    (include / 'xmlversion.h').write_text(header)
    return configuration
