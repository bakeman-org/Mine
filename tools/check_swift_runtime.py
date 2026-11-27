#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Compile and execute the source-built Darwin Swift core fixtures."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
import time

from guest_versions import SDK_VERSION, X86_DEPLOYMENT_TARGET


def sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ['mine', 'root', 'guest-build', 'swift-build', 'runtime', 'build', 'clang', 'linker', 'resource-dir']:
        parser.add_argument('--' + name, type=Path, required=True)
    parser.add_argument('--swift-resource', type=Path, help='override with installed share/mine/swift resources')
    parser.add_argument('--targets', nargs='+', choices=['10.13', '10.14', '15.6'], default=['10.13', '10.14'])
    args = parser.parse_args()
    args.build.mkdir(parents=True, exist_ok=True)
    record = json.loads((args.swift_build / 'build-record.json').read_text())
    host = args.swift_build / 'host/swift-6.0.3-RELEASE-ubuntu22.04/usr'
    frontend = host / 'bin/swift-frontend'
    if sha256(frontend) != record['host_frontend_sha256']:
        raise SystemExit('host frontend changed since source build')
    resource = args.swift_resource or args.swift_build / 'resource'
    sdk = args.root / 'sdk/include'
    fixture = args.root / 'tests/abi/swift-runtime'
    rows = []

    def run(command, phase, environment=None):
        command = list(map(str, command))
        started = time.time()
        process = subprocess.run(command, capture_output=True, text=True, env=environment, timeout=40)
        rows.append({'phase': phase, 'command': command, 'exit': process.returncode, 'stdout': process.stdout,
                     'stderr': process.stderr, 'seconds': time.time() - started})
        (args.build / 'checks.json').write_text(json.dumps(rows, indent=2, ensure_ascii=False) + '\n')
        if process.returncode:
            raise SystemExit(phase + ' failed: ' + process.stderr + process.stdout)
        return rows[-1]

    run([frontend, '-emit-object', '-o', args.build / 'Core.o', '-target', record['target'], '-enable-objc-interop',
         '-module-name', 'Core', '-O', '-resource-dir', resource, '-I', resource / 'macosx',
         '-runtime-compatibility-version', 'none', '-disable-autolinking-runtime-compatibility-dynamic-replacements',
         '-disable-autolinking-runtime-compatibility-concurrency', '-disable-implicit-concurrency-module-import',
         '-disable-implicit-string-processing-module-import', '-Xcc', '-nostdinc', '-Xcc', '-I' + str(sdk),
         '-Xcc', '-I' + str(host / 'lib/clang/17/include'), fixture / 'Core.swift'], 'compile-Core')
    c = [args.clang, '-target', record['target'], '-nostdinc', '-I', args.swift_build / 'include', '-I', sdk,
         '-I', args.guest_build / 'objc-headers', '-isystem', args.resource_dir / 'include', '-fno-stack-protector', '-O1']
    for name in ['ObjCBridge.m', 'Platform.c']:
        run(c + ['-c', fixture / name, '-o', args.build / (Path(name).stem + '.o')], 'compile-' + name)
    lib = args.runtime / 'usr/lib'
    framework = args.runtime / 'System/Library/Frameworks'
    linker = [args.linker, '-Z', '-syslibroot', args.runtime, '-arch', 'x86_64', '-platform_version', 'macos', X86_DEPLOYMENT_TARGET, SDK_VERSION, '-no_fixup_chains',
              '-L', args.guest_build / 'guest-objects', '-L', lib, '-L', lib / 'system', '-F', framework]
    libs = [lib / 'swift/libswiftCore.dylib', lib / 'libSystem.B.dylib', lib / 'libobjc.A.dylib']
    run(linker + [args.build / 'Core.o', args.build / 'ObjCBridge.o', *libs, '-o', args.build / 'Core'], 'link-Core')
    run(linker + [args.build / 'Platform.o', *libs, '-framework', 'CoreFoundation', '-o', args.build / 'Platform'], 'link-Platform')
    cases = []
    for backend in ['ptrace', 'sud']:
        for target in args.targets:
            for name in ['Core', 'Platform']:
                environment = os.environ.copy()
                environment['MINE_SYSCALL_BACKEND'] = backend
                command = [args.mine, 'run', '--runtime', args.runtime, '--guest-target', target, args.build / name]
                if name == 'Core':
                    command += ['42']
                result = run(command, name + '-' + backend + '-' + target, environment)
                expected = ('Mine source Swift runtime: Mine Swift 兼容 runtime 10 42 43\n' if name == 'Core' else
                            'Swift platform profile ' + target + '.0; constant image classification passed\n')
                if result['stderr'] or result['stdout'] != expected:
                    raise SystemExit('unexpected fixture output: ' + result['phase'])
                result.update({'program': name, 'backend': backend, 'target': target,
                               'input_sha256': sha256(args.build / name), 'source_sha256': sha256(fixture / (name + ('.swift' if name == 'Core' else '.c'))),
                               'swift_core_sha256': sha256(lib / 'swift/libswiftCore.dylib')})
                cases.append(result)
    output = {'cases': cases, 'passed': len(cases), 'runner_sha256': sha256(args.mine), 'source_build_record': str(args.swift_build / 'build-record.json')}
    (args.build / 'execution.json').write_text(json.dumps(output, indent=2, ensure_ascii=False) + '\n')
    print(json.dumps({'passed': len(cases), 'swift_core_sha256': sha256(lib / 'swift/libswiftCore.dylib')}))


if __name__ == '__main__':
    main()
