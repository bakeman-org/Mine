#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Build licensed Swift SDK overlays from normal source and compiler inputs."""
from guest_versions import SDK_VERSION, X86_DEPLOYMENT_TARGET
import argparse
import hashlib
import json
import shutil
import subprocess
from pathlib import Path
from build_swift_runtime import swift_source_paths, swift_guest_paths, swift_target_info


def digest(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('module', choices=['Accelerate', 'Darwin', 'ObjectiveC', 'NaturalLanguage', 'UniformTypeIdentifiers', 'os', 'OSLog', 'SceneKit', '_errno', 'CoreFoundation', 'Dispatch', 'CloudKit', 'CoreML', 'CoreData'])
    for name in ['root', 'build', 'guest-build', 'swift-build', 'runtime', 'linker']:
        parser.add_argument('--' + name, type=Path, required=True)
    parser.add_argument('--foundation-build', type=Path)
    parser.add_argument('--clang', type=Path)
    parser.add_argument('--dispatch-concurrency', action='store_true')
    args = parser.parse_args()
    root, build, guest, swift, runtime = (
        getattr(args, key).resolve() for key in
        ['root', 'build', 'guest_build', 'swift_build', 'runtime'])
    build.mkdir(parents=True, exist_ok=True)
    dispatch = args.module == 'Dispatch'
    uti = args.module == 'UniformTypeIdentifiers'
    darwin = args.module == 'Darwin'
    errno_overlay = args.module == '_errno'
    corefoundation = args.module == 'CoreFoundation'
    accelerate = args.module == 'Accelerate'
    legacy_os = args.module == 'os'
    oslog_store = args.module == 'OSLog'
    scenekit = args.module == 'SceneKit'
    cloudkit = args.module == 'CloudKit'
    coreml = args.module == 'CoreML'
    coredata = args.module == 'CoreData'
    needs_foundation = args.module == 'NaturalLanguage' or uti or legacy_os or oslog_store or scenekit or cloudkit or coreml or coredata
    foundation = args.foundation_build.resolve() if args.foundation_build else None
    if needs_foundation and foundation is None:
        parser.error('--foundation-build is required for Foundation-dependent overlays')
    if (legacy_os or oslog_store or dispatch or cloudkit or coreml or coredata) and args.clang is None:
        parser.error('--clang is required for this overlay')
    lock_name = {
        'Accelerate': 'swift-accelerate', 'Darwin': 'swift-darwin', 'UniformTypeIdentifiers': 'swift-uniformtypeidentifiers', 'os': 'swift-os',
        'Dispatch': 'swift-dispatch', 'OSLog': 'swift-oslog', 'SceneKit': 'swift-scenekit', '_errno': 'swift-errno', 'CoreFoundation': 'swift-corefoundation',
        'CloudKit': 'swift-cloudkit',
        'CoreML': 'swift-coreml',
        'CoreData': 'swift-coredata',
    }.get(args.module, 'swift-sdk-overlays')
    lock_path = root / 'third_party' / (lock_name + '.lock.json')
    lock = json.loads(lock_path.read_text())
    entry = lock['overlays'][args.module]
    sources = [entry['source'], *entry.get('additional_sources', [])]
    for item in lock['licenses'] + lock['shared_inputs'] + sources:
        if digest(root / item['path']) != item['sha256']:
            raise RuntimeError('source/license differs from reviewed lock: ' + item['path'])

    core_record_path = swift / 'build-record.json'
    _, host, core_record = swift_source_paths(swift)
    arch, _ = swift_target_info(core_record['target'])
    headers = swift_guest_paths(guest, arch)
    runtime_clang = host / 'bin/clang' if arch == 'arm64' else args.clang
    frontend = host / 'bin/swift-frontend'
    core = runtime / 'usr/lib/swift/libswiftCore.dylib'
    if digest(frontend) != core_record['host_frontend_sha256'] or digest(core) != core_record['output_sha256']:
        raise RuntimeError('compiler/Core differs from the normal source Swift build')
    manifest_path = headers['native'] / 'build-manifest.json'
    manifest = None if scenekit or (arch == 'arm64' and args.module == 'ObjectiveC') else json.loads(manifest_path.read_text())
    record = {'module': args.module, 'architecture': arch, 'scope': lock['scope'], 'source_lock_sha256': digest(lock_path),
              'swift_core_record_sha256': digest(core_record_path),
              'guest_manifest_sha256': None if manifest is None else digest(manifest_path), 'commands': []}

    def require_outputs(path):
        value = json.loads(path.read_text())
        for item in value['outputs']:
            if digest(item['path']) != item['sha256']:
                raise RuntimeError('dependency no longer matches its completed source build: ' + item['path'])
        return {'path': str(path), 'sha256': digest(path), 'outputs': value['outputs']}

    libraries = [core, runtime / 'usr/lib/libSystem.B.dylib']
    if not (darwin or accelerate or errno_overlay):
        libraries.insert(1, runtime / 'usr/lib/libobjc.A.dylib')
    if dispatch:
        record['objectivec'] = require_outputs(guest / ('swift-arm64-objectivec' if arch == 'arm64' else 'swift-sdk-overlays') / 'ObjectiveC-record.json')
        c_dispatch = runtime / 'usr/lib/system/libdispatch.dylib'
        recipes = [c for c in manifest['commands'] if '-install_name' in c and
                   c[c.index('-install_name') + 1] == '/usr/lib/system/libdispatch.dylib' and
                   c[c.index('-o') + 1] == str(c_dispatch)]
        if len(recipes) != 1:
            raise RuntimeError('Dispatch requires the normal final ObjC libdispatch recipe')
        c_objects = [Path(x) for x in recipes[0] if x.endswith('.o')]
        if not c_objects or any(not p.is_relative_to(guest) or not p.is_file() for p in c_objects):
            raise RuntimeError('Dispatch requires normal same-build ObjC dispatch objects')
        header = headers['dispatch'] / 'os/object.h'
        if digest(header) != lock['C_dispatch']['generated_object_header_sha256']:
            raise RuntimeError('Dispatch requires the reviewed actual ObjC class visibility header')
        record['C_dispatch'] = {'path': str(c_dispatch), 'sha256': digest(c_dispatch),
                                'class_header_sha256': digest(header),
                                'objects': [{'path': str(p), 'sha256': digest(p)} for p in c_objects]}
        libraries = [c_dispatch, runtime / 'usr/lib/system/libsystem_blocks.dylib',
                     runtime / 'usr/lib/swift/libswiftObjectiveC.dylib'] + libraries
    if dispatch and args.dispatch_concurrency:
        record['concurrency'] = require_outputs(guest / ('swift-arm64-concurrency' if arch == 'arm64' else 'swift-concurrency') / 'build-record.json')
        libraries.append(runtime / 'usr/lib/swift/libswift_Concurrency.dylib')
    if darwin:
        record['errno'] = require_outputs(build.parent / ('swift-arm64-errno' if arch == 'arm64' else 'swift-errno') / '_errno-record.json')
        errno_image = runtime / 'usr/lib/swift/libswift_errno.dylib'
        # A true re-export keeps the historical Darwin image ABI available,
        # with only one shared implementation of the thread-local accessors.
        libraries += ['-reexport_library', errno_image]
    if corefoundation:
        install_name = '/System/Library/Frameworks/CoreFoundation.framework/Versions/A/CoreFoundation'
        recipes = [c for c in manifest['commands'] if '-install_name' in c and
                   c[c.index('-install_name') + 1] == install_name]
        if len(recipes) != 1:
            raise RuntimeError('expected one normal Guest CoreFoundation link recipe')
        image = runtime / install_name.lstrip('/')
        record['C_CoreFoundation'] = {'path': str(image), 'sha256': digest(image),
                                      'recipe': recipes[0]}
        libraries.insert(1, image)
        graphics = runtime / 'System/Library/Frameworks/CoreGraphics.framework/Versions/A/CoreGraphics'
        record['CoreGraphics_reexport'] = {'path': str(graphics), 'sha256': digest(graphics),
                                           'reason': 'Original two-level SwiftCF ordinals also bind real CGFloat metadata.'}
        libraries += ['-u', '_$s12CoreGraphics7CGFloatVMn', '-reexport_library', graphics]
    if scenekit:
        foundation_record = foundation / 'final-record.json'
        expected = {Path(item['path']).name: item['sha256']
                    for item in json.loads(foundation_record.read_text())['outputs']}
        products = [runtime / 'System/Library/Frameworks/Foundation.framework/Versions/C/Foundation',
                    swift / 'resource/macosx/Foundation.swiftmodule', runtime / 'usr/lib/swift/libswiftFoundation.dylib']
        for product in products:
            if digest(product) != expected[product.name]:
                raise RuntimeError('SceneKit requires matching normal Swift Foundation product: ' + str(product))
        record['foundation'] = {'path': str(foundation_record), 'sha256': digest(foundation_record),
                                'outputs': [{'path': str(p), 'sha256': digest(p)} for p in products]}
        image = runtime / 'System/Library/Frameworks/SceneKit.framework/Versions/A/SceneKit'
        header = root / 'sdk/include/SceneKit/SceneKit.h'
        record['SceneKit_C_provider'] = {'path': str(image), 'sha256': digest(image),
                                        'header_sha256': digest(header)}
        libraries = [image, runtime / 'System/Library/Frameworks/CoreGraphics.framework/Versions/A/CoreGraphics',
                     runtime / 'System/Library/Frameworks/Foundation.framework/Versions/C/Foundation'] + libraries
    if accelerate:
        install_name = '/System/Library/Frameworks/Accelerate.framework/Versions/A/Accelerate'
        recipes = [c for c in manifest['commands'] if '-install_name' in c and
                   c[c.index('-install_name') + 1] == install_name]
        if len(recipes) != 1:
            raise RuntimeError('expected one normal Guest Accelerate framework link recipe')
        objects = [Path(p) for p in recipes[0] if p.endswith('.o')]
        if not objects or any(not p.is_relative_to(guest) or not p.is_file() for p in objects):
            raise RuntimeError('Accelerate requires normal same-build C framework objects')
        image = runtime / install_name.lstrip('/')
        record['C_Accelerate_objects'] = [{'path': str(p), 'sha256': digest(p)} for p in objects]
        record['C_Accelerate_sha256'] = digest(image)
        libraries.insert(1, image)
    if args.module == 'NaturalLanguage':
        record['foundation'] = require_outputs(foundation / 'final-record.json')
        record['objectivec'] = require_outputs(build / 'ObjectiveC-record.json')
        install_name = '/System/Library/Frameworks/NaturalLanguage.framework/Versions/A/NaturalLanguage'
        recipes = [c for c in manifest['commands'] if '-install_name' in c and
                   c[c.index('-install_name') + 1] == install_name]
        if len(recipes) != 1:
            raise RuntimeError('expected one normal Guest NaturalLanguage framework link recipe')
        objects = [Path(p) for p in recipes[0] if p.endswith('.o')]
        if not objects or any(not p.is_relative_to(guest) or not p.is_file() for p in objects):
            raise RuntimeError('C tokenizer must use normal same-build Guest objects')
        record['C_tokenizer_objects'] = [{'path': str(p), 'sha256': digest(p)} for p in objects]
        libraries = [runtime / install_name.lstrip('/'),
                     runtime / 'System/Library/Frameworks/Foundation.framework/Versions/C/Foundation',
                     runtime / 'usr/lib/swift/libswiftObjectiveC.dylib'] + libraries

    if legacy_os:
        record['foundation'] = require_outputs(foundation / 'final-record.json')
        record['objectivec'] = require_outputs(guest / ('swift-arm64-objectivec' if arch == 'arm64' else 'swift-sdk-overlays') / 'ObjectiveC-record.json')
        libraries = [runtime / 'System/Library/Frameworks/Foundation.framework/Versions/C/Foundation',
                     runtime / 'usr/lib/swift/libswiftObjectiveC.dylib', '-reexport_library',
                     runtime / 'usr/lib/system/libsystem_trace.dylib'] + libraries

    if oslog_store:
        record['foundation'] = require_outputs(foundation / 'final-record.json')
        image = runtime / 'System/Library/Frameworks/OSLog.framework/Versions/A/OSLog'
        record['OSLog_framework'] = {'path': str(image), 'sha256': digest(image)}
        libraries = ['-reexport_library', image,
                     runtime / 'System/Library/Frameworks/Foundation.framework/Versions/C/Foundation',
                     runtime / 'usr/lib/swift/libswiftObjectiveC.dylib', *libraries]

    if cloudkit:
        record['foundation'] = require_outputs(foundation / 'final-record.json')
        libraries = [runtime / 'System/Library/Frameworks/Foundation.framework/Versions/C/Foundation',
                     runtime / 'usr/lib/swift/libswiftObjectiveC.dylib', *libraries]

    if coreml:
        record['foundation'] = require_outputs(foundation / 'final-record.json')
        record['concurrency'] = require_outputs(guest / ('swift-arm64-concurrency' if arch == 'arm64' else 'swift-concurrency') / 'build-record.json')
        libraries = [runtime / 'System/Library/Frameworks/Foundation.framework/Versions/C/Foundation',
                     runtime / 'usr/lib/swift/libswiftObjectiveC.dylib',
                     runtime / 'usr/lib/swift/libswift_Concurrency.dylib', *libraries]

    if coredata:
        record['foundation'] = require_outputs(foundation / 'final-record.json')
        combine_record = guest / 'swift-combine/Combine-record.json'
        if not combine_record.is_file():
            combine_record = guest / 'swift-combine-subset/Combine-subset-record.json'
        record['combine'] = require_outputs(combine_record)
        record['concurrency'] = require_outputs(guest / ('swift-arm64-concurrency' if arch == 'arm64' else 'swift-concurrency') / 'build-record.json')
        libraries = [runtime / 'System/Library/Frameworks/Foundation.framework/Versions/C/Foundation',
                     runtime / 'System/Library/Frameworks/Combine.framework/Versions/A/Combine',
                     runtime / 'usr/lib/swift/libswiftObjectiveC.dylib',
                     runtime / 'usr/lib/swift/libswift_Concurrency.dylib', *libraries]

    if uti:
        foundation_record = foundation / 'final-record.json'
        foundation_image = runtime / 'System/Library/Frameworks/Foundation.framework/Versions/C/Foundation'
        foundation_module = swift / 'resource/macosx/Foundation.swiftmodule'
        overlay_image = runtime / 'usr/lib/swift/libswiftFoundation.dylib'
        expected = {Path(item['path']).name: item['sha256']
                    for item in json.loads(foundation_record.read_text())['outputs']}
        for leaf in [foundation_image, foundation_module, overlay_image]:
            if digest(leaf) != expected[leaf.name]:
                raise RuntimeError('UTType requires matching source-built Swift Foundation: ' + str(leaf))
        record['foundation_record_sha256'] = digest(foundation_record)
        uti_name = '/System/Library/Frameworks/UniformTypeIdentifiers.framework/Versions/A/UniformTypeIdentifiers'
        recipes = [c for c in manifest['commands'] if '-install_name' in c and
                   c[c.index('-install_name') + 1] == uti_name]
        if len(recipes) != 1:
            raise RuntimeError('expected one normal Guest UniformTypeIdentifiers framework link recipe')
        image = runtime / uti_name.lstrip('/')
        record['guest_uti_sha256'] = digest(image)
        libraries = [image, foundation_image, runtime / 'usr/lib/swift/libswiftObjectiveC.dylib'] + libraries

    def run(command, name):
        command = list(map(str, command))
        result = subprocess.run(command, capture_output=True, text=True)
        (build / (name + '.stdout')).write_text(result.stdout)
        (build / (name + '.stderr')).write_text(result.stderr)
        record['commands'].append({'command': command, 'exit': result.returncode})
        (build / (args.module + '-commands.json')).write_text(json.dumps(record, indent=2) + '\n')
        if result.returncode:
            raise RuntimeError(f'{name} failed ({result.returncode}); see {build / (name + ".stderr")}')

    resource = swift / 'resource'
    view = build / (args.module + '-resource')
    if view.exists():
        shutil.rmtree(view)
    (view / 'macosx').mkdir(parents=True)
    names = ['module.modulemap', 'shims', 'macosx/Swift.swiftmodule']
    if arch == 'x86_64': names.append('macosx/layouts-x86_64.yaml')
    if darwin or errno_overlay:
        shim = 'stdlib/public/SwiftShims/swift/shims/LibcOverlayShims.h'
        shim_hash = digest(resource / 'shims/LibcOverlayShims.h')
        if shim_hash != lock['upstream']['sources'][shim]:
            raise RuntimeError('Darwin requires the matching locked SwiftOverlayShims header')
        record['swift_overlay_shims_sha256'] = shim_hash
    if darwin:
        names += ['macosx/_errno.swiftmodule']
    if dispatch:
        names += ['macosx/ObjectiveC.swiftmodule']
    if coreml or coredata or (dispatch and args.dispatch_concurrency):
        names += ['macosx/_Concurrency.swiftmodule']
    if needs_foundation:
        names += ['macosx/Combine.swiftmodule', 'macosx/CoreGraphics.swiftmodule',
                  'macosx/Foundation.swiftmodule', 'macosx/ObjectiveC.swiftmodule']
    for name in names:
        (view / name).symlink_to(resource / name, target_is_directory=(resource / name).is_dir())
    # Module header ownership must match the installed SDK, where the generated
    # objc4 public headers and Mine declarations share one include directory.
    # Merely including objc headers through an unrelated umbrella imports BOOL*
    # as Int8* instead of the genuine ObjectiveC.ObjCBool pointer.
    sdk = build / (args.module + '-sdk')
    if sdk.exists():
        shutil.rmtree(sdk)
    shutil.copytree(root / 'sdk/include', sdk)
    shutil.copytree(headers['objc'] / 'objc', sdk / 'objc', dirs_exist_ok=True)
    if dispatch:
        # Match the installed SDK: public generated dispatch/os headers overlay
        # the repository-owned module map, API notes and Swift shim declarations.
        prepared = headers['dispatch']
        for header in (prepared / 'dispatch').rglob('*.h'):
            destination = sdk / 'dispatch' / header.relative_to(prepared / 'dispatch')
            destination.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(header, destination)
        for name in ['object.h', 'generic_base.h', 'generic_unix_base.h']:
            shutil.copyfile(prepared / 'os' / name, sdk / 'os' / name)
    record['compiler_sdk_view'] = str(sdk)
    record['module_map_sha256'] = digest(sdk / 'module.modulemap')
    module = resource / 'macosx' / (args.module + '.swiftmodule')
    obj = build / (args.module + '.o')
    targets = {'Accelerate': '10.15', 'Darwin': X86_DEPLOYMENT_TARGET, 'ObjectiveC': X86_DEPLOYMENT_TARGET, 'NaturalLanguage': '10.14',
               'UniformTypeIdentifiers': '11.0', 'os': '15.0', 'SceneKit': '15.0', '_errno': X86_DEPLOYMENT_TARGET, 'CoreFoundation': X86_DEPLOYMENT_TARGET, 'Dispatch': X86_DEPLOYMENT_TARGET,
               'CloudKit': '12.0', 'CoreML': '12.0', 'CoreData': '10.15', 'OSLog': '12.0'}
    link_names = {'Dispatch': 'swiftDispatch', '_errno': 'swift_errno', 'CoreML': 'swiftCoreML',
                  'CoreData': 'swiftCoreData', 'OSLog': 'swiftOSLog'}
    target = targets[args.module]
    if arch == 'arm64' and int(target.split('.')[0]) < 11: target = '11.0'
    record['target'] = arch + '-apple-macosx' + target
    run([frontend, '-emit-object', '-emit-module', '-emit-module-path', module, '-o', obj,
         '-target', arch + '-apple-macosx' + target, '-enable-objc-interop', '-import-underlying-module',
         '-module-name', args.module,
         *(['-module-link-name', link_names[args.module]] if args.module in link_names else []),
         '-enable-library-evolution', '-parse-as-library', '-O',
         '-resource-dir', view, '-I', view / 'macosx', '-I', sdk,
         '-module-cache-path', build / (args.module + '-clang-cache'), '-runtime-compatibility-version', 'none',
         '-disable-all-autolinking', '-disable-autolinking-runtime-compatibility-dynamic-replacements',
         '-disable-autolinking-runtime-compatibility-concurrency', '-disable-implicit-concurrency-module-import',
         '-disable-implicit-string-processing-module-import', '-disable-objc-attr-requires-foundation-module',
         *(['-Xcc', '-fblocks', '-Xcc', '-DSWIFT_SDK_OVERLAY_DISPATCH_EPOCH=2'] if dispatch else []),
         *(['-Xcc', '-fblocks'] if coreml or coredata else []),
         '-Xcc', '-nostdinc', '-Xcc', '-I' + str(sdk),
         *(['-Xcc', '-I' + str(swift / 'include')] if scenekit else []),
         '-Xcc', '-I' + str(headers['objc']), '-Xcc', '-isystem', '-Xcc', host / 'lib/clang/17/include',
         *[root / item['path'] for item in sources]], 'swift-' + args.module)
    objects = [obj]
    if legacy_os:
        backend = build / 'OSBackend.o'
        resource_headers = Path(subprocess.check_output(
            [runtime_clang, '-print-resource-dir'], text=True).strip()) / 'include'
        run([runtime_clang, '-target', arch + '-apple-macos' + target, '-nostdinc',
             '-I', sdk, '-isystem', resource_headers, '-fno-objc-arc', '-fobjc-exceptions',
             '-fexceptions', '-fno-stack-protector', '-O1', '-c', root / entry['backend'],
             '-o', backend], 'os-backend')
        objects.append(backend)
    if dispatch:
        backend = build / 'Dispatch-ObjC.o'
        run([runtime_clang, '-target', arch + '-apple-macos' + target, '-x', 'objective-c++',
             '-nostdinc', '-nostdinc++', '-I', sdk, '-isystem', host / 'lib/clang/17/include',
             '-fblocks', '-fno-objc-arc', '-fobjc-exceptions', '-fexceptions',
             '-fno-stack-protector', '-DSWIFT_SDK_OVERLAY_DISPATCH_EPOCH=2', '-O1',
             '-c', root / entry['backend'], '-o', backend], 'Dispatch-ObjC')
        objects.append(backend)
    destination = runtime / 'usr/lib/swift' / ('libswift' + args.module + '.dylib')
    if runtime_clang:
        force_src = build / (args.module + '-force-load.s')
        force_obj = build / (args.module + '-force-load.o')
        symbol = '__swift_FORCE_LOAD_$_' + destination.name[3:-6]
        force_src.write_text('.section __DATA,__data\n.globl ' + symbol + '\n.p2align 3\n' +
                             symbol + ':\n.quad 1\n')
        run([runtime_clang, '-target', arch + '-apple-macos' + target, '-c', force_src, '-o', force_obj],
            args.module + '-force-load')
        objects.append(force_obj)
    versions = ['-compatibility_version', '1.0', '-current_version', '1.0'] if uti or darwin or accelerate or scenekit or errno_overlay or corefoundation or cloudkit or coreml or coredata or oslog_store else []
    if coreml or coredata:
        framework = args.module
        install_name = '/System/Library/Frameworks/' + framework + '.framework/Versions/A/' + framework
        recipes = [command for command in manifest['commands'] if '-install_name' in command and
                   command[command.index('-install_name') + 1] == install_name]
        if len(recipes) != 1:
            raise RuntimeError('expected one normal guest ' + framework + ' link recipe')
        guest_objects = [Path(path) for path in recipes[0] if path.endswith('.o')]
        if not guest_objects or any(not path.is_relative_to(guest) or not path.is_file() for path in guest_objects):
            raise RuntimeError(framework + ' must use normal same-build guest objects')
        record['C_' + framework + '_objects'] = [{'path': str(path), 'sha256': digest(path)} for path in guest_objects]
        image = runtime / install_name.lstrip('/')
        image.parent.mkdir(parents=True, exist_ok=True)
        if coredata and arch == 'arm64':
            # The ARM64 runtime build owns this framework image and rebuilds it
            # from the ObjC sources alone, so a merge here would be overwritten
            # on the next framework rebuild and the Swift conformance would
            # disappear. Swift clients import through libswiftCoreData (ordinal
            # 4 via -module-link-name), so keep the overlay objects there and
            # only re-export the plain ObjC image from that dylib.
            record['merged_into_image'] = False
            objects = [obj, force_obj]
            # The merged framework link used to supply these through the normal
            # framework recipe; a direct dylib link needs them explicitly.
            libraries = ['-reexport_library', image, *libraries,
                         runtime / 'usr/lib/swift/libswiftCore.dylib',
                         runtime / 'usr/lib/libobjc.A.dylib',
                         runtime / 'usr/lib/libSystem.B.dylib']
        else:
            pending = image.with_name(framework + '.swift.tmp')
            # The normal guest recipe already names the target runtime root
            # (build/runtime for x86_64, build/runtime/arm64 for ARM).
            command = [str(arg) for arg in recipes[0]]
            command[command.index('-o') + 1] = str(pending)
            command[command.index('-o'):command.index('-o')] = [str(obj), *map(str, libraries)]
            run(command, 'link-' + framework + '-framework')
            pending.replace(image)
            record['merged_into_image'] = True
            objects = [force_obj]
            libraries = ['-reexport_library', image]
    if cloudkit:
        install_name = '/System/Library/Frameworks/CloudKit.framework/Versions/A/CloudKit'
        recipes = [c for c in manifest['commands'] if '-install_name' in c and c[c.index('-install_name') + 1] == install_name]
        if len(recipes) != 1:
            raise RuntimeError('expected one normal guest CloudKit link recipe')
        guest_objects = [Path(x) for x in recipes[0] if x.endswith('.o')]
        if not guest_objects or any(not p.is_relative_to(guest) or not p.is_file() for p in guest_objects):
            raise RuntimeError('CloudKit must use normal same-build guest objects')
        image = runtime / install_name.lstrip('/')
        image.parent.mkdir(parents=True, exist_ok=True)
        pending = image.with_name('CloudKit.tmp')
        run([args.linker, '-Z', '-arch', arch, '-platform_version', 'macos', target, SDK_VERSION,
             '-no_fixup_chains', '-no_implicit_dylibs', '-syslibroot', runtime, '-L', guest / 'guest-objects',
             '-dylib', '-install_name', install_name, *versions, *guest_objects, obj, *libraries,
             '-o', pending], 'link-CloudKit-framework')
        pending.replace(image)
        bundle = image.parents[2]
        for path, target_path in [(bundle / 'Versions/Current', 'A'), (bundle / 'CloudKit', 'Versions/Current/CloudKit')]:
            if not path.is_symlink():
                path.symlink_to(target_path)
        objects = [force_obj]
        libraries = ['-reexport_library', image]
    temporary_destination = destination.with_name(destination.name + '.tmp')
    run([args.linker, '-Z', '-arch', arch, '-platform_version', 'macos', target, SDK_VERSION,
         '-no_fixup_chains', '-no_implicit_dylibs', '-syslibroot', runtime, '-L', headers['host_stub'].parent,
         '-dylib', '-install_name', '/usr/lib/swift/' + destination.name,
         *versions, *objects, *libraries, '-o', temporary_destination], 'link-' + args.module)
    temporary_destination.replace(destination)
    outputs = [destination, module, *objects]
    if cloudkit or coreml or coredata:
        outputs += [image, obj]
    record['outputs'] = [{'path': str(p), 'sha256': digest(p)} for p in outputs]
    (build / (args.module + '-record.json')).write_text(json.dumps(record, indent=2) + '\n')
    print(json.dumps({'module': args.module, 'source_built': True,
                      'record': str(build / (args.module + '-record.json'))}), flush=True)


if __name__ == '__main__':
    main()
