# SPDX-License-Identifier: MIT
"""Replace the local fixture's LC_MAIN with the older AMD64 process-entry command."""
import struct
import sys
from pathlib import Path


def legacy_image(data):
    image = bytearray(data)
    count, size = struct.unpack_from('<II', image, 16)
    end = 32 + size
    pos = 32
    main = text = first_section = None
    for _ in range(count):
        kind, length = struct.unpack_from('<II', image, pos)
        if kind == 0x19 and image[pos + 8:pos + 24].rstrip(b'\0') == b'__TEXT':
            text, _, fileoff = struct.unpack_from('<QQQ', image, pos + 24)
            assert fileoff == 0
            first_section = struct.unpack_from('<I', image, pos + 72 + 48)[0]
        if kind == 0x80000028:
            main = pos
            entry = struct.unpack_from('<Q', image, pos + 8)[0]
            assert length == 24
        pos += length
    assert main is not None and text is not None and end + 160 <= first_section
    registers = [0] * 21
    registers[16] = text + entry
    state = struct.pack('<IIII21Q', 5, 184, 4, 42, *registers)
    image[main:end + 160] = state + image[main + 24:end]
    struct.pack_into('<I', image, 20, size + 160)
    return image

if __name__ == '__main__':
    template, output = map(Path, sys.argv[1:])
    output.write_bytes(legacy_image(template.read_bytes()))
    output.chmod(template.stat().st_mode & 0o777)
