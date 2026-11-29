#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Verify locked downloads, then optionally build official LLVM from source."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import time
import urllib.parse
import urllib.request
import zipfile

ROOT = Path(__file__).resolve().parents[1]
CACHE = ROOT / '.cache'

VERBOSE = False

# ============================================================================
# MIRROR_MAP  —— 这里是你手动添加镜像的地方
# ============================================================================
#
# key   = 组件名，即 third_party/sources.lock.json 里那个 "name" 字段
#         （例如 'libxml2', 'bzip2', 'llvm-toolchain', 'zlib' ...）
# value = URL 模板列表，按顺序尝试；先命中的那个用来下载
#
# 模板占位符：
#   {archive}  ->  item['archive']，例如 'libxml2-2.15.4.tar.xz'
#   {path}     ->  原始 URL 去掉 scheme+host 后的路径，
#                  例如 'sources/libxml2/2.15/libxml2-2.15.4.tar.xz'
#
# 重要：原始 URL（item['url']）会自动作为“最后一个 fallback”追加，
#       不需要写进这里。所以：
#         - 这里留空 / 不写某个组件  -> 直接用原始 URL
#         - 这里加了 URL              -> 先试 mirror，全失败再试原始 URL
#
# 例：
#   'libxml2': [
#       'https://mirrors.tuna.tsinghua.edu.cn/gnome/{path}',
#       'https://mirrors.ustc.edu.cn/gnome/{path}',
#   ],
#   'bzip2': [
#       'http://sourceware.org/pub/bzip2/{archive}',
#   ],
#
# 另外还支持运行期临时覆盖（优先级高于这里的 mirror）：
#   MINE_URL_LIBXML2=https://my.mirror/libxml2-2.15.4.tar.xz \
#       python3 tools/fetch_sources2.py libxml2 -v
#
MIRROR_MAP = {
    # 'libxml2': [...],
    # 'bzip2':   [...],
}
# ============================================================================

MIRROR_MAP = {
        "libxml2": [
            'https://download.gnome.org/sources/libxml2/2.15/libxml2-2.15.4.tar.xz'
        ],
        'sqlite': [
            'https://gstreamer.freedesktop.org/data/src/mirror/sqlite3/sqlite-amalgamation-3490100.zip'
        ],

}
def log(message):
    if VERBOSE:
        print(f'[fetch] {message}', file=sys.stderr)


def _human(n):
    if n < 1024:
        return f'{n} B'
    for unit in ('KiB', 'MiB', 'GiB', 'TiB'):
        n /= 1024.0
        if n < 1024:
            return f'{n:.1f} {unit}'
    return f'{n:.1f} PiB'


def _progress(label, done, total):
    if total:
        pct = 100.0 * done / total if total else 0.0
        line = f'{_human(done)} / {_human(total)} ({pct:5.1f}%)'
    else:
        line = f'{_human(done)} / ?'
    sys.stderr.write(f'\r[fetch] {label}: {line}\x1b[K')
    sys.stderr.flush()


def sha256(path):
    h = hashlib.sha256()
    with path.open('rb') as file:
        for chunk in iter(lambda: file.read(1024 * 1024), b''):
            h.update(chunk)
    return h.hexdigest()


def _candidate_urls(item):
    """Priority order: env override -> MIRROR_MAP -> original URL. Deduplicated."""
    original = item['url']
    parsed = urllib.parse.urlparse(original)
    path = parsed.path.lstrip('/')
    candidates = []

    env_key = 'MINE_URL_' + re.sub(r'[^A-Za-z0-9]', '_', item['name']).upper()
    if env_key in os.environ:
        candidates.append(os.environ[env_key])

    for template in MIRROR_MAP.get(item['name'], []):
        try:
            candidates.append(template.format(archive=item['archive'], path=path))
        except (KeyError, IndexError) as exc:
            log(f'mirror template unusable: {template!r}: {exc}')

    candidates.append(original)

    seen = set()
    unique = []
    for url in candidates:
        if url not in seen:
            seen.add(url)
            unique.append(url)
    return unique


def _download_curl(item, path, url):
    curl = shutil.which('curl')
    if not curl:
        raise RuntimeError('curl not found in PATH')
    log(f'curl-download: {url}')
    temporary = path.parent / (path.name + '.partial')
    temporary.unlink(missing_ok=True)
    try:
        cmd = [
            curl, '-fL', '--progress-bar',
            '--retry', '3', '--retry-delay', '2',
            '--retry-all-errors',
            '--connect-timeout', '30',
            '-o', str(temporary), url,
        ]
        log('curl: ' + ' '.join(cmd))
        subprocess.run(cmd, check=True)
        log(f'downloaded {temporary.stat().st_size} bytes; verifying sha256')
        if sha256(temporary) != item['sha256']:
            raise ValueError(f'checksum mismatch: {url}')
        log(f'sha256 ok; installing {path}')
        temporary.replace(path)
    finally:
        temporary.unlink(missing_ok=True)
    return path


def _download_urllib(item, path, url):
    log(f'urllib-download: {url}')
    request = urllib.request.Request(url, headers={'User-Agent': 'Mine-macos-source-fetch/0.1'})
    temporary = None
    progress_open = False
    try:
        with urllib.request.urlopen(request, timeout=60) as source, tempfile.NamedTemporaryFile(
                dir=path.parent, prefix=path.name + '.', suffix='.partial', delete=False) as dest:
            temporary = Path(dest.name)
            length = source.headers.get('Content-Length')
            total = int(length) if length and length.isdigit() else None
            done = 0
            next_emit_at = 0
            last_emit_t = 0.0
            progress_open = True
            _progress(item['name'], done, total)
            while chunk := source.read(1024 * 1024):
                dest.write(chunk)
                done += len(chunk)
                now = time.monotonic()
                if done >= next_emit_at or (now - last_emit_t) >= 1.0:
                    _progress(item['name'], done, total)
                    last_emit_t = now
                    next_emit_at = done + (max(total // 20, 1) if total else 16 * 1024 * 1024)
            _progress(item['name'], done, total)
            sys.stderr.write('\n')
            sys.stderr.flush()
            progress_open = False
        log(f'downloaded {done} bytes; verifying sha256')
        if sha256(temporary) != item['sha256']:
            raise ValueError(f'checksum mismatch: {url}')
        log(f'sha256 ok; installing {path}')
        temporary.replace(path)
    finally:
        if progress_open:
            sys.stderr.write('\n')
            sys.stderr.flush()
        if temporary is not None:
            temporary.unlink(missing_ok=True)
    return path


def _fetch_from(item, path, url):
    if not os.environ.get('MINE_FORCE_URLLIB') and shutil.which('curl'):
        return _download_curl(item, path, url)
    return _download_urllib(item, path, url)


def download(item):
    if not re.fullmatch(r'[a-f0-9]{64}', item['sha256']):
        raise ValueError('source must have a complete SHA-256')
    if 'vendored_input' in item:
        path = ROOT / item['vendored_input']
        log(f'vendored input: verifying {path}')
        if sha256(path) != item['sha256']:
            raise ValueError(f'vendored source checksum mismatch: {path}')
        log(f'vendored input ok: {path}')
        return path
    path = CACHE / 'downloads' / item['archive']
    path.parent.mkdir(parents=True, exist_ok=True)
    if path.exists():
        log(f'cache hit: {path} (verifying sha256)')
        if sha256(path) != item['sha256']:
            raise ValueError(f'cached archive checksum mismatch: {path}')
        log(f'cache hit verified: {path}')
        return path

    urls = _candidate_urls(item)
    last_error = None
    for index, url in enumerate(urls, start=1):
        log(f'attempt {index}/{len(urls)}: {url}')
        try:
            return _fetch_from(item, path, url)
        except KeyboardInterrupt:
            raise
        except Exception as exc:
            log(f'attempt {index} failed: {exc.__class__.__name__}: {exc}')
            last_error = exc
    raise RuntimeError(f'all {len(urls)} sources failed for {item["name"]}: {last_error}')


def apply_patches(source, patches):
    for item in patches:
        patch = ROOT / item['path']
        log(f'patch: verifying {patch}')
        if sha256(patch) != item['sha256']:
            raise ValueError(f'patch checksum mismatch: {patch}')
        if all(sha256(source / file['path']) == file['patched_sha256'] for file in item['files']):
            log(f'patch already applied; skipping {patch.name}')
            continue
        if not all(sha256(source / file['path']) == file['original_sha256'] for file in item['files']):
            raise ValueError(f'patch source does not match locked inputs: {patch}')
        log(f'patch: applying {patch.name} (p1, fuzz=0)')
        subprocess.run(['patch', '--batch', '--fuzz=0', '-p1', '-i', str(patch)], cwd=source, check=True)
        if not all(sha256(source / file['path']) == file['patched_sha256'] for file in item['files']):
            raise ValueError(f'patched source checksum mismatch: {patch}')
        log(f'patch applied and verified: {patch.name}')


def llvm(jobs):
    lock = json.loads((ROOT / 'third_party/sources.lock.json').read_text())
    item = next(c for c in lock['components'] if c['name'] == 'llvm-toolchain')
    recipe = json.loads((ROOT / item['recipe']).read_text())
    log(f'llvm-toolchain recipe: {item["recipe"]}')
    archive = download(item)
    parent = CACHE / 'sources'
    source = parent / item['source_directory']
    log(f'source directory: {source}')
    if not all((source / file).is_file() for file in recipe['required_source_files']):
        log('required build inputs missing; extracting from archive')
        parent.mkdir(parents=True, exist_ok=True)
        with tarfile.open(archive) as tar:
            selected = []
            for member in tar.getmembers():
                parts = Path(member.name).parts
                if len(parts) > 1 and parts[0] == item['source_directory'] and (parts[1] in recipe['extract_directories'] or parts[1] == 'LICENSE.TXT'):
                    selected.append(member)
            log(f'extracting {len(selected)} archive members into {parent}')
            tar.extractall(parent, members=selected, filter='data')
        if not all((source / file).is_file() for file in recipe['required_source_files']):
            raise ValueError('locked LLVM archive is missing required build inputs')
        log('extraction complete; required build inputs present')
    else:
        log('required build inputs already present; skipping extraction')
    apply_patches(source, item['patches'])
    out = CACHE / 'llvm-build'
    configure = ['cmake', '-S', str(source / recipe['source_subdirectory']), '-B', str(out), '-G', 'Ninja',
                 *[f'-D{k}={v}' for k, v in recipe['cmake'].items()]]
    log('cmake configure: ' + ' '.join(configure))
    subprocess.run(configure, check=True)
    build = ['cmake', '--build', str(out), '--target', *recipe['targets'], '-j', str(jobs)]
    log('cmake build: ' + ' '.join(build))
    subprocess.run(build, check=True)
    manifest = out / 'bin/mine-toolchain.json'
    log(f'writing manifest: {manifest}')
    manifest.write_text(json.dumps({
        'component': item, 'recipe_sha256': sha256(ROOT / item['recipe']),
        'outputs': [{'path': name, 'sha256': sha256(out / name)} for name in item['outputs']],
    }, indent=2) + '\n')
    log(f'llvm toolchain built at {out}')
    return out


def vlc():
    item = json.loads((ROOT / 'tests/integration/apps.lock.json').read_text())['applications'][0]
    archive = download(item)
    dest = CACHE / 'vlc'
    bundle = dest / item['extracted_bundle']
    if not bundle.exists():
        log(f'extracting {archive} -> {dest}')
        subprocess.run(['7z', 'x', '-y', f'-o{dest}', str(archive)], check=True)
        log(f'extraction complete: {bundle}')
    else:
        log(f'bundle already extracted: {bundle}')
    return bundle


def _extract_verified(archive, source, required, prefixes, description):
    log(f'{description}: extracting selected entries into {source.parent}')
    with tarfile.open(archive) as tar:
        entries = [member for member in tar.getmembers()
                   if any(member.name.startswith(prefix) for prefix in prefixes)]
        log(f'{description}: {len(entries)} selected entries')
        tar.extractall(source.parent, members=entries, filter='data')
    if not all((source / file).is_file() for file in required):
        raise RuntimeError(f'incomplete official {description} archive')
    log(f'{description}: verified all {len(required)} required files present')
    return source


def apple_libc():
    lock = json.loads((ROOT / 'third_party/sources.lock.json').read_text())
    item = next(c for c in lock['components'] if c['name'] == 'apple-libc-error-messages')
    recipe = json.loads((ROOT / item['recipe']).read_text())
    archive = download(item)
    source = CACHE / 'sources' / item['source_directory']
    with tarfile.open(archive) as tar:
        entries = [member for member in tar.getmembers()
                   if member.name.startswith(item['source_directory'] + '/')
                   and member.name.partition('/')[2] in recipe['required_source_files']]
        log(f'apple-libc: extracting {len(entries)} error-table files into {source.parent}')
        tar.extractall(source.parent, members=entries, filter='data')
    if not all((source / file).is_file() for file in recipe['required_source_files']):
        raise RuntimeError('incomplete official Apple Libc error-table archive')
    log('apple-libc: verified required error-table files')
    return source


def blocks():
    lock = json.loads((ROOT / 'third_party/sources.lock.json').read_text())
    item = next(c for c in lock['components'] if c['name'] == 'swift-blocks-runtime')
    recipe = json.loads((ROOT / item['recipe']).read_text())
    archive = download(item)
    source = CACHE / 'sources' / item['source_directory']
    with tarfile.open(archive) as tar:
        entries = [member for member in tar.getmembers()
                   if member.name.startswith(item['source_directory'] + '/')
                   and member.name.partition('/')[2] in recipe['required_source_files']]
        log(f'blocks: extracting {len(entries)} runtime files into {source.parent}')
        tar.extractall(source.parent, members=entries, filter='data')
    if not all((source / file).is_file() for file in recipe['required_source_files']):
        raise RuntimeError('incomplete official Swift Blocks runtime archive')
    log('blocks: verified required runtime files')
    return source


def objc_trampolines():
    lock = json.loads((ROOT / 'third_party/sources.lock.json').read_text())
    item = next(c for c in lock['components'] if c['name'] == 'apple-objc-trampolines')
    recipe = json.loads((ROOT / item['recipe']).read_text())
    archive = download(item)
    source = CACHE / 'sources' / item['source_directory']
    with tarfile.open(archive) as tar:
        entries = [member for member in tar.getmembers()
                   if member.name.startswith(item['source_directory'] + '/')
                   and member.name.partition('/')[2] in recipe['required_source_files']]
        log(f'objc-trampolines: extracting {len(entries)} trampoline files into {source.parent}')
        tar.extractall(source.parent, members=entries, filter='data')
    if not all((source / file).is_file() for file in recipe['required_source_files']):
        raise RuntimeError('incomplete official objc4 trampoline archive')
    log('objc-trampolines: verified required trampoline files')
    return source


def dispatch():
    lock = json.loads((ROOT / 'third_party/sources.lock.json').read_text())
    item = next(c for c in lock['components'] if c['name'] == 'swift-libdispatch')
    recipe = json.loads((ROOT / item['recipe']).read_text())
    archive = download(item)
    source = CACHE / 'sources' / item['source_directory']
    with tarfile.open(archive) as tar:
        entries = [member for member in tar.getmembers()
                   if len(Path(member.name).parts) > 1
                   and Path(member.name).parts[0] == item['source_directory']
                   and (Path(member.name).parts[1] in recipe['extract_directories']
                        or Path(member.name).parts[1] == 'LICENSE')]
        log(f'dispatch: extracting {len(entries)} entries into {source.parent}')
        tar.extractall(source.parent, members=entries, filter='data')
    if not all((source / file).is_file() for file in recipe['required_source_files']):
        raise RuntimeError('incomplete official Swift libdispatch archive')
    log('dispatch: verified required libdispatch files')
    return source


def objc4():
    lock = json.loads((ROOT / 'third_party/sources.lock.json').read_text())
    paths = []
    for name in ('apple-dyld-objc-header', 'apple-objc4'):
        item = next(c for c in lock['components'] if c['name'] == name)
        recipe = json.loads((ROOT / item['recipe']).read_text())
        source = CACHE / 'sources' / item['source_directory']
        log(f'objc4: extracting {name} into {source.parent}')
        with tarfile.open(download(item)) as tar:
            entries = [member for member in tar.getmembers()
                       if len(Path(member.name).parts) > 1
                       and Path(member.name).parts[0] == item['source_directory']
                       and (member.name.partition('/')[2] in recipe['required_source_files']
                            or Path(member.name).parts[1] in recipe.get('extract_directories', []))]
            log(f'objc4: {name}: {len(entries)} selected entries')
            tar.extractall(source.parent, members=entries, filter='data')
        if not all((source / file).is_file() for file in recipe['required_source_files']):
            raise RuntimeError('incomplete official source archive: ' + name)
        log(f'objc4: {name} verified')
        paths.append(str(source))
    return '\n'.join(paths)


def portable_runtime(name):
    lock = json.loads((ROOT / 'third_party/sources.lock.json').read_text())
    item = next(c for c in lock['components'] if c['name'] == name)
    recipe = json.loads((ROOT / item['recipe']).read_text())
    archive = download(item)
    source = CACHE / 'sources' / item['source_directory']
    if item.get('archive_format') == 'zip':
        source.mkdir(parents=True, exist_ok=True)
        log(f'{name}: reading {len(recipe["required_source_files"])} locked ZIP entries')
        with zipfile.ZipFile(archive) as zipped:
            for name_in_zip in recipe['required_source_files']:
                data = zipped.read(item['source_directory'] + '/' + name_in_zip)
                expected = recipe['source_sha256'][name_in_zip]
                if hashlib.sha256(data).hexdigest() != expected:
                    raise ValueError('locked ZIP source checksum mismatch: ' + name_in_zip)
                (source / name_in_zip).write_bytes(data)
                log(f'{name}: wrote and verified {name_in_zip}')
    else:
        with tarfile.open(archive) as tar:
            selected = [member for member in tar.getmembers()
                        if len(Path(member.name).parts) > 1
                        and Path(member.name).parts[0] == item['source_directory']
                        and (recipe.get('full_archive') or Path(member.name).parts[1] in recipe['extract_directories']
                             or member.name.partition('/')[2] in recipe['required_source_files'])]
            log(f'{name}: extracting {len(selected)} archive entries into {source.parent}')
            tar.extractall(source.parent, members=selected, filter='data')
    if not all((source / file).is_file() for file in recipe['required_source_files']):
        raise RuntimeError('incomplete official source archive: ' + name)
    log(f'{name}: verified required source files')
    return source


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('component', choices=['llvm', 'apple-libc', 'blocks', 'dispatch', 'objc-trampolines', 'objc4', 'openlibm', 'bzip2', 'zlib', 'lzfse', 'apfs-fuse', 'cups', 'quirc', 'expat', 'libxml2', 'sqlite', 'lcms2', 'xar', 'icu', 'text', 'network', 'graphics', 'ffmpeg-video', 'nv-codec-headers', 'soundanalysis', 'vision-detector', 'vlc', 'verify'])
    parser.add_argument('--jobs', type=int, default=4)
    parser.add_argument('-v', '--verbose', action='store_true',
                        help='print progress and checksum logging to stderr')
    args = parser.parse_args()

    global VERBOSE
    VERBOSE = args.verbose
    log(f'root={ROOT}')
    log(f'cache={CACHE}')
    log(f'component={args.component} jobs={args.jobs}')

    if args.component == 'llvm':
        print(llvm(args.jobs))
    elif args.component == 'soundanalysis':
        log('loading sound classifier input fetcher')
        from prepare_sound_classifier import fetch_inputs
        print(fetch_inputs(ROOT, download))
    elif args.component == 'vision-detector':
        log('loading vision detector recipe')
        from prepare_vision_detector import recipe_for
        print(download(recipe_for(ROOT)))
    elif args.component == 'vlc':
        print(vlc())
    elif args.component == 'apple-libc':
        print(apple_libc())
    elif args.component == 'blocks':
        print(blocks())
    elif args.component == 'dispatch':
        print(dispatch())
    elif args.component == 'objc-trampolines':
        print(objc_trampolines())
    elif args.component == 'objc4':
        print(objc4())
    elif args.component == 'ffmpeg-video':
        print(portable_runtime('nv-codec-headers'))
        print(portable_runtime('ffmpeg-video'))
    elif args.component in ('openlibm', 'bzip2', 'zlib', 'lzfse', 'apfs-fuse', 'cups', 'quirc', 'expat', 'libxml2', 'sqlite', 'lcms2', 'xar', 'nv-codec-headers'):
        print(portable_runtime(args.component))
    elif args.component == 'icu':
        print(portable_runtime('apple-icu'))
    elif args.component == 'text':
        for name in ('freetype', 'harfbuzz'):
            print(portable_runtime(name))
    elif args.component == 'graphics':
        print(portable_runtime('poppler'))
        print(portable_runtime('lcms2'))
        print(download(next(c for c in json.loads((ROOT/'third_party/sources.lock.json').read_text())['components'] if c['name']=='stb-image')))
    elif args.component == 'network':
        for name in ('curl', 'mbedtls'):
            print(portable_runtime(name))
    else:
        for item in json.loads((ROOT / 'third_party/sources.lock.json').read_text())['components']:
            log(f'verify: {item["name"]}')
            print(download(item))


if __name__ == '__main__':
    main()
