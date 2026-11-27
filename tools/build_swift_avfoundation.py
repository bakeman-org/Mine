#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Compile the real AVAsset asynchronous-property overlay over the normal Guest framework."""
from pathlib import Path
import argparse
import hashlib
import json
import shutil
import subprocess

from build_swift_runtime import swift_guest_paths, swift_source_paths, swift_target_info
from guest_versions import SDK_VERSION


def digest(path):
    with Path(path).open('rb') as file:
        return hashlib.file_digest(file, 'sha256').hexdigest()


def require_products(record, products):
    expected = {Path(item['path']).name: item['sha256'] for item in record['outputs']}
    for product in products:
        if digest(product) != expected.get(product.name):
            raise RuntimeError('AVFoundation needs the matching normal source product: ' + str(product))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ['root', 'build', 'guest-build', 'swift-build', 'foundation-build',
                 'coremedia-build', 'concurrency-build', 'runtime', 'linker']:
        parser.add_argument('--' + name, type=Path, required=True)
    args = parser.parse_args()
    root, build, guest, swift, foundation, media, concurrency, runtime = (
        getattr(args, n).resolve() for n in ['root', 'build', 'guest_build', 'swift_build',
            'foundation_build', 'coremedia_build', 'concurrency_build', 'runtime'])
    build.mkdir(parents=True, exist_ok=True)
    lock_path = root / 'third_party/swift-avfoundation.lock.json'
    lock = json.loads(lock_path.read_text())
    for item in lock['sources']:
        if digest(root / item['path']) != item['sha256']:
            raise RuntimeError('reviewed AVFoundation source changed: ' + item['path'])
    core_record_path = swift / 'build-record.json'
    _, host, core_record = swift_source_paths(swift)
    arch, _ = swift_target_info(core_record['target'])
    guest_paths = swift_guest_paths(guest, arch)
    frontend = host / 'bin/swift-frontend'
    lib = runtime / 'usr/lib'
    core = lib / 'swift/libswiftCore.dylib'
    if digest(frontend) != core_record['host_frontend_sha256'] or digest(core) != core_record['output_sha256']:
        raise RuntimeError('AVFoundation needs the completed Swift compiler and Core pair')
    resource = swift / 'resource'
    modules = resource / 'macosx'
    framework_root = runtime / 'System/Library/Frameworks'
    foundation_image = framework_root / 'Foundation.framework/Versions/C/Foundation'
    media_image = framework_root / 'CoreMedia.framework/Versions/A/CoreMedia'
    swift_foundation = lib / 'swift/libswiftFoundation.dylib'
    swift_media = lib / 'swift/libswiftCoreMedia.dylib'
    swift_concurrency = lib / 'swift/libswift_Concurrency.dylib'
    foundation_record = foundation / 'final-record.json'
    media_record = media / 'CoreMedia-record.json'
    concurrency_record = concurrency / 'build-record.json'
    require_products(json.loads(foundation_record.read_text()),
                     [foundation_image, swift_foundation, modules / 'Foundation.swiftmodule'])
    cm = json.loads(media_record.read_text())
    require_products(cm, [swift_media, modules / 'CoreMedia.swiftmodule'])
    if digest(media_image) != cm['C_image']['sha256']:
        raise RuntimeError('Swift and C CoreMedia must come from the same completed source build')
    require_products(json.loads(concurrency_record.read_text()), [swift_concurrency, modules / '_Concurrency.swiftmodule'])
    guest_manifest = guest_paths['native'] / 'build-manifest.json'
    manifest = json.loads(guest_manifest.read_text())
    av_relative = 'System/Library/Frameworks/AVFoundation.framework/Versions/A/AVFoundation'
    av = runtime / av_relative
    system = lib / 'libSystem.B.dylib'
    expected = {x['path']: x['sha256'] for x in manifest.get('outputs', [])}
    for image, relative in [(av, av_relative), (system, 'usr/lib/libSystem.B.dylib')]:
        if arch == 'arm64':
            # The ARM build records the link commands, including staged System
            # images. Check the install name and the final output together.
            recipes = [c for c in manifest['commands']
                       if '-install_name' in c and c[c.index('-install_name') + 1] == '/' + relative
                       and Path(c[c.index('-o') + 1]) == image]
            if len(recipes) != 1 or not image.is_file():
                raise RuntimeError('AVFoundation needs the final same-build Guest image: ' + relative)
        elif digest(image) != expected.get('runtime/' + relative):
            raise RuntimeError('AVFoundation needs the completed same-build Guest image: ' + relative)
    record = {'scope': lock['scope'], 'architecture': arch, 'source_lock_sha256': digest(lock_path), 'commands': [],
              'swift_core_record_sha256': digest(core_record_path),
              'foundation_record_sha256': digest(foundation_record), 'coremedia_record_sha256': digest(media_record),
              'concurrency_record_sha256': digest(concurrency_record), 'guest_manifest_sha256': digest(guest_manifest),
              'AVFoundation_sha256': digest(av), 'System_sha256': digest(system)}
    view = build / 'resource-view'
    if view.exists():
        shutil.rmtree(view)
    (view / 'macosx').mkdir(parents=True)
    names = ['module.modulemap', 'shims']
    if arch == 'x86_64':
        names.append('macosx/layouts-x86_64.yaml')
    names += [f'macosx/{module}.swiftmodule' for module in (
        'Swift', 'Combine', 'Foundation', 'CoreFoundation', 'CoreGraphics', 'ObjectiveC', 'CoreMedia', '_Concurrency'
    ) if (modules / f'{module}.swiftmodule').exists()]
    for name in names:
        (view / name).symlink_to(resource / name, target_is_directory=(resource / name).is_dir())
    sdk = build / 'sdk-view'
    if sdk.exists():
        shutil.rmtree(sdk)
    shutil.copytree(root / 'sdk/include', sdk)
    shutil.copytree(guest_paths['objc'] / 'objc', sdk / 'objc', dirs_exist_ok=True)
    # Match the installed SDK: asynchronous media APIs expose dispatch queues.
    # Use the same source-built public headers as the guest runtime.
    dispatch_headers = guest_paths['dispatch']
    shutil.copytree(dispatch_headers / 'dispatch', sdk / 'dispatch', dirs_exist_ok=True)
    for name in ('object.h', 'generic_base.h', 'generic_unix_base.h'):
        destination = sdk / 'os' / name
        if not destination.exists():
            shutil.copy2(dispatch_headers / 'os' / name, destination)
    record['sdk_modulemap_sha256'] = digest(sdk / 'module.modulemap')

    def run(name, command):
        command = list(map(str, command))
        result = subprocess.run(command, capture_output=True, text=True)
        (build / (name + '.stdout')).write_text(result.stdout)
        (build / (name + '.stderr')).write_text(result.stderr)
        record['commands'].append({'command': command, 'exit': result.returncode})
        (build / 'commands.json').write_text(json.dumps(record, indent=2) + '\n')
        if result.returncode:
            raise RuntimeError(name + ' failed, see ' + str(build / (name + '.stderr')))

    obj = build / 'AVFoundation.o'
    module = modules / 'AVFoundation.swiftmodule'
    host = frontend.parents[1]
    run('compile', [frontend, '-emit-object', '-emit-module', '-emit-module-path', module, '-o', obj,
        '-target', f'{arch}-apple-macosx15.0', '-enable-objc-interop', '-import-underlying-module',
        '-module-name', 'AVFoundation', '-module-link-name', 'swiftAVFoundation',
        '-enable-library-evolution', '-parse-as-library', '-O', '-resource-dir', view,
        '-I', view / 'macosx', '-I', sdk, '-module-cache-path', build / 'clang-cache',
        '-runtime-compatibility-version', 'none', '-disable-all-autolinking',
        '-disable-autolinking-runtime-compatibility-dynamic-replacements',
        '-disable-autolinking-runtime-compatibility-concurrency', '-disable-implicit-concurrency-module-import',
        '-disable-implicit-string-processing-module-import', '-Xcc', '-fblocks', '-Xcc', '-nostdinc',
        '-Xcc', '-I' + str(sdk), '-Xcc', '-isystem', '-Xcc', host / 'lib/clang/17/include',
        root / 'src/frameworks/AVFoundation/Swift/AsyncProperty.swift'])
    output = lib / 'swift/libswiftAVFoundation.dylib'
    pending = output.with_suffix('.tmp')
    run('link', [args.linker, '-Z', '-arch', arch, '-platform_version', 'macos', '15.0', SDK_VERSION,
        '-no_fixup_chains', '-no_implicit_dylibs', '-syslibroot', runtime, '-L', guest_paths['host_stub'].parent,
        '-dylib', '-install_name', '/usr/lib/swift/libswiftAVFoundation.dylib', obj,
        av, foundation_image, media_image, swift_media, swift_foundation, core, swift_concurrency,
        lib / 'libobjc.A.dylib', system, '-o', pending])
    pending.replace(output)
    record['outputs'] = [{'path': str(p), 'sha256': digest(p)} for p in [output, module, obj]]
    (build / 'build-record.json').write_text(json.dumps(record, indent=2) + '\n')
    print(json.dumps({'source_built': True, 'profile': 'AVFoundation asynchronous duration and tracks',
                      'record': str(build / 'build-record.json')}))


if __name__ == '__main__':
    main()
