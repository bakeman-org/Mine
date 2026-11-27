# SPDX-License-Identifier: MIT
"""Build CUPS' portable client implementation for Mine's Darwin guests."""
import json
import re
import subprocess


def regex_inputs(root, llvm):
    source = llvm / 'llvm/lib/Support'
    paths = [source / (name + '.c') for name in ('regcomp', 'regexec', 'regerror', 'regfree')]
    flags = ['-I', llvm / 'llvm/include', '-I', root / '.cache/llvm-build/include',
             '-Dllvm_regcomp=regcomp', '-Dllvm_regfree=regfree', '-Dllvm_regerror=regerror',
             '-Dllvm_regexec=regexec', '-Dllvm_strlcpy=strlcpy', '-Wno-macro-redefined']
    return paths, flags


def _write(path, contents):
    if not path.exists() or path.read_bytes() != contents:
        path.write_bytes(contents)


def cups_inputs(root, build, tls, zlib):
    recipe = json.loads((root / 'third_party/recipes/cups.json').read_text())
    source = root / '.cache/sources' / ('cups-' + recipe['version'])
    config = build / 'cups-config'
    config.mkdir(parents=True, exist_ok=True)
    if not (source / 'cups/dest.c').exists():
        raise RuntimeError('Fetch the locked CUPS client sources with tools/fetch_sources.py cups')
    text = (source / 'config.h.in').read_text()
    for name in recipe['configuration']:
        text = re.sub('(?m)^#undef ' + name + '$', '#define ' + name + ' 1', text)
    text = text.replace('#undef CUPS_DEFAULT_DOMAINSOCKET', '#define CUPS_DEFAULT_DOMAINSOCKET "/run/cups/cups.sock"')
    text = re.sub(r'(?m)^#define CUPS_SVERSION.*$', '#define CUPS_SVERSION "CUPS/' + recipe['version'] + '"', text)
    _write(config / 'config.h', text.encode())
    # Upstream 2.4.20 also retains the local queue list in its Unix-socket-only
    # enumerator. Apply the two missing fields until the next upstream release.
    _write(config / 'dest.c', (source / 'cups/dest.c').read_bytes())
    patch = root / 'third_party/patches/cups-no-dnssd-queues.patch'
    result = subprocess.run(['patch', '-s', '--batch', '--fuzz=0', '-o', '-', str(config/'dest.c'), str(patch)],
                            check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE).stdout
    _write(config / 'dest-patched.c', result)
    glue = root / 'src/runtime/cups'
    flags = ['-U__APPLE__', '-D_SOCKLEN_T', '-I', config, '-I', source, '-I', source/'cups',
             '-I', zlib, '-include', 'sys/select.h', '-Wno-deprecated-non-prototype',
             '-I', root/'src/runtime/curl', '-I', tls/'include', '-DMBEDTLS_CONFIG_FILE="mbedtls_config_guest.h"']
    sources = [config / 'dest-patched.c' if name=='cups/dest.c' else source/name for name in recipe['sources']]
    sources.append(glue / 'tls.c')
    return sources, flags
