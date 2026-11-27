#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Build locked real Combine dataflow; original Apple binary ABI is not certified."""
import argparse
import hashlib
import json
import shutil
import subprocess
import tarfile
from pathlib import Path
from build_swift_runtime import swift_source_paths, swift_target_info, swift_guest_paths
from guest_versions import SDK_VERSION

def digest(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ['root','build','guest-build','swift-build','runtime','clang','linker','resource-dir','libcxx-source','libcxxabi-source','archive']:
        parser.add_argument('--'+name,type=Path,required=True)
    parser.add_argument('--module-name',choices=['Combine','OpenCombine'],default='Combine')
    args=parser.parse_args()
    root,build,guest,swift,runtime=(getattr(args,key).resolve()for key in ['root','build','guest_build','swift_build','runtime'])
    build.mkdir(parents=True,exist_ok=True)
    lock_path=root/'third_party/opencombine.lock.json';lock=json.loads(lock_path.read_text())
    if digest(args.archive)!=lock['archive_sha256']:
        raise RuntimeError('OpenCombine archive differs from source lock')
    for item in lock['licenses']:
        if digest(root/item['path'])!=item['sha256']:
            raise RuntimeError('license differs from source lock: '+item['path'])
    adaptation=lock['Demand_adaptation']
    if digest(root/adaptation['patch'])!=adaptation['patch_sha256']:
        raise RuntimeError('Demand adaptation differs from source lock')
    core_record_path=swift/'build-record.json';_,host,core_record=swift_source_paths(swift)
    arch,_=swift_target_info(core_record['target']);headers=swift_guest_paths(guest,arch)
    minimum='11.0' if arch=='arm64' else '10.15'
    runtime_clang=host/'bin/clang' if arch=='arm64' else args.clang
    runtime_resource=host/'lib/clang/17' if arch=='arm64' else args.resource_dir
    frontend=host/'bin/swift-frontend'
    core=runtime/'usr/lib/swift/libswiftCore.dylib'
    if digest(frontend)!=core_record['host_frontend_sha256'] or digest(core)!=core_record['output_sha256']:
        raise RuntimeError('compiler/Core differs from completed normal source Swift build')
    inputs=build/'inputs'
    if inputs.exists():shutil.rmtree(inputs)
    inputs.mkdir()
    with tarfile.open(args.archive)as archive:
        archive.extractall(inputs,filter='data')
    source=inputs/('OpenCombine-'+lock['revision'])
    demand=source/adaptation['path']
    if digest(demand)!=adaptation['original_sha256']:
        raise RuntimeError('original Demand source differs from lock')
    result=subprocess.run(['patch','-p1','--batch','--forward','-i',str(root/adaptation['patch'])],cwd=source,capture_output=True,text=True)
    if result.returncode or digest(demand)!=adaptation['adapted_sha256']:
        raise RuntimeError('locked Demand adaptation failed: '+result.stderr)
    module=args.module_name
    record={'module':module,'architecture':arch,'target':arch+'-apple-macosx'+minimum,'scope':lock['scope'],'source_lock_sha256':digest(lock_path),
            'swift_core_record_sha256':digest(core_record_path),'compiler_sha256':digest(frontend),
            'private_lock_SPI_enabled':False,'commands':[]}
    def run(command,name):
        command=list(map(str,command));result=subprocess.run(command,capture_output=True,text=True)
        (build/(name+'.stdout')).write_text(result.stdout);(build/(name+'.stderr')).write_text(result.stderr)
        record['commands'].append({'command':command,'exit':result.returncode})
        (build/(module+'-commands.json')).write_text(json.dumps(record,indent=2)+'\n')
        if result.returncode:raise RuntimeError(name+' failed; see '+str(build/(name+'.stderr')))
    helper=build/'COpenCombineHelpers.o'
    include=source/'Sources/COpenCombineHelpers/include'
    run([runtime_clang,'-target',arch+'-apple-macos'+minimum,'-std=c++20','-nostdinc','-nostdinc++',
         '-I',headers['cxx'],'-I',args.libcxx_source/'include','-I',args.libcxxabi_source/'include',
         '-I',root/'sdk/include','-I',include,'-isystem',runtime_resource/'include',
         '-ffreestanding','-fno-builtin','-fno-stack-protector','-fexceptions','-funwind-tables','-O1',
         '-c',source/'Sources/COpenCombineHelpers/COpenCombineHelpers.cpp','-o',helper],module+'-C-helper')
    resource=swift/'resource';view=build/(module+'-resource')
    if view.exists():shutil.rmtree(view)
    (view/'macosx').mkdir(parents=True)
    core_resources=['module.modulemap','shims','macosx/Swift.swiftmodule']
    if arch=='x86_64':core_resources.append('macosx/layouts-x86_64.yaml')
    for name in core_resources:
        (view/name).symlink_to(resource/name,target_is_directory=(resource/name).is_dir())
    sources=[p for p in sorted((source/'Sources/OpenCombine').rglob('*.swift'))if str(p.relative_to(source))not in lock['excluded']]
    if len(sources)!=lock['selected_Swift_source_count']:
        raise RuntimeError('source profile count differs from lock')
    record['sources']=[{'path':str(p.relative_to(source)),'sha256':digest(p)}for p in sources]
    swift_module=resource/'macosx'/(module+'.swiftmodule');obj=build/(module+'.o')
    command=[frontend,'-emit-object','-emit-module','-emit-module-path',swift_module,'-o',obj,
             '-target',arch+'-apple-macosx'+minimum,'-enable-objc-interop','-swift-version','5',
             '-module-name',module,'-enable-library-evolution','-parse-as-library','-O',
             '-resource-dir',view,'-I',view/'macosx','-I',root/'sdk/include','-I',include,
             '-module-cache-path',build/(module+'-clang-cache'),'-runtime-compatibility-version','none',
             '-disable-all-autolinking','-disable-autolinking-runtime-compatibility-dynamic-replacements',
             '-disable-autolinking-runtime-compatibility-concurrency','-disable-implicit-concurrency-module-import',
             '-disable-implicit-string-processing-module-import','-disable-objc-attr-requires-foundation-module',
             '-Xcc','-nostdinc','-Xcc','-I'+str(root/'sdk/include'),'-Xcc','-isystem','-Xcc',host/'lib/clang/17/include']
    if module=='Combine':command+=['-module-alias','OpenCombine=Combine']
    run(command+sources,module+'-source')
    us=runtime/'usr/lib'
    image=runtime/'System/Library/Frameworks/Combine.framework/Versions/A/Combine'if module=='Combine'else us/'swift/libOpenCombine.dylib'
    image.parent.mkdir(parents=True,exist_ok=True)
    run([args.linker,'-Z','-arch',arch,'-platform_version','macos',minimum,SDK_VERSION,
         '-no_fixup_chains','-no_implicit_dylibs','-syslibroot',runtime,'-L',headers['host_stub'].parent,
         '-L',us,'-L',us/'system','-dylib','-install_name','/'+str(image.relative_to(runtime)),
         obj,helper,core,us/'libc++.1.dylib',us/'libc++abi.dylib',us/'libobjc.A.dylib',us/'libSystem.B.dylib','-o',image],module+'-strictlink')
    if module=='Combine':
        bundle=image.parents[2]
        for path,target in [(bundle/'Versions/Current','A'),(bundle/'Combine','Versions/Current/Combine')]:
            if path.is_symlink():path.unlink()
            path.symlink_to(target)
    record['outputs']=[{'path':str(p),'sha256':digest(p)}for p in [image,swift_module,obj,helper]]
    (build/(module+'-record.json')).write_text(json.dumps(record,indent=2)+'\n')
    print(json.dumps({'module':module,'source_built':True,'Apple_ABI_proven':False,'record':str(build/(module+'-record.json'))}),flush=True)

if __name__=='__main__':main()
