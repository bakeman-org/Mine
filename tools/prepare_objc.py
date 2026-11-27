#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Build-copy preparation and objc4's initializer-section postprocessing.

The section transformations follow the pinned upstream markgc.cpp. Only the
newly linked runtime is passed here; application binaries are never rewritten.
"""
import shutil
import struct
from fetch_sources import apply_patches


def prepare_objc(source, dyld_source, output, headers, component, recipe, dyld_recipe):
    for root, files in ((source, recipe['required_source_files']),
                        (dyld_source, dyld_recipe['required_source_files'])):
        if not all((root / file).is_file() for file in files):
            raise RuntimeError('missing official objc4 inputs; run tools/fetch_sources.py objc4')
    output.mkdir(parents=True, exist_ok=True)
    for directory in recipe['extract_directories']:
        shutil.copytree(source / directory, output / directory, dirs_exist_ok=True)
    for name in ('APPLE_LICENSE', 'markgc.cpp', 'unexported_symbols'):
        shutil.copyfile(source / name, output / name)
    apply_patches(output, component['patches'])
    (headers / 'objc').mkdir(parents=True, exist_ok=True)
    # The runtime's private includes use <objc/...> as well as quoted headers.
    for file in (output / 'runtime').glob('*.h'):
        shutil.copyfile(file, headers / 'objc' / file.name)
    shutil.copyfile(dyld_source / dyld_recipe['header'], headers / 'objc-shared-cache.h')
    return output


def rewrite_initializer_sections(path):
    data = bytearray(path.read_bytes())
    if len(data) < 32:
        raise ValueError('objc4 output has no Mach-O header')
    magic, cpu, _, kind, count, command_size = struct.unpack_from('<6I', data)
    if magic != 0xfeedfacf or kind != 6 or cpu not in (0x1000007, 0x100000c):
        raise ValueError('expected an x86_64 or ARM64 Mach-O objc4 dylib')
    position, end = 32, 32 + command_size
    if end > len(data):
        raise ValueError('truncated objc4 load commands')
    changes = []
    for _ in range(count):
        if position + 8 > end:
            raise ValueError('truncated objc4 load command')
        command, size = struct.unpack_from('<II', data, position)
        if size < 8 or position + size > end:
            raise ValueError('invalid objc4 load command size')
        if command == 0x19:  # LC_SEGMENT_64
            if size < 72:
                raise ValueError('truncated objc4 segment')
            sections = struct.unpack_from('<I', data, position + 64)[0]
            if 72 + 80 * sections > size:
                raise ValueError('truncated objc4 section table')
            for index in range(sections):
                offset = position + 72 + 80 * index
                name = bytes(data[offset:offset + 16]).rstrip(b'\0')
                segment = bytes(data[offset + 16:offset + 32]).rstrip(b'\0')
                replacement = None
                if segment.startswith(b'__DATA') and name in (b'__mod_init_func', b'__mod_term_func'):
                    replacement = name.replace(b'__mod_', b'__objc_')
                elif segment.startswith(b'__TEXT') and name == b'__init_offsets':
                    replacement = b'__objc_init_offs'
                if replacement:
                    flags = struct.unpack_from('<I', data, offset + 64)[0]
                    data[offset:offset + 16] = replacement.ljust(16, b'\0')
                    struct.pack_into('<I', data, offset + 64, flags & ~255)
                    changes.append({'segment': segment.decode(), 'from': name.decode(),
                                    'to': replacement.decode(), 'original_flags': flags,
                                    'flags': flags & ~255})
        position += size
    if position != end or not any(c['to'] in ('__objc_init_func', '__objc_init_offs') for c in changes):
        raise ValueError('objc4 initializer sections do not match the locked build profile')
    temporary = path.with_name(path.name + '.initializers.tmp')
    temporary.write_bytes(data)
    shutil.copymode(path, temporary)
    temporary.replace(path)
    return changes
