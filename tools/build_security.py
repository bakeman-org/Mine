# SPDX-License-Identifier: MIT
"""Build Security from locked Mbed TLS sources and Mine's shared host bridges.

The guest owns certificate/key/identity values, callback-driven TLS records and
password-derived authenticated keychain containers. SecTrust uses the common
host verifier; PKCS12 decoding returns owned DER bytes from the host provider.
Password SecItem uses the Linux Secret Service or Mine's encrypted local store.
"""
import hashlib
import json
from pathlib import Path


def security_recipe(root):
    return json.loads((root / 'third_party/recipes/mbedtls-security.json').read_text())


def verify_security_source(root, source=None):
    recipe = security_recipe(root)
    source = source or root / '.cache/sources' / recipe['source_directory']
    for relative, expected in recipe['source_sha256'].items():
        path = source / relative
        if not path.is_file() or hashlib.sha256(path.read_bytes()).hexdigest() != expected:
            raise ValueError('Missing or changed locked Mbed TLS Security input: ' + str(path))
    return source


def build_security_source_objects(root, compile_file, source, objc_headers):
    source = verify_security_source(root, source)
    recipe = security_recipe(root)
    own = root / 'src/frameworks/Security'
    common = ['-DMBEDTLS_CONFIG_FILE="MineCSSMMbedTLS.h"', '-I', str(own),
              '-I', str(source / 'include'), '-I', str(source / 'library')]
    objects = []
    for relative in recipe['sources']:
        objects.append(compile_file(source / relative,
            'Security-mbedtls-' + Path(relative).stem,
            extra=common + ['-std=c11', '-fvisibility=hidden', '-DNDEBUG']))
    for name in recipe['mine_sources']:
        options = list(common)
        if name.endswith('.m'):
            options += ['-I', str(objc_headers), '-fblocks', '-fobjc-exceptions',
                        '-fexceptions', '-funwind-tables', '-fobjc-weak', '-fno-objc-arc']
        objects.append(compile_file(own / name, 'Security-' + Path(name).stem,
                                    extra=options))
    return objects


def build_security_objects(root, build, compile_file, source, objc_headers):
    stub = build/'guest-objects/libSecretHost.tbd'
    stub.parent.mkdir(parents=True, exist_ok=True)
    symbols = [
        "_mine_host_secret_request", "_mine_host_secret_copy_result",
        "_mine_host_secret_release_result", "_mine_host_trust_evaluate",
        "_mine_host_trust_copy_anchors", "_mine_host_pkcs12_decode",
        "_mine_host_loaded_signature",
        "_mine_host_codesign_verify_detached_cms",
    ]
    stub.write_text("--- !tapi-tbd-v3\narchs: [ x86_64 ]\nplatform: macosx\n"
                    "install-name: '/usr/lib/mine/libHost.dylib'\nexports:\n  - archs: [ x86_64 ]\n"
                    f"    symbols: [ {', '.join(symbols)} ]\n...\n")
    return build_security_source_objects(root, compile_file, source, objc_headers)
