#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Build a real Darwin Swift core from locked sources, using offline host tools."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import struct
import subprocess
import sys
import tarfile
import time
from build_guest import build_cached_object, file_digest, guest_compiler_identity
from guest_versions import SDK_VERSION


def sha256(path):
    digest = hashlib.sha256()
    with Path(path).open('rb') as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b''):
            digest.update(chunk)
    return digest.hexdigest()


def extract_locked(archive, item, parent):
    output = parent / item['source_directory']
    if not output.exists():
        # Identity of an existing extraction is enforced by the caller through
        # the locked per-file hashes, so the archive is only required when its
        # extraction is actually pending.
        if not archive.is_file():
            raise RuntimeError(f'offline cache missing: {archive}; run tools/fetch_swift_runtime.py --download explicitly')
        if sha256(archive) != item['sha256']:
            raise RuntimeError(f'archive SHA-256 mismatch: {archive}')
        parent.mkdir(parents=True, exist_ok=True)
        with tarfile.open(archive) as stream:
            stream.extractall(parent, filter='data')
    if not output.is_dir():
        raise RuntimeError(f'locked archive has no expected source directory: {output}')
    return output


def swift_target_info(target):
    match = re.fullmatch(r'(x86_64|arm64)-apple-macos(?:x)?(\d+(?:\.\d+)*)', str(target))
    if not match:
        raise RuntimeError('unsupported Darwin Swift target: ' + str(target))
    arch, minimum = match.groups()
    if arch == 'arm64' and int(minimum.split('.')[0]) < 11:
        raise RuntimeError('ARM64 macOS deployment begins at11.0')
    return arch, minimum


def swift_source_paths(build):
    record = json.loads((build / 'build-record.json').read_text())
    source = Path(record.get('source_directory', build / 'inputs/swift-swift-6.0.3-RELEASE'))
    host = Path(record.get('host_toolchain_directory', build / 'host/swift-6.0.3-RELEASE-ubuntu22.04/usr'))
    return source, host, record


def swift_guest_paths(guest, arch):
    native = guest / 'arm64-objects' if arch == 'arm64' else guest
    return {'native': native, 'objc': native / 'objc-headers', 'cxx': native / 'cxx-headers',
            'dispatch': native / ('dispatch-source-objc' if arch == 'arm64' else 'dispatch-source'),
            'host_stub': native / 'libArmHost.tbd' if arch == 'arm64' else guest / 'guest-objects/libHost.tbd'}


def swift_runtime_cpp_flags(clang, target, source, include, guest, root, libcxx, libcxxabi, resource_dir):
    arch, _ = swift_target_info(target)
    headers = swift_guest_paths(guest, arch)
    cpp = [clang, '-target', target, '-std=c++17', '-Wno-elaborated-enum-base',
           '-fno-exceptions', '-fno-rtti', '-fblocks', '-nostdinc', '-nostdinc++', '-O1', '-g',
           '-fno-stack-protector', '-fno-asynchronous-unwind-tables', *(['-mcx16'] if arch == 'x86_64' else []),
           '-DswiftCore_EXPORTS', '-DSWIFT_THREADING_DARWIN=1', '-DSWIFT_STDLIB_HAS_TYPE_PRINTING=1',
           '-DSWIFT_STDLIB_HAS_DLADDR=1', '-DSWIFT_STDLIB_HAS_DLSYM=1', '-DSWIFT_TARGET_LIBRARY_NAME=swiftRuntime',
           '-DSWIFT_STDLIB_SUPPORT_BACK_DEPLOYMENT=1', '-DSWIFT_LIBRARY_EVOLUTION=1', '-DSWIFT_ENABLE_REFLECTION=1',
           '-DSWIFT_STDLIB_HAS_STDIN=1', '-DSWIFT_STDLIB_HAS_FILESYSTEM=1', '-DSWIFT_STDLIB_HAS_DARWIN_LIBMALLOC=1',
           '-DSWIFT_STDLIB_HAS_ENVIRON=1', '-DSWIFT_STDLIB_HAS_LOCALE=1', '-DSWIFT_RUNTIME_OS_VERSIONING=1',
           '-DSWIFT_STDLIB_SHORT_MANGLING_LOOKUPS=1', '-DSWIFT_STDLIB_ENABLE_UNICODE_DATA=1',
           '-DSWIFT_STDLIB_ENABLE_VECTOR_TYPES=1', '-DSWIFT_LIB_SUBDIR="macosx"', '-DSWIFT_ARCH="' + arch + '"']
    for directory in [include, source / 'include', source / 'stdlib/include', source / 'stdlib/public/SwiftShims',
                      source / 'stdlib/include/llvm/Support', headers['cxx'], libcxx / 'include',
                      libcxxabi / 'include', headers['objc'], root / 'sdk/include']:
        cpp += ['-I', directory]
    cpp += ['-isystem', resource_dir / 'include', '-include', 'CoreFoundation/CFBase.h', '-include', 'assert.h']
    return cpp


def swift_dependencies(path):
    dependencies = set()
    for rule in path.read_text().replace('\\\n', '').splitlines():
        _, separator, values = rule.partition(': ')
        if not separator:
            continue
        for token in re.findall(r'(?:\\[^\n]|[^\s\\])+', values):
            dependencies.add(Path(re.sub(r'\\(.)', r'\1', token).replace('$$', '$')))
    return dependencies


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ['root', 'build', 'guest-build', 'runtime', 'clang', 'linker',
                 'resource-dir', 'libcxx-source', 'libcxxabi-source',
                 'compiler-rt-source', 'math-source', 'blocks-source',
                 'swift-source-archive', 'host-toolchain-archive']:
        parser.add_argument('--' + name, type=Path, required=True)
    parser.add_argument('--target', help='Darwin target; defaults to the locked x86_64 profile')
    parser.add_argument('--shared-input-build', type=Path, help='Reuse verified source and host package from another Swift build')
    parser.add_argument('--runtime-clang', type=Path, help='C/C++ compiler override; ARM defaults to the locked toolchain Clang')
    parser.add_argument('--check-inputs-only', action='store_true')
    parser.add_argument('--link-runtime', type=Path, help='Fresh same-build ObjC bootstrap sysroot for Foundation relink')
    args = parser.parse_args()
    root, build, guest, runtime = (getattr(args, x).resolve() for x in ['root', 'build', 'guest_build', 'runtime'])
    lock = json.loads((root / 'third_party/swift-runtime.lock.json').read_text())
    recipe = json.loads((root / 'third_party/recipes/swift-runtime.json').read_text())
    if lock['version'] != recipe['version'] or lock['version'] != 'swift-6.0.3-RELEASE':
        raise RuntimeError('unsupported or mismatched source/recipe version')
    target = args.target or lock['target']
    arch, minimum = swift_target_info(target)
    headers = swift_guest_paths(guest, arch)
    input_build = args.shared_input_build.resolve() if args.shared_input_build else build
    artifacts = {item['name']: item for item in lock['artifacts']}
    for path, name in [(args.swift_source_archive, 'swift-source'), (args.host_toolchain_archive, 'swift-host-toolchain')]:
        # A host toolchain that is already extracted keeps its locked identity
        # through frontend_sha256 below; allow disk-constrained rebuilds to
        # discard the large host archive once its extraction exists.
        already_extracted = (name == 'swift-host-toolchain' and
                              (input_build / 'host' / artifacts[name]['source_directory']).is_dir())
        if not path.is_file() and not already_extracted:
            raise RuntimeError(f'offline cache missing: {path}; run tools/fetch_swift_runtime.py --download explicitly')
        if path.is_file() and sha256(path) != artifacts[name]['sha256']:
            raise RuntimeError(f'archive SHA-256 mismatch: {path}')
    if args.check_inputs_only:
        print('Locked source and host compiler archives verified offline')
        return
    build.mkdir(parents=True, exist_ok=True)
    extraction_paths = [input_build / 'inputs' / artifacts['swift-source']['source_directory'],
                        input_build / 'host' / artifacts['swift-host-toolchain']['source_directory']]
    needs_extraction = any(not path.is_dir() for path in extraction_paths)
    if needs_extraction and shutil.disk_usage(build).free < 28 * 1024 ** 3:
        raise RuntimeError('need 28 GiB free before source/toolchain extraction; retain at least 25 GiB')
    memory = {line.split(':')[0]: int(line.split()[1]) * 1024
              for line in Path('/proc/meminfo').read_text().splitlines()}
    if memory['MemAvailable'] < 3 * 1024 ** 3:
        raise RuntimeError('need 3 GiB available RAM for the serial Swift build')
    source = extract_locked(args.swift_source_archive, artifacts['swift-source'], input_build / 'inputs')
    toolchain = extract_locked(args.host_toolchain_archive, artifacts['swift-host-toolchain'], input_build / 'host') / 'usr'
    frontend = toolchain / 'bin/swift-frontend'
    if sha256(frontend) != artifacts['swift-host-toolchain']['frontend_sha256']:
        raise RuntimeError('host frontend differs from the locked official package')
    version = subprocess.check_output([str(frontend), '-version'], text=True)
    if lock['compiler_version'] not in version:
        raise RuntimeError('source/host compiler version mismatch: ' + version.strip())
    # Verify the extracted official source against the locked archive, including headers.
    with tarfile.open(args.swift_source_archive) as stream:
        for member in stream:
            if member.isfile():
                path = input_build / 'inputs' / member.name
                expected = hashlib.sha256(stream.extractfile(member).read()).hexdigest()
                if not path.is_file() or sha256(path) != expected:
                    raise RuntimeError('extracted Swift source changed: ' + str(path))
    runtime_clang = args.runtime_clang or (toolchain / 'bin/clang' if arch == 'arm64' else args.clang)
    runtime_resource = (Path(subprocess.check_output([str(runtime_clang), '-print-resource-dir'], text=True).strip())
                        if arch == 'arm64' or args.runtime_clang else args.resource_dir)
    if arch == 'arm64' and not re.search(r'\b(?:aarch64|arm64)\b', subprocess.check_output(
            [str(runtime_clang), '--print-targets'], text=True)):
        raise RuntimeError('Swift runtime compiler has no ARM64 backend: ' + str(runtime_clang))
    link_runtime = args.link_runtime.resolve() if args.link_runtime else runtime
    for path in [headers['objc'] / 'objc/runtime.h', headers['cxx'] / '__config_site',
                 headers['dispatch'] / 'dispatch/dispatch.h', headers['host_stub'],
                 runtime / 'usr/lib/libSystem.B.dylib', runtime / 'usr/lib/libobjc.A.dylib',
                 link_runtime / 'System/Library/Frameworks/Foundation.framework/Versions/C/Foundation']:
        if not path.is_file():
            raise RuntimeError('normal mine_guest source output missing: ' + str(path))
    logs, objects, generated, include = (build / x for x in ['logs', 'objects', 'generated', 'include'])
    for path in [logs, objects, generated, include]:
        path.mkdir(parents=True, exist_ok=True)
    commands = []
    started = time.time()
    hashes = {}
    compiler_identity = guest_compiler_identity(str(runtime_clang), hashes)

    def run(command, name):
        command = list(map(str, command))
        reused = False
        if '-c' in command and '-o' in command:
            output = Path(command[command.index('-o') + 1])
            result = build_cached_object(command, output, hashes, compiler_identity, [])
            reused = result is None
            status = 0 if reused else result.returncode
            stdout = '' if reused else result.stdout.decode(errors='replace')
            stderr = ''
        else:
            result = subprocess.run(command, capture_output=True, text=True)
            status, stdout, stderr = result.returncode, result.stdout, result.stderr
        (logs / (name + '.stdout')).write_text(stdout)
        (logs / (name + '.stderr')).write_text(stderr)
        commands.append({'command': command, 'exit': status, 'reused': reused})
        (build / 'commands.json').write_text(json.dumps(commands, indent=2) + '\n')
        if status:
            raise RuntimeError(f'{name} failed ({status}); see {logs / (name + ".stdout")} and .stderr')

    # Build-local declarations only; no Apple SDK or canonical header writes.
    for subdir in ['swift/Runtime', 'machine', 'mine', 'CoreFoundation', 'mach-o', 'os']:
        (include / subdir).mkdir(parents=True, exist_ok=True)
    (include / 'swift/Runtime/CMakeConfig.h').write_text(
        '#pragma once\n#define SWIFT_BNI_OS_BUILD 0\n#define SWIFT_BNI_XCODE_BUILD 0\n'
        '#define SWIFT_VERSION_MAJOR "6"\n#define SWIFT_VERSION_MINOR "0"\n')
    (include / 'machine/endian.h').write_text('/* SPDX-License-Identifier: MIT */\n#pragma once\n#define LITTLE_ENDIAN 1234\n#define BIG_ENDIAN 4321\n#define BYTE_ORDER LITTLE_ENDIAN\n')
    system = (root / 'sdk/include/mine/system.h').read_text().replace(
        'void _dyld_register_func_for_add_image(void (*)(const void *, long));',
        'struct mach_header;\nvoid _dyld_register_func_for_add_image(void (*)(const struct mach_header *, long));')
    if '#define RTLD_NEXT' not in system:
        system += '\n#ifndef RTLD_NEXT\n#define RTLD_NEXT ((void *)-1)\n#endif\n'
    (include / 'mine/system.h').write_text(system)
    (include / 'unistd.h').write_text((root / 'sdk/include/unistd.h').read_text().replace('extern char *__progname;', 'extern const char *__progname;'))
    (include / 'CoreFoundation/CFBase.h').write_text('#pragma once\n#include_next <CoreFoundation/CFBase.h>\ntypedef unsigned long CFTypeID;\n')
    if not (root / 'sdk/include/mach-o/nlist.h').exists():
        (include / 'mach-o/nlist.h').write_text('/* SPDX-License-Identifier: MIT; Mach-O ABI. */\n#pragma once\n#include <stdint.h>\nstruct nlist_64 { union { uint32_t n_strx; } n_un; uint8_t n_type,n_sect; uint16_t n_desc; uint64_t n_value; };\n')
    loader = '#pragma once\n' + (root / 'sdk/include/mach-o/loader.h').read_text()
    for name, value in [('LC_DYSYMTAB', '0xb'), ('LC_ROUTINES_64', '0x1a'), ('S_LAZY_SYMBOL_POINTERS', '7'),
                        ('INDIRECT_SYMBOL_ABS', '0x40000000'), ('INDIRECT_SYMBOL_LOCAL', '0x80000000')]:
        if not re.search(r'^#define\s+' + name + r'\b', loader, re.M):
            loader += f'\n#define {name} {value}\n'
    if 'struct dysymtab_command' not in loader:
        loader += '\nstruct dysymtab_command { uint32_t cmd,cmdsize,ilocalsym,nlocalsym,iextdefsym,nextdefsym,iundefsym,nundefsym,tocoff,ntoc,modtaboff,nmodtab,extrefsymoff,nextrefsyms,indirectsymoff,nindirectsyms,extreloff,nextrel,locreloff,nlocrel; };\n'
    (include / 'mach-o/loader.h').write_text(loader)
    shutil.copytree(headers['dispatch'] / 'dispatch', include / 'dispatch', dirs_exist_ok=True)
    for path in (headers['dispatch'] / 'os').iterdir():
        if path.is_file() and path.name != 'voucher_private.h' and not (root / 'sdk/include/os' / path.name).exists():
            shutil.copy2(path, include / 'os' / path.name)
    shutil.copy2(args.blocks_source / 'src/BlocksRuntime/Block.h', include / 'Block.h')
    cpp = swift_runtime_cpp_flags(runtime_clang, target, source, include, guest, root,
                                  args.libcxx_source, args.libcxxabi_source, runtime_resource)
    outputs = []

    def compile_source(path, name, flags=()):
        command = list(cpp) + list(flags)
        if path.suffix == '.m':
            command = [v for v in command if v not in ['-std=c++17', '-fno-rtti', '-fno-exceptions']] + ['-fobjc-arc']
        output = objects / (name + '.o')
        run(command + ['-c', path, '-o', output], name)
        outputs.append(output)

    for category in ['runtime', 'support']:
        for relative in recipe[category + '_sources']:
            flags = ['-DSWIFT_SUPPORT_OLD_MANGLING=1', '-I', source / 'stdlib/public'] if category == 'support' else []
            compile_source(source / relative, category + '-' + relative.replace('/', '-'), flags)
        print(category + ' sources compiled', flush=True)
    native_base = generated / 'SwiftNativeNSXXXBase.mm'
    run([sys.executable, source / 'utils/gyb', '--line-directive=', '-D', 'CMAKE_SIZEOF_VOID_P=8', '-o', native_base,
         source / 'stdlib/public/stubs/SwiftNativeNSXXXBase.mm.gyb'], 'gyb-native-base')
    compile_source(native_base, 'native-base')
    math_recipe = json.loads((root / 'third_party/recipes/openlibm.json').read_text())
    c = [runtime_clang, '-target', target, '-nostdinc', '-I', root / 'sdk/include', '-isystem',
         runtime_resource / 'include', '-ffreestanding', '-fno-stack-protector', '-fno-asynchronous-unwind-tables']
    if arch == 'x86_64':
        math = c + math_recipe['flags']
        for directory in math_recipe['include_directories']:
            math += ['-I', args.math_source / directory]
        nearby = generated / 's_nearbyintl.c'
        nearby.write_text((args.math_source / 'src/s_nearbyint.c').read_text() + '\n' + recipe['extra_math_macro'] + '\n')
        for relative in recipe['math_sources'] + [str(nearby)]:
            path = Path(relative) if Path(relative).is_absolute() else args.math_source / relative
            output = objects / ('math-' + path.name + '.o')
            run(math + ['-c', path, '-o', output], 'math-' + path.name)
            outputs.append(output)
    for path, name in [(root / 'src/runtime/swift/mine_swift_platform.c', 'mine-platform'),
                       (args.compiler_rt_source / 'lib/builtins/truncsfhf2.c', 'llvm-half')]:
        output = objects / (name + '.o')
        run(c[:4] + ['-I', include] + c[4:] + ['-O1', '-c', path, '-o', output], name)
        outputs.append(output)
    resource = build / 'resource'
    (resource / 'macosx').mkdir(parents=True, exist_ok=True)
    shutil.copytree(source / 'stdlib/public/SwiftShims/swift/shims', resource / 'shims', dirs_exist_ok=True)
    shutil.copy2(resource / 'shims/parent.modulemap', resource / 'module.modulemap')
    if arch == 'x86_64':
        shutil.copy2(source / 'stdlib/toolchain/legacy_layouts/macosx/layouts-x86_64.yaml', resource / 'macosx')
    core = source / 'stdlib/public/core'
    text = (core / 'CMakeLists.txt').read_text()
    normal = re.search(r'OUT_LIST_NORMAL SWIFTLIB_SOURCES\s+(.*?)\n\s*\)', text, re.S)[1]
    swift_sources = [core / name for name in re.findall(r'^\s*(?:EMBEDDED|NORMAL) ([A-Za-z0-9+_.-]+\.swift)\s*(?:#.*)?$', normal, re.M)]
    normal_gyb = re.search(r'OUT_LIST_NORMAL SWIFTLIB_GYB_SOURCES\s+(.*?)\n\s*\)', text, re.S)[1]
    gybs = re.findall(r'^\s*(?:EMBEDDED|NORMAL) ([A-Za-z0-9_.-]+\.swift.gyb)', normal_gyb, re.M)
    swift_sources.append(core / 'SIMDVector.swift')
    for name in gybs + ['SIMDConcreteOperations.swift.gyb', 'SIMDVectorTypes.swift.gyb']:
        output = generated / name.removesuffix('.gyb')
        run([sys.executable, source / 'utils/gyb', '--line-directive=', '-D', 'CMAKE_SIZEOF_VOID_P=8', '-D', 'arch=' + arch,
             '-o', output, core / name], 'gyb-' + name)
        swift_sources.append(output)
    if len(swift_sources) != 212:
        raise RuntimeError('locked Swift stdlib source enumeration changed')
    swift_object = objects / 'Swift.o'
    swift = [frontend, '-emit-object', '-emit-module-path', resource / 'macosx/Swift.swiftmodule', '-o', swift_object,
             '-target', target, '-enable-objc-interop', '-enable-library-evolution', '-nostdimport', '-parse-stdlib',
             '-swift-version', '5', '-Onone', '-library-level', 'api', '-parse-as-library', '-module-name', 'Swift',
             '-module-cache-path', build / 'module-cache', '-resource-dir', resource,
             '-runtime-compatibility-version', 'none', '-disable-autolinking-runtime-compatibility-dynamic-replacements',
             '-disable-autolinking-runtime-compatibility-concurrency', '-disable-implicit-concurrency-module-import',
             '-disable-implicit-string-processing-module-import', '-require-explicit-availability=ignore',
             '-disable-objc-attr-requires-foundation-module', '-enable-experimental-concise-pound-file', '-enforce-exclusivity=unchecked']
    for feature in ['NoncopyableGenerics2', 'SuppressedAssociatedTypes', 'Macros', 'FreestandingMacros', 'Extern', 'BitwiseCopyable', 'DebugDescriptionMacro']:
        swift += ['-enable-experimental-feature', feature]
    for name in ['SWIFT_STDLIB_ENABLE_UNICODE_DATA', 'SWIFT_STDLIB_ENABLE_VECTOR_TYPES', 'SWIFT_ENABLE_REFLECTION',
                 'SWIFT_STDLIB_HAS_COMMANDLINE', 'SWIFT_STDLIB_HAS_STDIN', 'SWIFT_RUNTIME_OS_VERSIONING']:
        swift += ['-D', name]
    for line in (source / 'utils/availability-macros.def').read_text().splitlines():
        if line.strip() and not line.startswith('#'):
            swift += ['-define-availability', line]
    swift += ['-Xcc', '-nostdinc', '-Xcc', '-DswiftCore_EXPORTS']
    for directory in [include, headers['objc'], root / 'sdk/include', source / 'stdlib/public/SwiftShims', toolchain / 'lib/clang/17/include']:
        swift += ['-Xcc', '-I' + str(directory)]
    swift += ['-plugin-path', toolchain / 'lib/swift/host/plugins']
    # Swift reports the actual imported Clang headers, including system ones.
    # Recompiling an unrelated ObjC implementation still relinks the runtime,
    # while unchanged stdlib and C++ products can be reused by content.
    dependency_file = build / 'swift-stdlib.d'
    swift += ['-emit-dependencies-path', dependency_file, '-track-system-dependencies']
    swift_command = list(map(str, swift + swift_sources))
    swift_cache = build / 'swift-stdlib-compile.json'
    try:
        previous = json.loads(swift_cache.read_text())
    except (OSError, ValueError):
        previous = {}
    swift_identity = [guest_compiler_identity(str(frontend), hashes), swift_command]
    swift_products = [swift_object, resource / 'macosx/Swift.swiftmodule']
    previous_inputs = previous.get('inputs')
    reused_swift = (previous.get('identity') == swift_identity and isinstance(previous_inputs, dict)
                    and previous_inputs and
                    all(value and file_digest(Path(path), hashes) == value for path, value in previous_inputs.items())
                    and previous.get('outputs') == {str(path): file_digest(path, hashes) for path in swift_products}
                    and all(path.is_file() for path in swift_products))
    if reused_swift:
        commands.append({'command': swift_command, 'exit': 0, 'reused': True})
        print('Reused Swift stdlib with unchanged sources and imported declarations.', flush=True)
    else:
        swift_cache.unlink(missing_ok=True)
        dependency_file.unlink(missing_ok=True)
        run(swift_command, 'swift-stdlib')
        dependencies = swift_dependencies(dependency_file)
        if not dependencies:
            raise RuntimeError('Swift stdlib compiler did not report its dependencies')
        dependencies.update(swift_sources)
        dependencies.update(path for path in resource.rglob('*') if path.is_file()
                            and path.suffix in ('.h', '.modulemap', '.yaml'))
        dependencies.add(resource / 'module.modulemap')
        inputs = {str(path): file_digest(path, hashes) for path in sorted(dependencies)}
        if not all(inputs.values()):
            raise RuntimeError('Swift stdlib compiler reported a missing dependency')
        temporary = swift_cache.with_suffix('.tmp')
        temporary.write_text(json.dumps({'identity': swift_identity, 'inputs': inputs,
                                        'outputs': {str(path): file_digest(path, hashes) for path in swift_products}}, indent=2) + '\n')
        temporary.replace(swift_cache)
    outputs.append(swift_object)
    destination = runtime / 'usr/lib/swift/libswiftCore.dylib'
    destination.parent.mkdir(parents=True, exist_ok=True)
    lib = link_runtime / 'usr/lib'
    frameworks = link_runtime / 'System/Library/Frameworks'
    link = [args.linker, '-arch', arch, '-platform_version', 'macos', minimum, SDK_VERSION, '-Z', '--error-limit=0',
            '-no_fixup_chains', '-dylib', '-install_name', '/usr/lib/swift/libswiftCore.dylib', '-current_version', '6.0.3',
            '-compatibility_version', '1.0', '-syslibroot', link_runtime, '-L', headers['host_stub'].parent, '-L', lib, '-L', lib / 'system', '-F', frameworks,
            *outputs, lib / 'libobjc.A.dylib', lib / 'libSystem.B.dylib', lib / 'libc++.1.dylib', lib / 'libc++abi.dylib',
            '-ldispatch', '-lsystem_blocks', '-framework', 'Foundation', '-framework', 'CoreFoundation', '-o', destination]
    run(link, 'strict-link')
    magic, cpu = struct.unpack('<II', destination.read_bytes()[:8])
    if magic != 0xfeedfacf or cpu != {'x86_64': 0x1000007, 'arm64': 0x100000c}[arch]:
        raise RuntimeError('output is not the selected ' + arch + ' Mach-O dylib')
    licenses = build / 'licenses'
    licenses.mkdir(exist_ok=True)
    shutil.copy2(source / 'LICENSE.txt', licenses / 'Swift.txt')
    shutil.copy2(root / 'LICENSE', licenses / 'Mine.txt')
    for name in ['LLVM.txt', 'OpenLibm.md', 'Apple-ObjC.txt', 'Swift-Blocks.txt']:
        shutil.copy2(root / 'third_party/licenses' / name, licenses / name)
    source_inputs = sorted(set([source / relative for relative in recipe['runtime_sources'] + recipe['support_sources']] +
                              [path for path in swift_sources if path.is_relative_to(source)]))
    record = {'schema': 1, 'source_lock': lock, 'source_lock_sha256': sha256(root / 'third_party/swift-runtime.lock.json'),
              'recipe_sha256': sha256(root / 'third_party/recipes/swift-runtime.json'),
              'existing_oss_lock_sha256': sha256(root / 'third_party/sources.lock.json'),
              'openlibm_recipe_sha256': sha256(root / 'third_party/recipes/openlibm.json'), 'host_frontend_sha256': sha256(frontend),
              'compiler_version': version.strip(), 'target': target, 'architecture': arch, 'source_directory': str(source),
              'host_toolchain_directory': str(toolchain), 'c_compiler_identity': compiler_identity,
              'c_compiler_resource_directory': str(runtime_resource), 'objc_interop': True, 'stable_abi': True,
              'offline': True, 'jobs': 1, 'seconds': time.time() - started, 'output': str(destination),
              'swift_compile': {'record': str(swift_cache), 'reused': bool(reused_swift)},
              'reused_objects': sum(item.get('reused', False) for item in commands[:-1]),
              'output_sha256': sha256(destination), 'source_inputs': [{'path': str(path), 'sha256': sha256(path)}for path in source_inputs],
              'link_runtime': str(link_runtime), 'runtime_dependencies': [{'path': str(path), 'sha256': sha256(path)}for path in [lib / 'libobjc.A.dylib', lib / 'libSystem.B.dylib',
                  lib / 'libc++.1.dylib', lib / 'libc++abi.dylib', frameworks / 'Foundation.framework/Versions/C/Foundation',
                  frameworks / 'CoreFoundation.framework/Versions/A/CoreFoundation']], 'commands': str(build / 'commands.json')}
    (build / 'build-record.json').write_text(json.dumps(record, indent=2) + '\n')
    print(json.dumps({'output': str(destination), 'sha256': record['output_sha256'], 'source_built': True, 'objc_interop': True}), flush=True)


if __name__ == '__main__':
    try:
        main()
    except (RuntimeError, subprocess.CalledProcessError) as error:
        raise SystemExit(str(error))
