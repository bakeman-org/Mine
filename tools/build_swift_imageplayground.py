#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Build the Swift Image Playground availability/controller subset."""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import subprocess

from guest_versions import SDK_VERSION


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def save(path, obj):
    path.write_text(json.dumps(obj, indent=2) + '\n')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for arg in ('root', 'build', 'guest-build', 'swift-build', 'foundation-build', 'concurrency-build', 'linker'):
        parser.add_argument('--' + arg, required=True, type=Path)
    parser.add_argument('--arch', choices=['x86_64', 'arm64'], default='x86_64')
    parser.add_argument('--host-swift', type=Path, default=None)
    args = parser.parse_args()
    arch = args.arch
    build = args.build.resolve()
    build.mkdir(parents=True, exist_ok=True)
    root, guest, swift = args.root.resolve(), args.guest_build.resolve(), args.swift_build.resolve()
    host_swift = args.host_swift.resolve() if args.host_swift else swift
    runtime = guest / ('runtime/arm64' if arch == 'arm64' else 'runtime')
    frameworks = runtime / 'System/Library/Frameworks'
    lib = runtime / 'usr/lib'
    resource = swift / 'resource'
    lock = root / 'third_party/swift-imageplayground.lock.json'
    source_info = json.loads(lock.read_text())['source']
    source = root / source_info['path']
    if sha(source) != source_info['sha256']:
        raise RuntimeError('Image Playground source differs from the reviewed MIT lock')
    host = host_swift / 'host/swift-6.0.3-RELEASE-ubuntu22.04/usr'
    compiler = host / 'bin/swift-frontend'
    core = lib / 'swift/libswiftCore.dylib'
    core_record = swift / 'build-record.json'
    core_values = json.loads(core_record.read_text())
    if sha(compiler) != core_values['host_frontend_sha256'] or sha(core) != core_values['output_sha256']:
        raise RuntimeError('Image Playground requires the matching source Swift build')

    sdk = build / 'sdk'
    if sdk.exists():
        shutil.rmtree(sdk)
    shutil.copytree(root / 'sdk/include', sdk)
    objc_dir = guest / ('arm64-objects/objc-headers/objc' if arch == 'arm64' else 'objc-headers/objc')
    shutil.copytree(objc_dir, sdk / 'objc', dirs_exist_ok=True)
    foundation = frameworks / 'Foundation.framework/Versions/C/Foundation'
    concurrency = lib / 'swift/libswift_Concurrency.dylib'
    inputs = {'source': sha(source), 'lock': sha(lock), 'swift_core_record': sha(core_record), 'architecture': arch}
    for path, outputs in [(args.foundation_build / 'final-record.json', [
        foundation, resource / 'macosx/Foundation.swiftmodule']),
        (args.concurrency_build / 'build-record.json', [concurrency, resource / 'macosx/_Concurrency.swiftmodule'])]:
        expected = {Path(item['path']).name: item['sha256'] for item in json.loads(path.read_text())['outputs']}
        if any(sha(item) != expected[item.name] for item in outputs):
            raise RuntimeError('Image Playground source dependency changed: ' + str(path))
        inputs[str(path)] = sha(path)
    appkit = frameworks / 'AppKit.framework/Versions/C/AppKit'
    inputs['appkit'] = sha(appkit)
    inputs['objc_header_modulemap'] = sha(sdk / 'module.modulemap')

    commands = []
    def run(name, cmd):
        command = list(map(str, cmd))
        proc = subprocess.run(command, text=True, capture_output=True)
        commands.append({'name': name, 'command': command, 'exit': proc.returncode,
                         'stdout': proc.stdout, 'stderr': proc.stderr})
        save(build / 'commands.json', commands)
        if proc.returncode:
            raise RuntimeError(name + ' failed: ' + proc.stderr)

    module = resource / 'macosx/ImagePlayground.swiftmodule'
    obj = build / 'ImagePlayground.o'
    run('Swift source compile', [compiler, '-emit-object', '-emit-module', '-emit-module-path', module,
        '-o', obj, '-target', f'{arch}-apple-macosx15.1', '-enable-objc-interop',
        '-module-name', 'ImagePlayground', '-enable-library-evolution', '-parse-as-library', '-O',
        '-resource-dir', resource, '-I', resource / 'macosx', '-I', sdk,
        '-module-cache-path', build / 'clang-cache', '-runtime-compatibility-version', 'none',
        '-disable-all-autolinking', '-disable-autolinking-runtime-compatibility-dynamic-replacements',
        '-disable-autolinking-runtime-compatibility-concurrency', '-disable-implicit-string-processing-module-import',
        '-disable-objc-attr-requires-foundation-module', '-Xcc', '-nostdinc', '-Xcc', '-I' + str(sdk),
        '-Xcc', '-isystem', '-Xcc', host / 'lib/clang/17/include', source])
    bundle = frameworks / 'ImagePlayground.framework'
    image = bundle / 'Versions/A/ImagePlayground'
    image.parent.mkdir(parents=True, exist_ok=True)
    fixup_flag = '-fixup_chains' if arch == 'arm64' else '-no_fixup_chains'
    extra_link = [guest / 'arm64-objects/libArmHost.tbd'] if arch == 'arm64' else []
    run('strict framework link', [args.linker, '-Z', '-arch', arch, '-platform_version', 'macos', '15.1', SDK_VERSION,
        fixup_flag, '-no_implicit_dylibs', '-syslibroot', runtime, '-L', guest / ('arm64-objects' if arch == 'arm64' else 'guest-objects'),
        '-dylib', '-install_name', '/System/Library/Frameworks/ImagePlayground.framework/Versions/A/ImagePlayground',
        '-compatibility_version', '1.0', '-current_version', '1.0', obj, appkit, foundation, core, concurrency,
        lib / 'swift/libswiftObjectiveC.dylib', lib / 'libobjc.A.dylib', lib / 'libSystem.B.dylib', *extra_link, '-o', image])
    for link, dest in [(bundle / 'Versions/Current', 'A'), (bundle / 'ImagePlayground', 'Versions/Current/ImagePlayground')]:
        if not link.is_symlink():
            link.symlink_to(dest)
    save(build / 'build-record.json', {'scope': 'Image Playground controller and unavailable/cancellation contract',
        'inputs': inputs, 'outputs': [{'path': str(p), 'sha256': sha(p)} for p in (image, module, obj)]})


if __name__ == '__main__':
    main()
