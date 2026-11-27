#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Compile and execute Swift/NSString bridge semantics using source-built Swift."""
import argparse, hashlib, json, os, subprocess
from pathlib import Path

from guest_versions import SDK_VERSION, X86_DEPLOYMENT_TARGET


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    for name in ['mine','root','guest-build','swift-build','runtime','build','clang','linker','resource-dir']:
        parser.add_argument('--'+name,type=Path,required=True)
    parser.add_argument('--swift-resource',type=Path)
    args=parser.parse_args()
    record=json.loads((args.swift_build/'build-record.json').read_text())
    frontend=args.swift_build/'host/swift-6.0.3-RELEASE-ubuntu22.04/usr/bin/swift-frontend'
    core=args.runtime/'usr/lib/swift/libswiftCore.dylib'
    if sha(frontend)!=record['host_frontend_sha256'] or sha(core)!=record['output_sha256']:
        raise SystemExit('Swift compiler/runtime differs from the source build record')
    sdk=args.root/'sdk/include';fixture=args.root/'tests/abi/swift-runtime'
    resource=args.swift_resource or args.swift_build/'resource'
    args.build.mkdir(parents=True,exist_ok=True);rows=[]
    def run(command,environment=None):
        command=list(map(str,command))
        p=subprocess.run(command,capture_output=True,text=True,env=environment,timeout=35)
        row={'command':command,'exit':p.returncode,'stdout':p.stdout,'stderr':p.stderr};rows.append(row)
        (args.build/'checks.json').write_text(json.dumps(rows,indent=2,ensure_ascii=False)+'\n')
        if p.returncode:raise SystemExit(p.stderr+p.stdout)
        return row
    run([frontend,'-emit-object','-o',args.build/'StringBridgeSwift.o','-target',record['target'],'-enable-objc-interop','-parse-as-library','-module-name','MineStringBridge','-O','-resource-dir',resource,'-I',resource/'macosx','-runtime-compatibility-version','none','-disable-autolinking-runtime-compatibility-dynamic-replacements','-disable-autolinking-runtime-compatibility-concurrency','-disable-implicit-concurrency-module-import','-disable-implicit-string-processing-module-import','-Xcc','-nostdinc','-Xcc','-I'+str(sdk),fixture/'StringBridge.swift'])
    run([args.clang,'-target',record['target'],'-nostdinc','-I',args.swift_build/'include','-I',sdk,'-I',args.guest_build/'objc-headers','-isystem',args.resource_dir/'include','-fno-stack-protector','-fobjc-exceptions','-fexceptions','-O1','-c',fixture/'StringBridge.m','-o',args.build/'StringBridgeObjC.o'])
    lib=args.runtime/'usr/lib';exe=args.build/'StringBridge'
    run([args.linker,'-Z','-syslibroot',args.runtime,'-arch','x86_64','-platform_version','macos',X86_DEPLOYMENT_TARGET,SDK_VERSION,'-no_fixup_chains','-L',args.guest_build/'guest-objects','-L',lib,'-L',lib/'system','-F',args.runtime/'System/Library/Frameworks',args.build/'StringBridgeSwift.o',args.build/'StringBridgeObjC.o',core,lib/'libSystem.B.dylib',lib/'libobjc.A.dylib','-framework','Foundation','-framework','CoreFoundation','-o',exe])
    cases=[]
    for backend in ['ptrace','sud']:
        for target in ['10.13','10.14']:
            for text in ['MineASCII','命令行 🌏 e\u0301']:
                row=run([args.mine,'run','--runtime',args.runtime,'--guest-target',target,exe,text],os.environ|{'MINE_SYSCALL_BACKEND':backend})
                if row['stderr'] or row['stdout']!='Swift/NSString bridge passed: 10\nNSString byte conversion boundaries passed\n':
                    raise SystemExit('String bridge output mismatch')
                row.update({'backend':backend,'target':target,'input_sha256':sha(exe)});cases.append(row)
    (args.build/'execution.json').write_text(json.dumps({'cases':cases,'passed':len(cases),'runner_sha256':sha(args.mine),'source_sha256':{p.name:sha(p)for p in [fixture/'StringBridge.swift',fixture/'StringBridge.m']},'swift_core_sha256':sha(core)},indent=2,ensure_ascii=False)+'\n')
    print(json.dumps({'passed':len(cases),'input_sha256':sha(exe)}))


if __name__=='__main__':main()
