# SPDX-License-Identifier: MIT
"""Offline build of genuine open classifier resources; never install global packages."""
from pathlib import Path
import argparse, csv, hashlib, json, os, plistlib, shutil, subprocess, tarfile, zipfile


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def recipe_for(root):
    return json.loads((root/'third_party/recipes/soundanalysis-yamnet.json').read_text())


def fetch_inputs(root, download):
    recipe = recipe_for(root)
    destination = root/'.cache/sources'/recipe['cache_directory']
    destination.mkdir(parents=True, exist_ok=True)
    for item in recipe['artifacts']:
        source = download(item)
        output = destination/item['archive']
        if not output.exists() or digest(output) != item['sha256']:
            shutil.copyfile(source, output)
    return destination


def build_resources(root, build, python, ffmpeg_prefix, cxx, inputs=None,
                    exec_normalize=None, run=None):
    root, build, ffmpeg_prefix = map(lambda p: Path(p).resolve(), (root, build, ffmpeg_prefix))
    recipe = recipe_for(root)
    inputs = Path(inputs).resolve() if inputs else root/'.cache/sources'/recipe['cache_directory']
    artifacts = {}
    for item in recipe['artifacts']:
        path = inputs/item['archive']
        if not path.is_file() or digest(path) != item['sha256']:
            raise RuntimeError('Run tools/fetch_sources.py soundanalysis; missing/changed input: '+str(path))
        artifacts[item['name']] = path
    python = shutil.which(str(python)) or str(python)
    abi_query = [python, '-B', '-c', 'import sys,platform,json;print(json.dumps([list(sys.version_info[:2]),platform.machine()]))']
    abi, machine = json.loads(subprocess.check_output(abi_query, text=True))
    if abi != recipe['python_abi'] or machine != recipe['host_machine']:
        raise RuntimeError('Locked official wheels require CPython3.11 on x86_64 Linux')
    companion = Path(exec_normalize) if exec_normalize else build/'bin/mine-exec-normalize'
    if not companion.is_file() or not os.access(companion, os.X_OK):
        raise RuntimeError('Build the normal mine-exec-normalize companion first')
    for name in ('include/libswresample/swresample.h','include/libavutil/channel_layout.h',
                 'lib/libswresample.so.6','lib/libavutil.so.60'):
        if not (ffmpeg_prefix/name).is_file():
            raise RuntimeError('Build the existing LGPL host-video dependency first: '+str(ffmpeg_prefix/name))
    resources = build/'runtime/System/Library/Frameworks/SoundAnalysis.framework/Versions/A/Resources'
    resources.mkdir(parents=True, exist_ok=True)
    deps = resources/'deps'
    # The extracted wheels only change with the locked input archives. Reuse the
    # previous extraction when its stamp still matches, avoiding a wholesale
    # directory replacement on every build.
    stamp = deps/('.mine-extract-'+hashlib.sha256(
        (artifacts['tflite-runtime'].name+str(artifacts['tflite-runtime'].stat().st_size)+
         artifacts['numpy'].name+str(artifacts['numpy'].stat().st_size)).encode()).hexdigest()[:16])
    if not (stamp.is_file() and (deps/'tflite_runtime').exists() and (deps/'numpy').exists()):
        if deps.exists():
            for child in deps.iterdir():
                if child.is_dir() and not child.is_symlink():
                    shutil.rmtree(child)
                else:
                    child.unlink()
        deps.mkdir(exist_ok=True)
        for name in ('tflite-runtime','numpy'):
            with zipfile.ZipFile(artifacts[name]) as wheel:
                wheel.extractall(deps)
        stamp.write_text('extracted\n')
    with tarfile.open(artifacts['yamnet-model']) as archive:
        data = archive.extractfile(recipe['model_member']).read()
    if hashlib.sha256(data).hexdigest() != recipe['model_sha256']:
        raise RuntimeError('Wrong trained model inside the locked archive')
    (resources/'yamnet.tflite').write_bytes(data)
    rows = list(csv.DictReader(artifacts['yamnet-class-map'].open()))
    with zipfile.ZipFile(resources/'yamnet.tflite') as model:
        embedded = model.read('yamnet_label_list.txt').decode().splitlines()
    if len(rows) != 521 or [r['display_name'] for r in rows] != embedded:
        raise RuntimeError('Class-map order differs from trained model')
    aliases = {0:'speech',132:'music',494:'silence'}
    labels = [{'model_index':int(r['index']),
        'identifier':aliases.get(int(r['index']),'yamnet.'+r['mid']),
        'label':r['display_name'],'audioset_mid':r['mid'],
        'adapter_alias':aliases.get(int(r['index']))} for r in rows]
    (resources/'classes.json').write_text(json.dumps(labels, indent=2)+'\n')
    backend = root/'src/frameworks/SoundAnalysis/backend'
    shutil.copyfile(backend/'worker.py',resources/'worker.py')
    # Relative normal build/host-video/lib and installed lib/mine/video layouts.
    rpath = '$ORIGIN/../../../../../../../../video:$ORIGIN/../../../../../../../../host-video/lib'
    command = [str(cxx),'-std=c++20','-O2','-fPIC','-shared',
        '-I'+str(ffmpeg_prefix/'include'),str(backend/'resample.cpp'),
        '-L'+str(ffmpeg_prefix/'lib'),'-Wl,-rpath,'+rpath,
        '-lswresample','-lavutil','-o',str(resources/'resample.so')]
    if run:
        run(command)
    else:
        subprocess.run(command,check=True)
    (resources/'backend.json').write_text(json.dumps({'deps_path':'deps',
        'model_sha256':recipe['model_sha256'],'backend':recipe['backend'],
        'apple_model':False},indent=2)+'\n')
    (resources/'backend.plist').write_bytes(plistlib.dumps({'python':str(Path(python).resolve())}))
    (resources/'Info.plist').write_bytes(plistlib.dumps({'CFBundleIdentifier':'org.mine.SoundAnalysis',
        'CFBundleName':'SoundAnalysis','CFBundleExecutable':'SoundAnalysis','CFBundlePackageType':'FMWK'}))
    notices = resources/'licenses'
    notices.mkdir(exist_ok=True)
    for name in ('YAMNet-Apache-2.0.txt','NumPy-1.26.4.txt','SoundAnalysis-NOTICE.txt'):
        shutil.copyfile(root/'third_party/licenses'/name,notices/name)
    # Actual interpreter/wheel ABI import check, with no model/device/GPU access.
    version_query = [python,'-B','-c',
        'import sys,json;sys.path.insert(0,sys.argv[1]);import numpy,tflite_runtime;'
        'from tflite_runtime.interpreter import Interpreter;'
        'print(json.dumps([numpy.__version__,tflite_runtime.__version__]))',str(deps)]
    env = dict(os.environ,OPENBLAS_NUM_THREADS='1',OMP_NUM_THREADS='1',CUDA_VISIBLE_DEVICES='-1')
    versions = json.loads(subprocess.check_output(version_query,text=True,env=env))
    if versions != ['1.26.4','2.14.0']:
        raise RuntimeError('Unexpected private inference runtime versions')
    link = resources.parents[2]/'Resources'
    if not link.is_symlink():
        link.symlink_to('Versions/Current/Resources')
    record = {'schema':1,'recipe':recipe,'python':str(Path(python).resolve()),
        'python_sha256':digest(Path(python).resolve()),'versions':versions,
        'exec_normalize':str(companion),'exec_normalize_sha256':digest(companion),
        'resample_command':command,'import_check_command':version_query,
        'ffmpeg_inputs':[{'path':name,'sha256':digest(ffmpeg_prefix/name)}
            for name in ('lib/libswresample.so.6','lib/libavutil.so.60')],
        'resources':[{'path':str(p.relative_to(resources)),'sha256':digest(p)}
            for p in sorted(resources.rglob('*')) if p.is_file() and p.name!='build-record.json']}
    record_path = resources/'build-record.json'
    record_path.write_text(json.dumps(record,indent=2)+'\n')
    return record_path


def main():
    p = argparse.ArgumentParser()
    p.add_argument('--root',type=Path,default=Path(__file__).resolve().parents[1])
    p.add_argument('--build',type=Path,required=True)
    p.add_argument('--python',required=True)
    p.add_argument('--ffmpeg-prefix',type=Path,required=True)
    p.add_argument('--cxx',default='c++')
    p.add_argument('--inputs',type=Path)
    p.add_argument('--exec-normalize',type=Path)
    a = p.parse_args()
    print(build_resources(a.root,a.build,a.python,a.ffmpeg_prefix,a.cxx,a.inputs,a.exec_normalize))


if __name__ == '__main__':
    main()
