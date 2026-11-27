#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Build licensed Swift System and the supported AppleArchive stream operations."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess

from build_swift_runtime import swift_guest_paths, swift_source_paths, swift_target_info
from guest_versions import SDK_VERSION


def digest(path):
    with Path(path).open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ('root', 'build', 'guest-build', 'swift-build', 'foundation-build', 'runtime', 'linker'):
        parser.add_argument('--' + name, type=Path, required=True)
    args = parser.parse_args()
    root, build, guest, swift, runtime = (
        getattr(args, name).resolve() for name in ('root', 'build', 'guest_build', 'swift_build', 'runtime'))
    build.mkdir(parents=True, exist_ok=True)
    lockpath = root / 'third_party/swift-applearchive.lock.json'
    lock = json.loads(lockpath.read_text())
    core_record_path = swift / 'build-record.json'
    _, host, core_record = swift_source_paths(swift)
    arch, _ = swift_target_info(core_record['target'])
    guest_paths = swift_guest_paths(guest, arch)
    foundation_record_path = args.foundation_build / 'final-record.json'
    foundation_record = json.loads(foundation_record_path.read_text())
    compiler = host / 'bin/swift-frontend'
    resource = swift / 'resource'
    lib = runtime / 'usr/lib'
    core = lib / 'swift/libswiftCore.dylib'
    foundation = runtime / 'System/Library/Frameworks/Foundation.framework/Versions/C/Foundation'
    expected = {Path(item['path']).name: item['sha256'] for item in foundation_record['outputs']}
    required = [foundation, resource / 'macosx/Foundation.swiftmodule', lib / 'swift/libswiftFoundation.dylib']
    for path in required:
        if digest(path) != expected[path.name]:
            raise RuntimeError('AppleArchive requires matching normal Swift Foundation input: ' + str(path))
    if digest(compiler) != core_record['host_frontend_sha256'] or digest(core) != core_record['output_sha256']:
        raise RuntimeError('System requires the normal source Swift compiler and runtime')
    for relative, checksum in lock['files'].items():
        if digest(root / relative) != checksum:
            raise RuntimeError('System or AppleArchive source differs from lock: ' + relative)
    record = {'scope': lock['scope'], 'architecture': arch, 'source_lock_sha256': digest(lockpath),
              'swift_core_record_sha256': digest(core_record_path),
              'foundation_record_sha256': digest(foundation_record_path),
              'compiler_sha256': digest(compiler), 'commands': [], 'outputs': []}

    def run(name, command):
        command = list(map(str, command))
        result = subprocess.run(command, capture_output=True, text=True)
        (build / (name + '.stdout')).write_text(result.stdout)
        (build / (name + '.stderr')).write_text(result.stderr)
        record['commands'].append({'name': name, 'command': command, 'exit': result.returncode})
        (build / 'commands.json').write_text(json.dumps(record, indent=2) + '\n')
        if result.returncode:
            raise RuntimeError(name + ' failed. See ' + str(build / (name + '.stderr')))

    flags = [compiler, '-target', f'{arch}-apple-macosx15.0', '-enable-objc-interop',
             '-enable-library-evolution', '-parse-as-library', '-O', '-resource-dir', resource,
             '-I', resource / 'macosx', '-I', root / 'sdk/include',
             '-module-cache-path', build / 'clang-cache', '-runtime-compatibility-version', 'none',
             '-disable-all-autolinking', '-disable-autolinking-runtime-compatibility-dynamic-replacements',
             '-disable-autolinking-runtime-compatibility-concurrency', '-disable-implicit-concurrency-module-import',
             '-disable-implicit-string-processing-module-import', '-disable-objc-attr-requires-foundation-module',
             '-Xcc', '-nostdinc', '-Xcc', '-I' + str(root / 'sdk/include'),
             '-Xcc', '-I' + str(guest_paths['objc']), '-Xcc', '-isystem', '-Xcc', host / 'lib/clang/17/include']
    system = lib / 'swift/libswiftSystem.dylib'
    archive = lib / 'swift/libswiftAppleArchive.dylib'
    links = [args.linker, '-Z', '-arch', arch, '-platform_version', 'macos', '15.0', SDK_VERSION,
             '-no_fixup_chains', '-no_implicit_dylibs', '-syslibroot', runtime, '-L', guest_paths['host_stub'].parent,
             '-L', lib, '-L', lib / 'system', '-F', runtime / 'System/Library/Frameworks', '-dylib']
    sources = [root / path for path in lock['System_sources']]
    obj = build / 'System.o'
    module = resource / 'macosx/System.swiftmodule'
    run('System-source', [*flags, '-D', 'SYSTEM_PACKAGE_DARWIN', '-module-name', 'System',
                          '-emit-object', '-emit-module', '-emit-module-path', module, *sources, '-o', obj])
    run('System-link', [*links, '-install_name', '/usr/lib/swift/libswiftSystem.dylib', obj,
                        core, lib / 'libSystem.B.dylib', '-o', system])
    record['outputs'].extend({'path': str(p), 'sha256': digest(p)} for p in (system, module, obj))
    sources = [root / path for path in lock['AppleArchive_sources']]
    obj = build / 'AppleArchive.o'
    module = resource / 'macosx/AppleArchive.swiftmodule'
    run('AppleArchive-source', [*flags, '-module-name', 'AppleArchive', '-emit-object', '-emit-module',
                                '-emit-module-path', module, *sources, '-o', obj])
    dependencies = [system, core, foundation, lib / 'libobjc.A.dylib', lib / 'libSystem.B.dylib',
                    lib / 'libz.1.dylib']
    run('AppleArchive-link', [*links, '-install_name', '/usr/lib/swift/libswiftAppleArchive.dylib', obj,
                              *dependencies, '-o', archive])
    record['dependencies'] = {str(path): digest(path) for path in dependencies}
    record['outputs'].extend({'path': str(p), 'sha256': digest(p)} for p in (archive, module, obj))
    (build / 'build-record.json').write_text(json.dumps(record, indent=2) + '\n')
    print('System and AppleArchive built from licensed source', flush=True)


if __name__ == '__main__':
    main()
