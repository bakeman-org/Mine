#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Build the locked upstream Swift regex parser, engine and Unicode tables."""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import tarfile

from fetch_sources import download
from guest_versions import SDK_VERSION
from build_swift_runtime import swift_guest_paths, swift_source_paths, swift_target_info


def digest(path):
    with Path(path).open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ('root', 'build', 'guest-build', 'swift-build', 'runtime', 'clang', 'linker'):
        parser.add_argument('--' + name, type=Path, required=True)
    args = parser.parse_args()
    root, build, guest, swift, runtime = (
        getattr(args, name).resolve() for name in
        ('root', 'build', 'guest_build', 'swift_build', 'runtime'))
    build.mkdir(parents=True, exist_ok=True)
    lock_path = root / 'third_party/swift-stringprocessing.lock.json'
    lock = json.loads(lock_path.read_text())
    archive = download(lock['upstream'])
    inputs = build / 'inputs'
    source = inputs / lock['upstream']['source_directory']
    required = [source / name for name in lock['files']]
    if not all(path.is_file() for path in required):
        with tarfile.open(archive) as package:
            members = [member for member in package.getmembers()
                       if member.name.partition('/')[2] in lock['files']]
            package.extractall(inputs, members=members, filter='data')
    for name, expected in lock['files'].items():
        if digest(source / name) != expected:
            raise RuntimeError('StringProcessing source differs from lock: ' + name)
    license_path = root / lock['license']['path']
    if digest(license_path) != lock['license']['sha256']:
        raise RuntimeError('StringProcessing license differs from lock')

    core_record_path = swift / 'build-record.json'
    swift_source, host, core_record = swift_source_paths(swift)
    arch, _ = swift_target_info(core_record['target'])
    deployment = lock['deployment']
    target = f'{arch}-apple-macosx{deployment}'
    frontend = host / 'bin/swift-frontend'
    core = runtime / 'usr/lib/swift/libswiftCore.dylib'
    if (digest(frontend) != core_record['host_frontend_sha256'] or
            digest(core) != core_record['output_sha256']):
        raise RuntimeError('StringProcessing requires the matching normal Swift compiler and Core')
    availability = swift_source / 'utils/availability-macros.def'
    if digest(availability) != lock['availability_macros_sha256']:
        raise RuntimeError('StringProcessing requires the matching Swift availability definitions')

    resource = build / 'resource-view'
    if resource.exists():
        shutil.rmtree(resource)
    (resource / 'macosx').mkdir(parents=True)
    core_resources = ['module.modulemap', 'shims', 'macosx/Swift.swiftmodule']
    if arch == 'x86_64':
        core_resources.append('macosx/layouts-x86_64.yaml')
    for name in core_resources:
        original = swift / 'resource' / name
        (resource / name).symlink_to(original, target_is_directory=original.is_dir())
    sdk = build / 'sdk-view'
    if sdk.exists():
        shutil.rmtree(sdk)
    shutil.copytree(root / 'sdk/include', sdk)
    record = {'architecture': arch, 'source_lock_sha256': digest(lock_path), 'source_archive_sha256': digest(archive),
              'source_files': lock['files'], 'license_sha256': digest(license_path),
              'swift_core_record_sha256': digest(core_record_path),
              'Core_sha256': digest(core), 'frontend_sha256': digest(frontend),
              'availability_sha256': digest(availability), 'commands': []}

    def run(label, command):
        command = list(map(str, command))
        result = subprocess.run(command, capture_output=True, text=True)
        (build / (label + '.stdout')).write_text(result.stdout)
        (build / (label + '.stderr')).write_text(result.stderr)
        record['commands'].append({'label': label, 'command': command, 'exit': result.returncode})
        (build / 'commands.json').write_text(json.dumps(record, indent=2) + '\n')
        if result.returncode:
            raise RuntimeError(label + ' failed, see ' + str(build / (label + '.stderr')))

    clang_include = Path(subprocess.check_output(
        [str(args.clang), '-print-resource-dir'], text=True).strip()) / 'include'
    objects = []
    for name in lock['c_sources']:
        obj = build / (Path(name).stem + '.o')
        run('C-' + obj.stem, [args.clang, '-target', target, '-nostdinc', '-I', sdk,
            '-isystem', clang_include, '-O2', '-fno-stack-protector', '-c', source / name, '-o', obj])
        objects.append(obj)

    base = [frontend, '-emit-object', '-emit-module', '-whole-module-optimization',
            '-target', target, '-enable-objc-interop', '-enable-library-evolution',
            '-parse-as-library', '-swift-version', '5', '-O', '-resource-dir', resource,
            '-I', resource / 'macosx', '-I', sdk, '-module-cache-path', build / 'clang-cache',
            '-runtime-compatibility-version', 'none', '-disable-all-autolinking',
            '-disable-autolinking-runtime-compatibility-dynamic-replacements',
            '-disable-autolinking-runtime-compatibility-concurrency',
            '-disable-implicit-concurrency-module-import', '-disable-implicit-string-processing-module-import',
            '-disable-objc-attr-requires-foundation-module', '-Xcc', '-nostdinc',
            '-Xcc', '-I' + str(sdk), '-Xcc', '-isystem', '-Xcc', frontend.parents[1] / 'lib/clang/17/include']
    for line in availability.read_text().splitlines():
        if line.strip() and not line.startswith('#'):
            base += ['-define-availability', line]

    lib = runtime / 'usr/lib'
    swift_lib = lib / 'swift'
    link = [args.linker, '-Z', '-arch', arch, '-platform_version', 'macos', deployment, SDK_VERSION,
            '-syslibroot', runtime, '-no_fixup_chains', '-no_implicit_dylibs',
            '-L', swift_guest_paths(guest, arch)['host_stub'].parent, '-dylib']
    module_dependencies = {
        '_RegexParser': (),
        '_StringProcessing': ('_RegexParser',),
        'RegexBuilder': ('_RegexParser', '_StringProcessing'),
    }
    outputs = []
    for module, filenames in lock['modules'].items():
        actual = {str(path.relative_to(source)) for path in (source / 'Sources' / module).rglob('*.swift')}
        if actual != set(filenames):
            raise RuntimeError('StringProcessing source enumeration differs from lock: ' + module)
        obj = build / (module + '.o')
        compiled = resource / 'macosx' / (module + '.swiftmodule')
        module_flags = ['-enable-experimental-pairwise-build-block'] if module == 'RegexBuilder' else []
        run(module + '-compile', [*base, *module_flags, '-module-name', module,
            '-module-link-name', 'swift' + module, '-emit-module-path', compiled,
            '-o', obj, *[source / name for name in filenames]])
        image = swift_lib / ('libswift' + module + '.dylib')
        extra_objects = objects if module == '_StringProcessing' else []
        dependencies = [swift_lib / ('libswift' + dependency + '.dylib')
                        for dependency in module_dependencies[module]]
        run(module + '-link', [*link, '-install_name', '/usr/lib/swift/' + image.name,
            obj, *extra_objects, *dependencies, core, lib / 'libobjc.A.dylib',
            lib / 'libSystem.B.dylib', '-o', image])
        public_module = swift / 'resource/macosx' / compiled.name
        shutil.copy2(compiled, public_module)
        outputs += [image, public_module, obj]
    record['outputs'] = [{'path': str(path), 'sha256': digest(path)} for path in outputs]
    (build / 'build-record.json').write_text(json.dumps(record, indent=2) + '\n')
    print(json.dumps({'source_built': True, 'modules': list(lock['modules']),
                      'record': str(build / 'build-record.json')}))


if __name__ == '__main__':
    main()
