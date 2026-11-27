#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Clean source build in a mount namespace that cannot see sibling projects.

bwrap is a development verification tool, never a runtime requirement.
Only the selected compiler binaries, Linux host files and copied source exist
inside. Source copies exclude caches, application archives and previous builds.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
from build_frameworks import PROBES as COCOA_PROBES
from guest_versions import SDK_VERSION, X86_DEPLOYMENT_TARGET

ROOT = Path(__file__).resolve().parents[1]
SOURCE_DIRS = ['src', 'sdk', 'cmake', 'tools', 'tests', 'third_party', 'docs']
SOURCE_FILES = ['CMakeLists.txt', 'README.md', 'LICENSE', 'THIRD_PARTY_NOTICES.md', '.clang-format']

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--toolchain', type=Path, default=ROOT / '.cache/llvm-build/bin')
    parser.add_argument('--output', type=Path, default=ROOT / 'artifacts/isolated')
    parser.add_argument('--allow-development-toolchain', action='store_true', help='record non-pinned tooling as development evidence only')
    args = parser.parse_args()
    toolchain = args.toolchain.resolve()
    for name in ('clang', 'ld64.lld', 'llvm-ar'):
        if not (toolchain / name).exists():
            raise SystemExit(f'missing official source-built tool: {toolchain / name}')
    resource_dir = Path(subprocess.check_output(
        [str(toolchain / 'clang'), '-print-resource-dir'], text=True).strip()).resolve()
    if not (resource_dir / 'include/stddef.h').is_file():
        raise SystemExit(f'missing source-built compiler headers: {resource_dir}')
    component = next(item for item in json.loads((ROOT / 'third_party/sources.lock.json').read_text())['components']
                     if item['name'] == 'llvm-libunwind')
    unwind_source = ROOT / '.cache/sources' / component['source_directory']
    if not (unwind_source / 'src/libunwind.cpp').is_file():
        raise SystemExit(f'missing locked libunwind sources: {unwind_source}')
    components = {item['name']: item for item in json.loads((ROOT / 'third_party/sources.lock.json').read_text())['components']}
    cxx_source = ROOT / '.cache/sources' / components['llvm-libcxx-headers']['source_directory']
    abi_source = ROOT / '.cache/sources' / components['llvm-libcxxabi']['source_directory']
    integer_source = ROOT / '.cache/sources' / components['llvm-compiler-rt-integer']['source_directory']
    errors_source = ROOT / '.cache/sources' / components['apple-libc-error-messages']['source_directory']
    common_source = ROOT / '.cache/sources' / components['llvm-libc-common-utilities']['source_directory']
    blocks_source = ROOT / '.cache/sources' / components['swift-blocks-runtime']['source_directory']
    dispatch_source = ROOT / '.cache/sources' / components['swift-libdispatch']['source_directory']
    tramp_source = ROOT / '.cache/sources' / components['apple-objc-trampolines']['source_directory']
    objc_source = ROOT / '.cache/sources' / components['apple-objc4']['source_directory']
    dyld_objc_source = ROOT / '.cache/sources' / components['apple-dyld-objc-header']['source_directory']
    xar_source = ROOT / '.cache/sources' / components['xar']['source_directory']
    zlib_source = ROOT / '.cache/sources' / components['zlib']['source_directory']
    bz_source = ROOT / '.cache/sources' / components['bzip2']['source_directory']
    math_source = ROOT / '.cache/sources' / components['openlibm']['source_directory']
    icu_source = ROOT / '.cache/sources' / components['apple-icu']['source_directory']
    freetype_source = ROOT / '.cache/sources' / components['freetype']['source_directory']
    harfbuzz_source = ROOT / '.cache/sources' / components['harfbuzz']['source_directory']
    curl_source = ROOT / '.cache/sources' / components['curl']['source_directory']
    mbedtls_source = ROOT / '.cache/sources' / components['mbedtls']['source_directory']
    poppler_source = ROOT / '.cache/sources' / components['poppler']['source_directory']
    if not (cxx_source / 'include/__config').is_file() or not (abi_source / 'src/cxa_exception.cpp').is_file():
        raise SystemExit('missing locked libc++ headers or libc++abi source')
    args.output.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='mine-clean-', dir=ROOT / 'work') as temporary:
        temporary = Path(temporary)
        source = temporary / 'source'
        build = temporary / 'build'
        source.mkdir()
        build.mkdir()
        # The real Linux NSS service reads an explicit deterministic database.
        # This fixture is a host-service test input, never part of the runtime.
        accounts = build / 'account-fixtures'
        accounts.mkdir()
        # Limit display and font-panel probes to regular and bold system faces. Cold discovery
        # of every desktop font can otherwise consume its entire input deadline.
        face = Path(subprocess.check_output(['fc-match', '-f', '%{file}', 'sans-serif'], text=True))
        font_dir = build / 'test-fonts'
        font_dir.mkdir()
        shutil.copyfile(face, font_dir / face.name)
        bold_face = Path(subprocess.check_output(['fc-match', '-f', '%{file}', 'sans-serif:style=Bold'], text=True))
        if bold_face != face:
            shutil.copyfile(bold_face, font_dir / bold_face.name)
        (build / 'test-fonts.conf').write_text('<fontconfig><dir>/build/test-fonts</dir>'
            '<cachedir>/build/font-cache</cachedir></fontconfig>\n')
        user = f'mine:x:{os.getuid()}:{os.getgid()}:Mine test:/home/mine:/bin/sh\n'
        (accounts / 'passwd').write_text(user + ('root:x:0:0:Root:/root:/bin/sh\n' if os.getuid() else ''))
        (accounts / 'nsswitch.conf').write_text('passwd: files\n')
        for name in SOURCE_FILES:
            shutil.copy2(ROOT / name, source / name)
        for name in SOURCE_DIRS:
            if (ROOT / name).is_dir():
                shutil.copytree(ROOT / name, source / name, symlinks=True, ignore=shutil.ignore_patterns('__pycache__'))
        source_manifest = []
        for path in source.rglob('*'):
            if path.is_symlink():
                raise ValueError(f'isolated source must not contain external symlinks: {path}')
            if path.is_file():
                source_manifest.append({'path': str(path.relative_to(source)), 'sha256': hashlib.sha256(path.read_bytes()).hexdigest()})
        base = ['bwrap', '--die-with-parent', '--unshare-net', '--clearenv', '--setenv', 'PATH', '/usr/bin:/bin',
                '--setenv', 'FONTCONFIG_FILE', '/build/test-fonts.conf',
                '--ro-bind', '/usr', '/usr', '--proc', '/proc', '--dev', '/dev', '--tmpfs', '/tmp',
                '--ro-bind', str(source), '/source', '--bind', str(build), '/build',
                '--ro-bind', str(toolchain), '/toolchain',
                '--ro-bind', str(resource_dir), '/toolchain-resource',
                '--ro-bind', str(unwind_source), '/upstream-libunwind',
                '--ro-bind', str(cxx_source), '/upstream-libcxx',
                '--ro-bind', str(abi_source), '/upstream-libcxxabi',
                '--ro-bind', str(integer_source), '/upstream-compiler-rt',
                '--ro-bind', str(errors_source), '/upstream-apple-libc',
                '--ro-bind', str(common_source), '/upstream-libc-common',
                '--ro-bind', str(blocks_source), '/upstream-blocks',
                '--ro-bind', str(dispatch_source), '/upstream-dispatch',
                '--ro-bind', str(tramp_source), '/upstream-objc-trampolines',
                '--ro-bind', str(objc_source), '/upstream-objc4',
                '--ro-bind', str(dyld_objc_source), '/upstream-dyld-objc',
                '--ro-bind', str(xar_source), '/upstream-xar',
                '--ro-bind', str(zlib_source), '/upstream-zlib',
                '--ro-bind', str(bz_source), '/upstream-bzip2',
                '--ro-bind', str(math_source), '/upstream-openlibm',
                '--ro-bind', str(icu_source), '/upstream-icu',
                '--ro-bind', str(freetype_source), '/upstream-freetype',
                '--ro-bind', str(harfbuzz_source), '/upstream-harfbuzz',
                '--ro-bind', str(curl_source), '/upstream-curl', '--ro-bind', str(mbedtls_source), '/upstream-mbedtls', '--ro-bind', str(poppler_source), '/upstream-poppler', '--chdir', '/build']
        base += ['--ro-bind', str(accounts / 'passwd'), '/etc/passwd',
                 '--ro-bind', str(accounts / 'nsswitch.conf'), '/etc/nsswitch.conf']
        for path in ('/bin', '/lib', '/lib64'):
            if Path(path).is_symlink():
                base += ['--symlink', os.readlink(path), path]
            elif Path(path).exists():
                base += ['--ro-bind', path, path]
        if Path('/etc/ld.so.cache').exists():
            base += ['--ro-bind', '/etc/ld.so.cache', '/etc/ld.so.cache']
        commands = [
            ['cmake', '-S', '/source', '-B', '/build', '-G', 'Ninja', '-DCMAKE_BUILD_TYPE=Release', '-DCMAKE_EXPORT_COMPILE_COMMANDS=ON',
             '-DMINE_GUEST_CLANG=/toolchain/clang', '-DMINE_GUEST_LD=/toolchain/ld64.lld',
             '-DMINE_GUEST_AR=/toolchain/llvm-ar',
             '-DMINE_GUEST_RESOURCE_DIR=/toolchain-resource',
             '-DMINE_LIBUNWIND_SOURCE=/upstream-libunwind',
             '-DMINE_LIBCXX_SOURCE=/upstream-libcxx', '-DMINE_LIBCXXABI_SOURCE=/upstream-libcxxabi',
             '-DMINE_COMPILER_RT_SOURCE=/upstream-compiler-rt', '-DMINE_APPLE_LIBC_SOURCE=/upstream-apple-libc',
             '-DMINE_LIBC_COMMON_SOURCE=/upstream-libc-common', '-DMINE_BLOCKS_SOURCE=/upstream-blocks',
             '-DMINE_DISPATCH_SOURCE=/upstream-dispatch',
             '-DMINE_OBJC_TRAMPOLINES_SOURCE=/upstream-objc-trampolines',
             '-DMINE_OBJC_SOURCE=/upstream-objc4', '-DMINE_DYLD_OBJC_SOURCE=/upstream-dyld-objc',
             '-DMINE_XAR_SOURCE=/upstream-xar', '-DMINE_ZLIB_SOURCE=/upstream-zlib', '-DMINE_BZIP2_SOURCE=/upstream-bzip2', '-DMINE_MATH_SOURCE=/upstream-openlibm', '-DMINE_ICU_SOURCE=/upstream-icu',
             '-DMINE_FREETYPE_SOURCE=/upstream-freetype', '-DMINE_HARFBUZZ_SOURCE=/upstream-harfbuzz',
             '-DMINE_CURL_SOURCE=/upstream-curl', '-DMINE_MBEDTLS_SOURCE=/upstream-mbedtls', '-DMINE_POPPLER_SOURCE=/upstream-poppler'],
            ['cmake', '--build', '/build', '-j', '3'],
            ['ctest', '--test-dir', '/build', '--output-on-failure'],
            ['cmake', '--install', '/build', '--prefix', '/build/install'],
            ['/build/install/bin/mine', 'run', '/build/probes/hello', 'argument'],
            ['/build/install/bin/mine', 'run', '/build/probes/exceptions_dwarf'],
            ['/toolchain/clang', '-target', 'x86_64-apple-macos' + X86_DEPLOYMENT_TARGET, '-nostdinc', '-nostdinc++',
             '-I', '/build/install/share/mine/sdk/include/c++/v1',
             '-I', '/build/install/share/mine/sdk/include', '-isystem', '/toolchain-resource/include',
             '-std=c++23', '-ffreestanding', '-fno-builtin', '-fno-stack-protector',
             '-funwind-tables', '-O1', '-c', '/source/tests/loader/guest/cxx_library.cpp',
             '-o', '/build/installed-sdk.o'],
            ['/toolchain/ld64.lld', '-arch', 'x86_64', '-platform_version', 'macos', X86_DEPLOYMENT_TARGET, SDK_VERSION,
             '-Z', '-no_fixup_chains', '-e', '_main', '-L', '/build/install/share/mine/sdk/lib',
             '-L', '/build/install/lib/mine/runtime/usr/lib/system', '/build/installed-sdk.o',
             '-L', '/build/install/lib/mine/runtime/usr/lib',
             '/build/install/lib/mine/runtime/usr/lib/libc++.1.dylib',
             '/build/install/lib/mine/runtime/usr/lib/libSystem.B.dylib', '-o', '/build/installed-sdk'],
            ['/build/install/bin/mine', 'run', '/build/installed-sdk'],
            ['/toolchain/clang', '-target', 'x86_64-apple-macos' + X86_DEPLOYMENT_TARGET, '-nostdinc',
             '-I', '/build/install/share/mine/sdk/include', '-isystem', '/toolchain-resource/include',
             '-ffreestanding', '-fno-builtin', '-fno-stack-protector', '-O1',
             '-c', '/source/tests/loader/guest/blocks.c', '-o', '/build/installed-blocks.o'],
            ['/toolchain/ld64.lld', '-arch', 'x86_64', '-platform_version', 'macos', X86_DEPLOYMENT_TARGET, SDK_VERSION,
             '-Z', '-no_fixup_chains', '-e', '_main', '-L', '/build/install/share/mine/sdk/lib',
             '-L', '/build/install/lib/mine/runtime/usr/lib/system', '/build/installed-blocks.o',
             '/build/install/lib/mine/runtime/usr/lib/libSystem.B.dylib', '-o', '/build/installed-blocks'],
            ['/build/install/bin/mine', 'run', '/build/installed-blocks'],
            ['/toolchain/clang', '-target', 'x86_64-apple-macos' + X86_DEPLOYMENT_TARGET, '-nostdinc',
             '-I', '/build/install/share/mine/sdk/include', '-isystem', '/toolchain-resource/include',
             '-ffreestanding', '-fno-builtin', '-fno-stack-protector', '-funwind-tables', '-O1',
             '-c', '/source/tests/loader/guest/diagnostics_install.c', '-o', '/build/installed-diagnostics.o'],
            ['/toolchain/ld64.lld', '-arch', 'x86_64', '-platform_version', 'macos', X86_DEPLOYMENT_TARGET, SDK_VERSION,
             '-Z', '-no_fixup_chains', '-e', '_main', '-L', '/build/install/share/mine/sdk/lib',
             '-L', '/build/install/lib/mine/runtime/usr/lib/system', '/build/installed-diagnostics.o',
             '-lCrashReporterClient', '/build/install/lib/mine/runtime/usr/lib/libSystem.B.dylib',
             '-o', '/build/installed-diagnostics'],
            ['/build/install/bin/mine', 'run', '/build/installed-diagnostics'],
            ['/toolchain/clang', '-target', 'x86_64-apple-macos' + X86_DEPLOYMENT_TARGET, '-nostdinc',
             '-I', '/build/install/share/mine/sdk/include', '-isystem', '/toolchain-resource/include',
             '-ffreestanding', '-fno-builtin', '-fno-stack-protector', '-fblocks', '-O1',
             '-c', '/source/tests/loader/guest/dispatch.c', '-o', '/build/installed-dispatch.o'],
            ['/toolchain/ld64.lld', '-arch', 'x86_64', '-platform_version', 'macos', X86_DEPLOYMENT_TARGET, SDK_VERSION,
             '-Z', '-no_fixup_chains', '-e', '_main', '-L', '/build/install/share/mine/sdk/lib',
             '-L', '/build/install/lib/mine/runtime/usr/lib/system',
             '-L', '/build/install/lib/mine/runtime/usr/lib', '/build/installed-dispatch.o',
             '/build/install/lib/mine/runtime/usr/lib/libSystem.B.dylib', '-o', '/build/installed-dispatch'],
            ['/build/install/bin/mine', 'run', '/build/installed-dispatch', 'queues'],
            ['/build/install/bin/mine', 'run', '/build/installed-dispatch', 'events'],
            ['/build/install/bin/mine', 'run', '/build/installed-dispatch', 'data-io'],
            ['/build/install/bin/mine', 'run', '/build/installed-dispatch', 'main'],
            ['/toolchain/clang', '-target', 'x86_64-apple-macos' + X86_DEPLOYMENT_TARGET, '-nostdinc',
             '-I', '/build/install/share/mine/sdk/include', '-isystem', '/toolchain-resource/include',
             '-ffreestanding', '-fno-builtin', '-fno-stack-protector', '-fobjc-arc',
             '-fobjc-exceptions', '-fexceptions', '-funwind-tables', '-O1',
             '-c', '/source/tests/loader/guest/objc_arc.m', '-o', '/build/installed-objc.o'],
            ['/toolchain/ld64.lld', '-arch', 'x86_64', '-platform_version', 'macos', X86_DEPLOYMENT_TARGET, SDK_VERSION,
             '-Z', '-no_fixup_chains', '-e', '_main', '-L', '/build/install/share/mine/sdk/lib',
             '-L', '/build/install/lib/mine/runtime/usr/lib/system',
             '-L', '/build/install/lib/mine/runtime/usr/lib', '/build/installed-objc.o',
             '/build/install/lib/mine/runtime/usr/lib/libobjc.A.dylib',
             '/build/install/lib/mine/runtime/usr/lib/libSystem.B.dylib', '-o', '/build/installed-objc'],
            ['/build/install/bin/mine', 'run', '/build/installed-objc'],
        ]
        commands.append(['/toolchain/clang', '-target', 'x86_64-apple-macos' + X86_DEPLOYMENT_TARGET, '-nostdinc',
                         '-I', '/build/install/share/mine/sdk/include', '-isystem', '/toolchain-resource/include',
                         '-ffreestanding', '-fno-builtin', '-fno-stack-protector', '-fno-objc-arc',
                         '-c', '/source/tests/loader/guest/dispatch_objc_pool.m',
                         '-o', '/build/installed-dispatch-pool.o'])
        objc_probes = {'objc_blocks_arc': '-fobjc-arc', 'objc_block_imp': '-fno-objc-arc',
                       'dispatch_objc_arc': '-fobjc-arc', 'dispatch_objc_mrc': '-fno-objc-arc'}
        objc_probes.update({name: ownership for name, (_, ownership) in COCOA_PROBES.items()})
        for name, ownership in objc_probes.items():
            framework_args = []
            if name in COCOA_PROBES:
                framework = COCOA_PROBES[name][0]
                framework_args = ['-syslibroot', '/build/install/lib/mine/runtime',
                                  '-F', '/build/install/lib/mine/runtime/System/Library/Frameworks',
                                  '-framework', framework]
                if name == 'iokit_registry':
                    framework_args += ['-framework', 'CoreFoundation']
                if name == 'display_link':
                    framework_args += ['-framework', 'CoreGraphics']
                if framework == 'WebKit' or name == 'layer_tree':
                    framework_args += ['-framework', 'AppKit']
                if framework in ('AppKit', 'WebKit') or name in ('cf_nsrunloop', 'capture_devices', 'iokit_matching', 'iokit_registry', 'layer_tree', 'script_target', 'display_link', 'calendar_allocator', 'sparkle_support'):
                    framework_args += ['-framework', 'Foundation']
            commands += [
                ['/toolchain/clang', '-target', 'x86_64-apple-macos' + X86_DEPLOYMENT_TARGET, '-nostdinc',
                 '-I', '/build/install/share/mine/sdk/include', '-isystem', '/toolchain-resource/include',
                 '-ffreestanding', '-fno-builtin', '-fno-stack-protector', '-fblocks', ownership,
                 '-fobjc-exceptions', '-fobjc-weak', '-fexceptions', '-funwind-tables', '-O1',
                 '-c', '/source/tests/loader/guest/' + name + '.m', '-o', '/build/installed-' + name + '.o'],
                ['/toolchain/ld64.lld', '-arch', 'x86_64', '-platform_version', 'macos', X86_DEPLOYMENT_TARGET, SDK_VERSION,
                 '-Z', '-no_fixup_chains', '-e', '_main', '-L', '/build/install/share/mine/sdk/lib',
                 '-L', '/build/install/lib/mine/runtime/usr/lib/system',
                 '-L', '/build/install/lib/mine/runtime/usr/lib', '/build/installed-' + name + '.o',
                 *(['/build/installed-dispatch-pool.o'] if name == 'dispatch_objc_arc' else []),
                 *framework_args,
                 '/build/install/lib/mine/runtime/usr/lib/libobjc.A.dylib',
                 '/build/install/lib/mine/runtime/usr/lib/libSystem.B.dylib', '-o', '/build/installed-' + name],
                (['python3', '/source/tests/loader/wayland_fixture.py', '/build/bin/mine-wayland-fixture']
                 if name == 'appkit_wayland' else ['python3','/source/tests/loader/wayland_fixture.py','/build/bin/mine-dialog-fixture']
                 if name == 'appkit_dialogs' else ['python3','/source/tests/loader/network_fixture.py'] if name in ('foundation_network','legacy_download') else []) +
                ['/build/install/bin/mine', 'run', '/build/installed-' + name],
            ]
        for name in ('iconv_runtime', 'math_runtime', 'timezone_runtime', 'icu_unicode', 'icu_format', 'icu_threads',
                     'cf_system_support', 'accounts_runtime'):
            commands += [
                ['/toolchain/clang', '-target', 'x86_64-apple-macos' + X86_DEPLOYMENT_TARGET, '-nostdinc',
                 '-I', '/build/install/share/mine/sdk/include', '-isystem', '/toolchain-resource/include',
                 '-ffreestanding', '-fno-builtin', '-fno-stack-protector', '-O1',
                 '-c', '/source/tests/loader/guest/' + name + '.c', '-o', '/build/installed-' + name + '.o'],
                ['/toolchain/ld64.lld', '-arch', 'x86_64', '-platform_version', 'macos', X86_DEPLOYMENT_TARGET, SDK_VERSION,
                 '-Z', '-no_fixup_chains', '-e', '_main', '-L', '/build/install/share/mine/sdk/lib',
                 '-L', '/build/install/lib/mine/runtime/usr/lib/system',
                 '-L', '/build/install/lib/mine/runtime/usr/lib', '/build/installed-' + name + '.o',
                 *(['/build/install/lib/mine/runtime/usr/lib/libicucore.A.dylib'] if name.startswith('icu_') else []),
                 *(['/build/install/lib/mine/runtime/usr/lib/libiconv.2.dylib'] if name == 'iconv_runtime' else []),
                 '/build/install/lib/mine/runtime/usr/lib/libSystem.B.dylib', '-o', '/build/installed-' + name],
                ['env', 'ICU_DATA=/mine-no-external-icu-data', 'TZ=UTC0',
                 '/build/install/bin/mine', 'run', '/build/installed-' + name],
            ]
        for kind, flags in (('compact', []), ('dwarf', ['-DMINE_FORCE_DWARF'])):
            compiler = ['/toolchain/clang', '-target', 'x86_64-apple-macos' + X86_DEPLOYMENT_TARGET, '-nostdinc',
                '-I', '/build/install/share/mine/sdk/include', '-isystem', '/toolchain-resource/include',
                '-ffreestanding', '-fno-builtin', '-fno-stack-protector', '-fexceptions',
                '-funwind-tables', '-fno-omit-frame-pointer', '-fno-optimize-sibling-calls',
                '-D_LIBUNWIND_IS_NATIVE_ONLY', '-O1']
            linker = ['/toolchain/ld64.lld', '-arch', 'x86_64', '-platform_version', 'macos', X86_DEPLOYMENT_TARGET, SDK_VERSION,
                '-Z', '-no_fixup_chains', '-L', '/build/install/share/mine/sdk/lib',
                '-L', '/build/install/lib/mine/runtime/usr/lib/system',
                '-L', '/build/install/lib/mine/runtime/usr/lib']
            fixture = '/build/libinstalled-c-cleanup-' + kind + '.dylib'
            output = '/build/installed-c-cleanup-' + kind
            commands += [
                compiler + ['-c', '/source/tests/loader/guest/c_cleanup_fixture.c',
                    '-o', '/build/installed-c-cleanup-fixture.o'],
                linker + ['-dylib', '-install_name', '@loader_path/' + Path(fixture).name,
                    '/build/installed-c-cleanup-fixture.o',
                    '/build/install/lib/mine/runtime/usr/lib/libSystem.B.dylib', '-o', fixture],
                compiler + flags + ['-nostdinc++', '-std=c++23', '-c', '/source/tests/loader/guest/c_cleanup.cpp',
                    '-o', '/build/installed-c-cleanup.o'],
                linker + ['-e', '_main', '/build/installed-c-cleanup.o', fixture,
                    '/build/install/lib/mine/runtime/usr/lib/libc++abi.dylib',
                    '/build/install/lib/mine/runtime/usr/lib/libSystem.B.dylib', '-o', output],
                ['/build/install/bin/mine', 'run', output],
            ]
        with (args.output / 'build.log').open('w') as log:
            for cmd in commands:
                subprocess.run(base + cmd, stdout=log, stderr=subprocess.STDOUT, check=True)
        manifest = json.loads((build / 'build-manifest.json').read_text())
        pinned = all('20.1.8' in manifest[key] for key in ('clang_version', 'linker_version', 'archiver_version'))
        record = manifest['toolchain_source_record']
        expected = components['llvm-toolchain']
        pinned = pinned and bool(record) and record['component'] == expected
        pinned = pinned and record['recipe_sha256'] == hashlib.sha256((ROOT / expected['recipe']).read_bytes()).hexdigest()
        pinned = pinned and {item['path'].removeprefix('bin/'): item['sha256'] for item in record['outputs']} == {
            item['name']: item['sha256'] for item in manifest['tool_binaries']}
        if not pinned and not args.allow_development_toolchain:
            raise RuntimeError('isolated checks passed, but the toolchain is not pinned LLVM 20.1.8')
        executable = build / 'bin/mine'
        manifest['host_executable'] = {'sha256': hashlib.sha256(executable.read_bytes()).hexdigest(),
            'dependencies': subprocess.check_output(['ldd', str(executable)], text=True)}
        manifest['host_text_sources'] = []
        for name, tree in (('freetype', freetype_source), ('harfbuzz', harfbuzz_source)):
            component = components[name]
            manifest['host_text_sources'].append({'component': component,
                'recipe_sha256': hashlib.sha256((ROOT / component['recipe']).read_bytes()).hexdigest(),
                'files': [{'path': str(p.relative_to(tree)), 'sha256': hashlib.sha256(p.read_bytes()).hexdigest()}
                          for p in sorted(tree.rglob('*')) if p.is_file()]})
        manifest['host_http_sources'] = [{'component':components[name],
            'recipe_sha256':hashlib.sha256((ROOT/components[name]['recipe']).read_bytes()).hexdigest(),
            'files':[{'path':str(p.relative_to(tree)),'sha256':hashlib.sha256(p.read_bytes()).hexdigest()} for p in sorted(tree.rglob('*')) if p.is_file()]}
            for name,tree in (('curl',curl_source),('mbedtls',mbedtls_source))]
        packages = ('wayland-client', 'wayland-cursor', 'wayland-server', 'wayland-protocols', 'xkbcommon', 'fontconfig')
        protocol_dir = subprocess.check_output(['pkg-config', '--variable=pkgdatadir', 'wayland-protocols'], text=True).strip()
        manifest['linux_desktop'] = {'versions': {name: subprocess.check_output(
            ['pkg-config', '--modversion', name], text=True).strip() for name in packages},
            'xdg_shell_xml_sha256': hashlib.sha256((Path(protocol_dir) / 'stable/xdg-shell/xdg-shell.xml').read_bytes()).hexdigest(),
            'test_fontconfig': (build / 'test-fonts.conf').read_text(),
            'test_bold_font': {'name': bold_face.name, 'sha256': hashlib.sha256((font_dir / bold_face.name).read_bytes()).hexdigest()},
            'test_font': {'name': face.name, 'sha256': hashlib.sha256((font_dir / face.name).read_bytes()).hexdigest()}}
        manifest['installed_files'] = [{'path': str(p.relative_to(build / 'install')),
            'sha256': hashlib.sha256(p.read_bytes()).hexdigest()}
            for p in sorted((build / 'install').rglob('*')) if p.is_file()]
        (build / 'build-manifest.json').write_text(json.dumps(manifest, indent=2) + '\n')
        for file in ('test-results.json', 'build-manifest.json', 'compile_commands.json'):
            shutil.copy2(build / file, args.output / file)
        (args.output / 'evidence.json').write_text(json.dumps({'schema': 1, 'passed': True,
            'source_files': sorted(source_manifest, key=lambda x: x['path']), 'commands': commands,
            'visible_mounts': ['/usr', '/bin', '/lib', '/lib64', '/proc', '/dev', '/tmp', '/source', '/build',
                '/toolchain', '/toolchain-resource', '/upstream-libunwind', '/upstream-libcxx', '/upstream-libcxxabi',
                '/upstream-compiler-rt', '/upstream-apple-libc', '/upstream-libc-common', '/upstream-blocks',
                '/upstream-objc-trampolines', '/upstream-dispatch', '/upstream-objc4',
                '/upstream-dyld-objc', '/upstream-xar', '/upstream-zlib', '/upstream-bzip2', '/upstream-openlibm', '/upstream-icu', '/upstream-freetype',
                '/upstream-harfbuzz', '/upstream-curl', '/upstream-mbedtls', '/upstream-poppler', '/etc/ld.so.cache',
                '/etc/passwd', '/etc/nsswitch.conf'],
            'host_account_fixtures': [{'path': '/etc/' + p.name, 'contents': p.read_text(),
                'sha256': hashlib.sha256(p.read_bytes()).hexdigest()} for p in sorted(accounts.iterdir())],
            'network': False, 'old_projects_visible': False, 'macos_system_libraries_visible': False,
            'pinned_official_toolchain': pinned,
            'runtime_container_required': False}, indent=2) + '\n')
    print(f'isolated clean build and execution passed: {args.output}')

if __name__ == '__main__':
    main()
