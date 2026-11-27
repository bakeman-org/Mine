#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Prepare official ICU sources and rebuild data with native source-built tools."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shlex
import shutil
import subprocess
from fetch_sources import apply_patches


def prepare_icu(source, output, component, recipe):
    if not all((source / file).is_file() for file in recipe['required_source_files']):
        raise RuntimeError('missing official ICU sources; run tools/fetch_sources.py icu')
    output.mkdir(parents=True, exist_ok=True)
    for directory in recipe['extract_directories']:
        shutil.copytree(source / directory, output / directory, dirs_exist_ok=True)
    shutil.copyfile(source / 'license.html', output / 'license.html')
    apply_patches(output, component['patches'])
    return output


def build_icu_data(source, output, recipe, clang, resource_dir, archiver):
    output.mkdir(parents=True, exist_ok=True)
    compiler = [str(Path(clang).resolve()), '-resource-dir=' + str(resource_dir)]
    variables = {'LC_ALL': 'C', 'CC': shlex.join(compiler),
                 'CXX': shlex.join(compiler + ['--driver-mode=g++']),
                 'AR': str(Path(archiver).resolve()),
                 'CFLAGS': recipe['native_c_flags'], 'CXXFLAGS': recipe['native_cxx_flags'],
                 'CPPFLAGS': '', 'LDFLAGS': ''}
    environment = dict(os.environ, **variables)
    commands = [[str(source / recipe['source_subdirectory'] / 'configure'),
                 *recipe['native_configure'], '--prefix=' + str(output / 'unused-install')],
                ['make', '-j', str(recipe['native_make_jobs'])]]
    print('Building ICU native data tools and resources', flush=True)
    with (output / 'build.log').open('w') as log:
        subprocess.run(commands[0], cwd=output, env=environment,
                       stdout=log, stderr=subprocess.STDOUT, check=True)
        # Out-of-tree makefiles include these relative to the build tree.
        # They enable Apple's actual locale/break/date/measure extensions.
        for directory in ('common', 'i18n'):
            shutil.copyfile(source / recipe['source_subdirectory'] / directory / 'Makefile.local',
                            output / directory / 'Makefile.local')
        subprocess.run(commands[1], cwd=output, env=environment,
                       stdout=log, stderr=subprocess.STDOUT, check=True)
    data = output / recipe['data_output']
    resource_list = output / recipe['data_list']
    if not data.is_file() or not resource_list.is_file():
        raise RuntimeError('ICU native build did not produce its resource package/list')
    record = {'data_file': str(data), 'sha256': hashlib.sha256(data.read_bytes()).hexdigest(),
              'size': data.stat().st_size,
              'resource_list_sha256': hashlib.sha256(resource_list.read_bytes()).hexdigest(),
              'resource_count': len([line for line in resource_list.read_text().splitlines()
                                     if line.strip() and not line.lstrip().startswith('#')]),
              'commands': commands, 'working_directory': str(output), 'environment': variables,
              'native_runtime_libraries_installed': False,
              'inputs': 'locked ICU text resources and upstream supplied non-executable Unicode tables',
              'tools': [{'path': str(file.relative_to(output)),
                         'sha256': hashlib.sha256(file.read_bytes()).hexdigest()}
                        for file in sorted((output / 'bin').iterdir()) if file.is_file()]}
    (output / 'mine-data-build.json').write_text(json.dumps(record, indent=2) + '\n')
    print('Built ICU data:', record['resource_count'], 'entries,', record['size'], 'bytes', flush=True)
    return data, record


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for argument in ("source", "prepared-source", "output", "clang", "resource-dir", "archiver"):
        parser.add_argument("--" + argument, required=True, type=Path)
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[1]
    lock = json.loads((root / "third_party/sources.lock.json").read_text())
    component = next(entry for entry in lock["components"] if entry["name"] == "apple-icu")
    recipe = json.loads((root / component["recipe"]).read_text())
    prepared = prepare_icu(args.source, args.prepared_source, component, recipe)
    build_icu_data(prepared, args.output, recipe, args.clang, args.resource_dir, args.archiver)


if __name__ == "__main__":
    main()
