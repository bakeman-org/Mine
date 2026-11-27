#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Prepare a patched build copy; never modify the shared Blocks source cache."""
import re
import shutil
from fetch_sources import apply_patches


def prepare_dispatch(source, output, component, recipe, *, objc=True, site_config=None):
    if not all((source / file).is_file() for file in recipe['required_source_files']):
        raise RuntimeError('missing official libdispatch sources; run tools/fetch_sources.py dispatch')
    output.mkdir(parents=True, exist_ok=True)
    for directory in recipe['extract_directories']:
        shutil.copytree(source / directory, output / directory, dirs_exist_ok=True)
    shutil.copyfile(source / 'LICENSE', output / 'LICENSE')
    apply_patches(output, component['patches'])
    values = dict(recipe['site_config'])
    values.update(site_config or {})
    if not objc:
        values['HAVE_OBJC'] = '0'
    template = (output / recipe['configuration_template']).read_text()
    template = re.sub(r'^#cmakedefine01 (\w+)$',
        lambda m: '#define ' + m[1] + ' ' + values.get(m[1], '0'), template, flags=re.M)
    template = re.sub(r'^#cmakedefine (\w+)(.*)$',
        lambda m: '#define ' + m[1] + ' ' + values[m[1]] if m[1] in values
        else '/* #undef ' + m[1] + ' */', template, flags=re.M)
    template = template.replace('${PROJECT_VERSION}', values['VERSION'].strip('"'))
    for name in ('DISPATCH_USE_DTRACE', 'HAVE_DYLD_IS_MEMORY_IMMUTABLE', 'DISPATCH_INTROSPECTION'):
        template += '\n#define ' + name + ' ' + values[name]
    (output / 'config').mkdir(exist_ok=True)
    (output / 'config/config_ac.h').write_text(template + '\n')
    return output
