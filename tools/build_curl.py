# SPDX-License-Identifier: MIT
"""Build locked curl/Mbed TLS for Darwin guests using existing POSIX wrappers."""
import hashlib
import json
import re
import shutil


def _sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def prepare_curl_inputs(root, source, curl_source, tls_source, components, run):
    recipe_path = root / 'third_party/recipes/curl-guest.json'
    recipe = json.loads(recipe_path.read_text())
    for name, original in (('curl', curl_source), ('mbedtls', tls_source)):
        upstream_recipe = json.loads((root / components[name]['recipe']).read_text())
        if not all((original / file).is_file() for file in upstream_recipe['required_source_files']):
            raise RuntimeError('Fetch the locked ' + name + ' source with tools/fetch_sources.py')
        expected = recipe['version' if name == 'curl' else 'tls_version']
        if components[name]['version'] != expected:
            raise RuntimeError('guest transport recipe and source lock version differ')
    source.mkdir(parents=True, exist_ok=True)
    for directory in ('include', 'lib'):
        shutil.copytree(curl_source / directory, source / directory, dirs_exist_ok=True)
    shutil.copyfile(curl_source / 'COPYING', source / 'COPYING')
    for patch in recipe['patches']:
        patch_file = root / patch['path']
        if _sha(patch_file) != patch['sha256']:
            raise RuntimeError('guest curl patch hash mismatch')
        if not all(_sha(source / f['path']) == f['original_sha256'] for f in patch['files']):
            raise RuntimeError('guest curl patch source differs from locked release')
        run(['patch', '--batch', '--fuzz=0', '-d', str(source), '-p1', '-i', str(patch_file)])
        if not all(_sha(source / f['path']) == f['patched_sha256'] for f in patch['files']):
            raise RuntimeError('guest curl patched output hash mismatch')
    glue = root / 'src/runtime/curl'
    flags = ['-O2', '-fvisibility=hidden', '-fno-common', '-I', str(glue),
             '-I', str(tls_source / 'include'), '-I', str(tls_source / 'library'),
             '-DMBEDTLS_CONFIG_FILE="mbedtls_config_guest.h"']
    listing = (source / 'lib/Makefile.inc').read_text()
    curl_files = sorted(set(re.findall(r'^\s*([a-zA-Z0-9_./-]+\.c)\s*(?:\\)?\s*$', listing, re.M)))
    tls_files = sorted((tls_source / 'library').glob('*.c'))
    if (len(curl_files) != recipe['expected_source_counts']['curl'] or
            len(tls_files) != recipe['expected_source_counts']['mbedtls']):
        raise RuntimeError('unexpected guest transport source inventory')
    tls_flags = flags + ['-Dinet_pton=mine_curl_inet_pton', '-include', str(glue / 'inet_bridge.h')]
    curl_flags = flags + ['-DHAVE_CONFIG_H', '-DBUILDING_LIBCURL',
                          '-I', str(source / 'include'), '-I', str(source / 'lib')]
    return recipe, curl_files, tls_files, curl_flags, tls_flags, flags


def build_curl(root, build, curl_source, tls_source, components, compile_file, run,
               linker, system):
    source = build / 'curl-guest-source'
    recipe, curl_files, tls_files, curl_flags, tls_flags, bridge_flags = prepare_curl_inputs(
        root, source, curl_source, tls_source, components, run)
    glue = root / 'src/runtime/curl'
    objects = []
    for file in tls_files:
        objects.append(compile_file(file, 'guest-tls-' + file.stem,
            extra=tls_flags))
    for file in curl_files:
        objects.append(compile_file(source / 'lib' / file, 'guest-curl-' + file.replace('/', '-'),
            extra=curl_flags))
    objects.append(compile_file(glue / 'inet_bridge.c', 'guest-curl-inet-bridge', extra=bridge_flags))
    image = build / recipe['output']
    image.parent.mkdir(parents=True, exist_ok=True)
    run(linker + ['-no_fixup_chains', '-no_implicit_dylibs', '-syslibroot', str(build / 'runtime'),
        '-dylib', '-install_name', recipe['install_name'],
        '-compatibility_version', recipe['compatibility_version'],
        '-current_version', recipe['current_version'], *map(str, objects), str(system), '-o', str(image)])
    alias = image.with_name('libcurl.dylib')
    if not alias.is_symlink():
        alias.symlink_to(image.name)
    recipe_path = root / 'third_party/recipes/curl-guest.json'
    record = {'recipe_sha256': _sha(recipe_path), 'patches': recipe['patches'],
              'configuration_files': [{'path': name, 'sha256': _sha(root / name)}
                                      for name in recipe['configuration_files']], 'upstream': []}
    for name, directory, subdirectories, license_file in (
            ('curl', source, ('include', 'lib'), 'COPYING'),
            ('mbedtls', tls_source, ('include', 'library'), 'LICENSE')):
        files = [f for sub in subdirectories for f in sorted((directory / sub).rglob('*')) if f.is_file()]
        files.append(directory / license_file)
        record['upstream'].append({**components[name], 'source_root': str(directory),
            'guest_recipe': str(recipe_path.relative_to(root)),
            'source_files': [{'path': str(file.relative_to(directory)), 'sha256': _sha(file)} for file in files]})
    return image, record
