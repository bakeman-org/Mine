# SPDX-License-Identifier: MIT
"""Stage the optional, checksum-locked Vision animal recognition model."""
import hashlib
import json
import os
import plistlib
import shutil


def recipe_for(root):
    return json.loads((root/'third_party/recipes/vision-efficientdet.json').read_text())


def stage_detector(root, build, version, recipe, model, inference_runtime=None):
    resources = version/'Resources'
    link = version.parents[1]/'Resources'
    shared_runtime = resources/'InferenceRuntime'
    if (inference_runtime is None or not model.is_file()) and shared_runtime.is_symlink():
        shared_runtime.unlink()
    if not model.is_file():
        for name in (recipe['archive'], 'animal_detector.py', 'Apache-2.0.txt', 'Info.plist', 'model.json'):
            (resources/name).unlink(missing_ok=True)
        if resources.is_dir() and not any(resources.iterdir()):
            resources.rmdir()
            if link.is_symlink() and link.readlink().as_posix() == 'Versions/Current/Resources':
                link.unlink()
        return None
    with model.open('rb') as handle:
        if hashlib.file_digest(handle, 'sha256').hexdigest() != recipe['sha256']:
            raise RuntimeError('Vision model differs from its checksum-locked release')
    resources.mkdir(exist_ok=True)
    shutil.copyfile(model, resources/recipe['archive'])
    shutil.copyfile(root/'src/frameworks/Vision/backend/animal_detector.py', resources/'animal_detector.py')
    license_text = (root/'third_party/licenses/YAMNet-Apache-2.0.txt').read_text()
    header = 'EfficientDet-Lite0 model\n' + recipe['source'] + '\n\n'
    (resources/'Apache-2.0.txt').write_text(header + license_text[license_text.index('                                 Apache License'):])
    # Vision reuses the separately installed SoundAnalysis inference runtime,
    # including its interpreter configuration and both locked wheels.
    (resources/'Info.plist').write_bytes(plistlib.dumps({'CFBundleIdentifier':'org.mine.Vision',
        'CFBundleName':'Vision','CFBundleExecutable':'Vision','CFBundlePackageType':'FMWK'}))
    (resources/'model.json').write_text(json.dumps(recipe,indent=2)+'\n')
    if not link.exists() and not link.is_symlink():
        link.symlink_to('Versions/Current/Resources')
    if inference_runtime is not None and not shared_runtime.exists() and not shared_runtime.is_symlink():
        shared_runtime.symlink_to(os.path.relpath(inference_runtime, resources), target_is_directory=True)
    return {'model':recipe,'resource_path':str(resources.relative_to(build))}
