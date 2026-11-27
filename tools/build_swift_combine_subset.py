#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Build the general guest Combine subset. Not an Apple ABI certificate."""
from guest_versions import SDK_VERSION, X86_DEPLOYMENT_TARGET
import argparse
import json
import subprocess
from pathlib import Path

from build_swift_runtime import sha256


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ('root', 'build', 'guest-build', 'swift-build', 'runtime', 'clang', 'linker', 'resource-dir'):
        parser.add_argument('--' + name, type=Path, required=True)
    args = parser.parse_args()
    root, build, guest, swift, runtime = (
        getattr(args, name).resolve() for name in ('root', 'build', 'guest_build', 'swift_build', 'runtime'))
    build.mkdir(parents=True, exist_ok=True)
    core_record_path = swift / 'build-record.json'
    core_record = json.loads(core_record_path.read_text())
    host = swift / 'host/swift-6.0.3-RELEASE-ubuntu22.04/usr'
    frontend = host / 'bin/swift-frontend'
    core = runtime / 'usr/lib/swift/libswiftCore.dylib'
    if sha256(frontend) != core_record['host_frontend_sha256'] or sha256(core) != core_record['output_sha256']:
        raise RuntimeError('compiler/Core differs from the completed Swift runtime build')
    sources = [root / 'src/frameworks/Combine/Combine.swift']
    header = root / 'sdk/include/Combine/CombineQueue.h'
    helper_source = root / 'src/frameworks/Combine/CombineQueue.c'
    record = {
        'module': 'Combine',
        'scope': 'Publisher/Subscriber/Just/CurrentValueSubject/Published/ObservableObject/sink/receive(on:)',
        'apple_abi_proven': False,
        'swift_core_record_sha256': sha256(core_record_path),
        'sources': [{'path': str(path.relative_to(root)), 'sha256': sha256(path)} for path in [*sources, helper_source, header]],
        'commands': [],
    }

    def run(name, command):
        command = list(map(str, command))
        result = subprocess.run(command, capture_output=True, text=True)
        (build / (name + '.stdout')).write_text(result.stdout)
        (build / (name + '.stderr')).write_text(result.stderr)
        record['commands'].append({'name': name, 'command': command, 'exit': result.returncode})
        (build / 'commands.json').write_text(json.dumps(record, indent=2) + '\n')
        if result.returncode:
            raise RuntimeError(name + ' failed. See ' + str(build / (name + '.stderr')))

    helper = build / 'CombineQueue.o'
    run('Combine-queue', [
        args.clang, '-target', 'x86_64-apple-macos' + X86_DEPLOYMENT_TARGET, '-std=c11', '-fblocks', '-ffreestanding',
        '-fno-builtin', '-fno-stack-protector', '-O1', '-nostdinc',
        '-I', root / 'sdk/include', '-I', guest / 'dispatch-source',
        '-isystem', args.resource_dir / 'include',
        '-c', helper_source, '-o', helper,
    ])
    resource = swift / 'resource'
    view = build / 'Combine-resource'
    if view.exists():
        import shutil
        shutil.rmtree(view)
    (view / 'macosx').mkdir(parents=True)
    for name in ('module.modulemap', 'shims', 'macosx/Swift.swiftmodule', 'macosx/layouts-x86_64.yaml'):
        (view / name).symlink_to(resource / name, target_is_directory=(resource / name).is_dir())
    module = resource / 'macosx/Combine.swiftmodule'
    obj = build / 'Combine.o'
    run('Combine-source', [
        frontend, '-emit-object', '-emit-module', '-emit-module-path', module, '-o', obj,
        '-target', 'x86_64-apple-macosx' + X86_DEPLOYMENT_TARGET, '-enable-objc-interop', '-swift-version', '5',
        '-module-name', 'Combine', '-enable-library-evolution', '-parse-as-library', '-O',
        '-resource-dir', view, '-I', view / 'macosx', '-I', root / 'sdk/include',
        '-module-cache-path', build / 'clang-cache', '-runtime-compatibility-version', 'none',
        '-disable-all-autolinking', '-disable-autolinking-runtime-compatibility-dynamic-replacements',
        '-disable-autolinking-runtime-compatibility-concurrency', '-disable-implicit-concurrency-module-import',
        '-disable-implicit-string-processing-module-import', '-disable-objc-attr-requires-foundation-module',
        '-Xcc', '-nostdinc', '-Xcc', '-I' + str(root / 'sdk/include'), '-Xcc', '-isystem',
        '-Xcc', host / 'lib/clang/17/include', *sources,
    ])
    image = runtime / 'System/Library/Frameworks/Combine.framework/Versions/A/Combine'
    image.parent.mkdir(parents=True, exist_ok=True)
    lib = runtime / 'usr/lib'
    run('Combine-link', [
        args.linker, '-Z', '-arch', 'x86_64', '-platform_version', 'macos', X86_DEPLOYMENT_TARGET, SDK_VERSION,
        '-no_fixup_chains', '-no_implicit_dylibs', '-syslibroot', runtime,
        '-L', guest / 'guest-objects', '-L', lib, '-L', lib / 'system',
        '-dylib', '-install_name', '/System/Library/Frameworks/Combine.framework/Versions/A/Combine',
        obj, helper, core, lib / 'libobjc.A.dylib', lib / 'libSystem.B.dylib',
        lib / 'system/libdispatch.dylib', lib / 'system/libsystem_blocks.dylib', '-o', image,
    ])
    bundle = image.parents[2]
    for path, target in ((bundle / 'Versions/Current', 'A'), (bundle / 'Combine', 'Versions/Current/Combine')):
        if path.is_symlink() or path.exists():
            path.unlink()
        path.symlink_to(target)
    record['outputs'] = [{'path': str(path), 'sha256': sha256(path)} for path in (image, module, obj, helper)]
    (build / 'Combine-subset-record.json').write_text(json.dumps(record, indent=2) + '\n')
    print(json.dumps({'module': 'Combine', 'source_built': True, 'Apple_ABI_proven': False}), flush=True)


if __name__ == '__main__':
    main()
