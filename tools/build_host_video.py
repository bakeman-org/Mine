#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Build the locked LGPL host video and sound libraries out of tree."""
import argparse
import ctypes
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile


def sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def prepare_source(source, destination, patch, spec):
    if sha256(patch) != spec['sha256']:
        raise RuntimeError(f'FFmpeg patch hash differs from the recipe: {patch}')
    patched = {entry['path']: entry for entry in spec['paths']}
    for path, entry in patched.items():
        if sha256(source/path) != entry['preimage_sha256']:
            raise RuntimeError(f'FFmpeg source preimage differs from the recipe: {path}')
    with tempfile.TemporaryDirectory(dir=destination.parent) as tmp:
        overlay = Path(tmp)/'source'
        for directory, dirs, files in os.walk(source):
            relative = Path(directory).relative_to(source)
            target = overlay/relative
            target.mkdir(parents=True, exist_ok=True)
            for name in files:
                origin = source/relative/name
                if str(relative/name) in patched:
                    shutil.copy2(origin, target/name)
                else:
                    (target/name).symlink_to(origin)
        subprocess.run(['patch', '--batch', '--fuzz=0', '-p1', '-i', patch], cwd=overlay, check=True)
        for path, entry in patched.items():
            if sha256(overlay/path) != entry['postimage_sha256']:
                raise RuntimeError(f'FFmpeg source postimage differs from the recipe: {path}')
        if destination.exists():
            shutil.rmtree(destination)
        overlay.rename(destination)


def main():
    root = Path(__file__).resolve().parents[1]
    parser = argparse.ArgumentParser()
    parser.add_argument('--source', type=Path, required=True)
    parser.add_argument('--prefix', type=Path, required=True)
    parser.add_argument('--jobs', type=int, default=4)
    parser.add_argument('--recipe', type=Path, default=root/'third_party/recipes/ffmpeg-video.json')
    parser.add_argument('--patch', type=Path)
    parser.add_argument('--vulkan-headers', type=Path, default=root/'experimental/metal/vendor')
    parser.add_argument('--nv-codec-headers', type=Path)
    args = parser.parse_args()
    recipe_path = args.recipe.resolve()
    recipe = json.loads(recipe_path.read_text())
    nv_spec = recipe['nv_codec_headers']
    nv_recipe_path = recipe_path.parent/'nv-codec-headers.json'
    if sha256(nv_recipe_path) != nv_spec['recipe_sha256']:
        raise RuntimeError('NVIDIA codec header recipe does not match the video lock')
    nv_recipe = json.loads(nv_recipe_path.read_text())
    nv_source = (args.nv_codec_headers or root/'.cache/sources'/nv_spec['source_directory']).resolve()
    for name, expected in nv_recipe['source_sha256'].items():
        if sha256(nv_source/name) != expected:
            raise RuntimeError('NVIDIA codec header differs from locked MIT source: '+name)
    source, prefix = args.source.resolve(), args.prefix.resolve()
    # FFmpeg's configure reuses src/Makefile from the existing build tree.
    # Give the patched source its own tree when upgrading an older prefix.
    build = prefix.parent/'host-video-layered-build'
    build.mkdir(parents=True, exist_ok=True)
    patch = (args.patch or root/'third_party/patches'/recipe['source_patch']['file']).resolve()
    headers = args.vulkan_headers.resolve()
    overlay = prefix.parent/'host-video-source'
    prepare_source(source, overlay, patch, recipe['source_patch'])
    # Install only the pinned MIT interface headers. Their makefile writes to
    # its source directory, so prepare the small pkg-config file out of tree.
    shutil.copytree(nv_source/'include/ffnvcodec', prefix/'include/ffnvcodec', dirs_exist_ok=True)
    pc = prefix/'lib/pkgconfig/ffnvcodec.pc'
    pc.parent.mkdir(parents=True, exist_ok=True)
    pc.write_text((nv_source/'ffnvcodec.pc.in').read_text().replace('@@PREFIX@@',str(prefix)))
    environment = os.environ.copy()
    environment['PKG_CONFIG_PATH'] = str(pc.parent)+(os.pathsep+environment['PKG_CONFIG_PATH'] if environment.get('PKG_CONFIG_PATH') else '')
    options = [*recipe['configure_options'], '--extra-cflags=-I'+str(headers)]
    subprocess.run([overlay/'configure', '--prefix='+str(prefix), *options], cwd=build, env=environment, check=True)
    subprocess.run(['make', '-j'+str(max(1, args.jobs))], cwd=build, env=environment, check=True)
    subprocess.run(['make', 'install'], cwd=build, env=environment, check=True)
    vulkan_header = 'libavutil/hwcontext_vulkan.h'
    installed_header = sha256(prefix/'include'/vulkan_header)
    if installed_header != sha256(overlay/vulkan_header):
        raise RuntimeError('installed FFmpeg Vulkan header does not match the patched source')
    # Load only these libraries, not a distribution's possibly GPL-enabled build.
    ctypes.CDLL(str(prefix/'lib/libavutil.so.60'), mode=ctypes.RTLD_GLOBAL)
    ctypes.CDLL(str(prefix/'lib/libswscale.so.9'), mode=ctypes.RTLD_GLOBAL)
    # Opus in avcodec depends on swresample. Load the pinned set in dependency
    # order so a distribution library with the same SONAME cannot be selected.
    ctypes.CDLL(str(prefix/'lib/libswresample.so.6'), mode=ctypes.RTLD_GLOBAL)
    codec = ctypes.CDLL(str(prefix/'lib/libavcodec.so.62'), mode=ctypes.RTLD_GLOBAL)
    ctypes.CDLL(str(prefix/'lib/libavformat.so.62'), mode=ctypes.RTLD_GLOBAL)
    codec.avcodec_license.restype = codec.avcodec_configuration.restype = ctypes.c_char_p
    license_text = codec.avcodec_license().decode()
    configuration = codec.avcodec_configuration().decode()
    if 'LGPL' not in license_text or any(s in configuration for s in ('--enable-gpl', '--enable-nonfree', '--enable-version3')):
        raise RuntimeError('host video library does not satisfy the locked LGPL build policy')
    # Registry lookup performs no hardware initialization or encoding.
    codec.avcodec_find_encoder_by_name.argtypes = [ctypes.c_char_p]
    codec.avcodec_find_encoder_by_name.restype = ctypes.c_void_p
    encoders = {name: bool(codec.avcodec_find_encoder_by_name(name.encode()))
                for name in ('h264_vaapi', 'h264_nvenc', 'hevc_vaapi', 'hevc_nvenc')}
    if not all(encoders.values()):
        raise RuntimeError('locked hardware encoder was not built: '+str(encoders))
    if not codec.avcodec_find_encoder_by_name(b'aac'):
        raise RuntimeError('locked AAC encoder was not built')
    record = {'aac_encoder': True, 'license': license_text, 'configuration': configuration,
              'compiled_hardware_encoders': encoders,
              'nv_codec_headers_recipe_sha256': sha256(nv_recipe_path),
              'nv_codec_headers_source': str(nv_source),
              'nv_codec_headers': nv_recipe['source_sha256'],
              'recipe_sha256': sha256(recipe_path), 'source_patch_sha256': sha256(patch),
              'source_directory': str(source), 'patched_source_directory': str(overlay),
              'installed_ffmpeg_vulkan_header_sha256': installed_header,
              'vulkan_headers': {str(path.relative_to(headers)): sha256(path)
                                 for name in ('vulkan', 'vk_video')
                                 for path in sorted((headers/name).glob('*.h'))},
              'libraries': {
                  name: hashlib.sha256((prefix/'lib'/name).read_bytes()).hexdigest()
                  for name in ('libavcodec.so.62', 'libavutil.so.60', 'libavformat.so.62', 'libswresample.so.6', 'libswscale.so.9')}}
    (prefix/'build-record.json').write_text(json.dumps(record, indent=2)+'\n')


if __name__ == '__main__':
    main()
