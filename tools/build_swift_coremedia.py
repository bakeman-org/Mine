#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Build the licensed CoreMedia Swift overlay over Mine's native guest framework."""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import subprocess

from build_swift_runtime import swift_guest_paths, swift_source_paths, swift_target_info
from guest_versions import ARM64_DEPLOYMENT_TARGET, SDK_VERSION, X86_DEPLOYMENT_TARGET

INSTALL_NAME = '/System/Library/Frameworks/CoreMedia.framework/Versions/A/CoreMedia'


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ('root', 'build', 'guest-build', 'swift-build', 'runtime', 'linker'):
        parser.add_argument('--' + name, type=Path, required=True)
    parser.add_argument('--clang', type=Path)
    args = parser.parse_args()
    root, build, guest, swift, runtime = (
        getattr(args, key).resolve() for key in ('root', 'build', 'guest_build', 'swift_build', 'runtime')
    )
    build.mkdir(parents=True, exist_ok=True)

    lock_path = root / 'third_party/swift-coremedia.lock.json'
    lock = json.loads(lock_path.read_text())
    for item in lock['licenses'] + lock['vendored_inputs'] + lock['C_inputs']:
        if digest(root / item['path']) != item['sha256']:
            raise RuntimeError('source/license differs from lock: ' + item['path'])

    _, host, core_record = swift_source_paths(swift)
    arch, _ = swift_target_info(core_record['target'])
    deployment = ARM64_DEPLOYMENT_TARGET if arch == 'arm64' else X86_DEPLOYMENT_TARGET
    guest_paths = swift_guest_paths(guest, arch)
    frontend = host / 'bin/swift-frontend'
    core = runtime / 'usr/lib/swift/libswiftCore.dylib'
    if digest(frontend) != core_record['host_frontend_sha256'] or digest(core) != core_record['output_sha256']:
        raise RuntimeError('compiler/Core differs from normal source build')

    manifest_path = guest_paths['native'] / 'build-manifest.json'
    manifest = json.loads(manifest_path.read_text())
    image = runtime / INSTALL_NAME.lstrip('/')
    recipes = [c for c in manifest['commands']
               if '-install_name' in c and c[c.index('-install_name') + 1] == INSTALL_NAME
               and Path(c[c.index('-o') + 1]) == image]
    if len(recipes) != 1:
        raise RuntimeError('expected exactly one normal CoreMedia Guest link recipe')
    objects = [Path(item) for item in recipes[0] if item.endswith('.o')]
    if not objects or any(not item.is_relative_to(guest) or not item.is_file() for item in objects):
        raise RuntimeError('CoreMedia must use normal same-build Guest objects')
    record = {
        'module': 'CoreMedia', 'architecture': arch, 'scope': lock['scope'],
        'source_lock_sha256': digest(lock_path),
        'swift_core_record_sha256': digest(swift / 'build-record.json'),
        'guest_manifest_sha256': digest(manifest_path),
        'C_image': {'path': str(image), 'sha256': digest(image)},
        'C_objects': [{'path': str(item), 'sha256': digest(item)} for item in objects],
        'commands': [],
    }

    def run(name, command):
        command = list(map(str, command))
        result = subprocess.run(command, capture_output=True, text=True)
        (build / (name + '.stdout')).write_text(result.stdout)
        (build / (name + '.stderr')).write_text(result.stderr)
        record['commands'].append({'command': command, 'exit': result.returncode})
        (build / 'CoreMedia-commands.json').write_text(json.dumps(record, indent=2) + '\n')
        if result.returncode:
            raise RuntimeError(name + ' failed; see ' + str(build / (name + '.stderr')))

    resource = swift / 'resource'
    view = build / 'resource'
    if view.exists():
        shutil.rmtree(view)
    (view / 'macosx').mkdir(parents=True)
    names = ['module.modulemap', 'shims', 'macosx/Swift.swiftmodule']
    if arch == 'x86_64':
        names.append('macosx/layouts-x86_64.yaml')
    for name in names:
        (view / name).symlink_to(resource / name, target_is_directory=(resource / name).is_dir())

    sdk = build / 'sdk'
    if sdk.exists():
        shutil.rmtree(sdk)
    shutil.copytree(root / 'sdk/include', sdk)
    shutil.copytree(guest_paths['objc'] / 'objc', sdk / 'objc', dirs_exist_ok=True)
    obj = build / 'CoreMedia.o'
    module = resource / 'macosx/CoreMedia.swiftmodule'
    run('swift-CoreMedia', [
        frontend, '-emit-object', '-emit-module', '-emit-module-path', module, '-o', obj,
        '-target', f'{arch}-apple-macosx{deployment}', '-enable-objc-interop',
        '-import-underlying-module', '-module-name', 'CoreMedia', '-enable-library-evolution',
        '-parse-as-library', '-O', '-resource-dir', view, '-I', view / 'macosx', '-I', sdk,
        '-module-cache-path', build / 'clang-cache', '-runtime-compatibility-version', 'none',
        '-disable-all-autolinking', '-disable-autolinking-runtime-compatibility-dynamic-replacements',
        '-disable-autolinking-runtime-compatibility-concurrency', '-disable-implicit-concurrency-module-import',
        '-disable-implicit-string-processing-module-import', '-disable-objc-attr-requires-foundation-module',
        '-Xcc', '-nostdinc', '-Xcc', '-I' + str(sdk), '-Xcc', '-isystem', '-Xcc',
        host / 'lib/clang/17/include', *(root / item['path'] for item in lock['vendored_inputs']),
    ])

    extras = [obj]
    if args.clang:
        force_src = build / 'CoreMedia-force-load.s'
        force_obj = build / 'CoreMedia-force-load.o'
        force_src.write_text('.section __DATA,__data\n.globl __swift_FORCE_LOAD_$_swiftCoreMedia\n'
                             '.p2align 3\n__swift_FORCE_LOAD_$_swiftCoreMedia:\n.quad 1\n')
        run('force-load-CoreMedia', [args.clang, '-target', f'{arch}-apple-macos{deployment}',
                                     '-c', force_src, '-o', force_obj])
        extras.append(force_obj)
    install_name = '/usr/lib/swift/libswiftCoreMedia.dylib'
    destination = runtime / install_name.lstrip('/')
    pending = destination.with_suffix('.tmp')
    run('link-CoreMedia', [
        args.linker, '-Z', '-arch', arch, '-platform_version', 'macos', deployment, SDK_VERSION,
        '-no_fixup_chains', '-no_implicit_dylibs', '-syslibroot', runtime, '-L', guest_paths['host_stub'].parent,
        '-dylib', '-install_name', install_name, *extras, image, core, runtime / 'usr/lib/libSystem.B.dylib',
        '-o', pending,
    ])
    pending.replace(destination)
    record['outputs'] = [{'path': str(item), 'sha256': digest(item)} for item in [destination, module, *extras]]
    record['compiler_sdk_view'] = str(sdk)
    (build / 'CoreMedia-record.json').write_text(json.dumps(record, indent=2) + '\n')
    print(json.dumps({'module': 'CoreMedia', 'architecture': arch, 'source_built': True,
                      'record': str(build / 'CoreMedia-record.json')}))


if __name__ == '__main__':
    main()
