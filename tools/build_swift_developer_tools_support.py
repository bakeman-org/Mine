#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Build the nominal DeveloperToolsSupport resource types from Swift source."""
import argparse
import json
import shutil
import subprocess
from pathlib import Path

from build_swift_sdk_overlays import digest
from build_swift_runtime import swift_source_paths, swift_target_info, swift_guest_paths
from guest_versions import SDK_VERSION


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ['root', 'build', 'guest-build', 'swift-build', 'foundation-build', 'runtime', 'linker']:
        parser.add_argument('--' + name, type=Path, required=True)
    parser.add_argument('--previews', action='store_true')
    args = parser.parse_args()
    root, build, guest, swift, foundation, runtime = (
        getattr(args, key).resolve() for key in
        ['root', 'build', 'guest_build', 'swift_build', 'foundation_build', 'runtime'])
    build.mkdir(parents=True, exist_ok=True)
    _, host, core_record = swift_source_paths(swift)
    arch, _ = swift_target_info(core_record['target'])
    headers = swift_guest_paths(guest, arch)
    frontend = host / 'bin/swift-frontend'
    libraries = runtime / 'usr/lib'
    frameworks = runtime / 'System/Library/Frameworks'
    core = libraries / 'swift/libswiftCore.dylib'
    foundation_image = frameworks / 'Foundation.framework/Versions/C/Foundation'
    core_graphics = frameworks / 'CoreGraphics.framework/Versions/A/CoreGraphics'
    concurrency = libraries / 'swift/libswift_Concurrency.dylib'
    resource = swift / 'resource'
    modules = resource / 'macosx'
    if digest(frontend) != core_record['host_frontend_sha256'] or digest(core) != core_record['output_sha256']:
        raise RuntimeError('DeveloperToolsSupport requires matching source SwiftCore and compiler')
    foundation_record = foundation / 'final-record.json'
    outputs = {Path(item['path']).name: item['sha256']
               for item in json.loads(foundation_record.read_text())['outputs']}
    for path in (foundation_image, modules / 'Foundation.swiftmodule'):
        if digest(path) != outputs[path.name]:
            raise RuntimeError('DeveloperToolsSupport requires matching source Swift Foundation: ' + str(path))

    sdk = build / 'sdk'
    shutil.copytree(root / 'sdk/include', sdk, dirs_exist_ok=True)
    shutil.copytree(headers['objc'] / 'objc', sdk / 'objc', dirs_exist_ok=True)
    source = root / 'src/frameworks/DeveloperToolsSupport/Swift/Resources.swift'
    record = {'architecture': arch, 'source_sha256': digest(source), 'core_sha256': digest(core),
              'foundation_record_sha256': digest(foundation_record), 'commands': []}

    def run(name, argv):
        command = list(map(str, argv))
        result = subprocess.run(command, capture_output=True, text=True)
        (build / (name + '.stdout')).write_text(result.stdout)
        (build / (name + '.stderr')).write_text(result.stderr)
        record['commands'].append({'command': command, 'exit': result.returncode})
        (build / 'build-record.json').write_text(json.dumps(record, indent=2) + '\n')
        if result.returncode:
            raise RuntimeError(f'{name} failed ({result.returncode}); see {build / (name + ".stderr")}')

    name = 'DeveloperToolsSupport'
    target = '14.0'
    obj = build / (name + '.o')
    module = modules / (name + '.swiftmodule')
    run('swift-source', [frontend, '-emit-object', '-emit-module', '-emit-module-path', module, '-o', obj,
         '-target', arch + '-apple-macosx' + target, '-enable-objc-interop', '-module-name', name,
         '-enable-library-evolution', '-parse-as-library', '-O', '-resource-dir', resource,
         '-I', modules, '-I', sdk, '-module-cache-path', build / 'clang-cache',
         '-runtime-compatibility-version', 'none', '-disable-all-autolinking',
         '-disable-implicit-concurrency-module-import', '-disable-implicit-string-processing-module-import',
         *(['-D', 'MINE_PREVIEWS'] if args.previews else []),
         '-Xcc', '-nostdinc', '-Xcc', '-I' + str(sdk), '-Xcc', '-isystem', '-Xcc',
         host / 'lib/clang/17/include', source])
    bundle = frameworks / (name + '.framework')
    image = bundle / 'Versions/A' / name
    image.parent.mkdir(parents=True, exist_ok=True)
    run('strict-link', [args.linker, '-Z', '-arch', arch, '-platform_version', 'macos', target, SDK_VERSION,
         '-no_fixup_chains', '-no_implicit_dylibs', '-syslibroot', runtime, '-L', headers['host_stub'].parent,
         '-dylib', '-install_name', '/' + str(image.relative_to(runtime)),
         '-compatibility_version', '1.0', '-current_version', '1.0', obj, foundation_image,
         *([core_graphics, concurrency] if args.previews else []),
         core, libraries / 'swift/libswiftObjectiveC.dylib', libraries / 'libobjc.A.dylib',
         libraries / 'libSystem.B.dylib', '-o', image])
    for link, destination in ((bundle / 'Versions/Current', 'A'),
                              (bundle / name, 'Versions/Current/' + name)):
        if not link.is_symlink():
            link.symlink_to(destination)
    record['outputs'] = [{'path': str(p), 'sha256': digest(p)} for p in (image, module, obj)]
    (build / 'build-record.json').write_text(json.dumps(record, indent=2) + '\n')


if __name__ == '__main__':
    main()
