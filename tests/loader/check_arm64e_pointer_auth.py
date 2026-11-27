#!/usr/bin/env python3
"""Run arm64e Mach-O guests through real chained fixups and instructions."""

import json
import os
from pathlib import Path
import struct
import subprocess
import sys
import tempfile


def run(command):
    subprocess.run(command, check=True, capture_output=True, text=True, timeout=20)


def link_fixture(executable, fmt, path):
    # The project's ld64.lld can link arm64e machine code, but does not emit
    # arm64e chained relocations. Add a documented on-disk fixup table to the
    # linked fixture with genuine segments, imports and compiled call sites.
    binary = bytearray(executable.read_bytes())
    magic, cpu, _, filetype, count, commands_size = struct.unpack_from("<6I", binary)
    assert (magic, cpu, filetype) == (0xFEEDFACF, 0x0100000C, 2)
    struct.pack_into("<I", binary, 8, 0x80000002)
    segments = []
    offset = 32
    for _ in range(count):
        command, size = struct.unpack_from("<II", binary, offset)
        if command == 0x19:  # LC_SEGMENT_64
            name, address, _, file_offset, _, _, _, section_count, _ = struct.unpack_from(
                "<16sQQQQIIII", binary, offset + 8)
            name = name.rstrip(b"\0")
            if name == b"__TEXT":
                base = address
            elif name == b"__LINKEDIT":
                linkedit_command = offset
                linkedit_file_offset = file_offset
            for index in range(section_count):
                section = offset + 72 + 80 * index
                section_name, _, section_address, section_size, section_offset = struct.unpack_from(
                    "<16s16sQQI", binary, section)
                if section_name.rstrip(b"\0") == b"__mine_auth":
                    assert section_size == 48
                    segment_index = len(segments)
                    segment_address = address
                    slots_offset = section_offset
                    slots_in_segment = section_address - address
            segments.append(name)
        elif command == 0x2:  # LC_SYMTAB
            symbol_offset, symbol_count, strings, _ = struct.unpack_from("<IIII", binary, offset + 8)
        offset += size

    symbols = {}
    for index in range(symbol_count):
        string_id, _, _, _, value = struct.unpack_from("<IBBHQ", binary, symbol_offset + 16 * index)
        name = binary[strings + string_id:binary.index(0, strings + string_id)]
        symbols[bytes(name)] = value

    authenticated, bound, address_diversity = 1 << 63, 1 << 62, 1 << 48
    plain_rebase = symbols[b"_arm64e_plain_data"]
    if fmt != 1:
        plain_rebase -= base
    slots = [
        authenticated | (symbols[b"_arm64e_local"] - base),
        authenticated | bound | address_diversity | (0x742D << 32),
        authenticated | (2 << 49) | address_diversity | (0x5135 << 32) |
        (symbols[b"_arm64e_local_data"] - base),
        plain_rebase,
        bound | ((-4 & 0x7FFFF) << 32) | 1,
        authenticated | bound | 2,
    ]
    for index, value in enumerate(slots):
        next_entry = index + 1 < len(slots)
        struct.pack_into("<Q", binary, slots_offset + 8 * index, value | (int(next_entry) << 51))

    # The fixture puts all six adjacent entries in one 16KiB page.
    assert 0 <= slots_in_segment <= 16384 - len(slots) * 8
    starts = struct.pack("<I", len(segments))
    starts += b"".join(struct.pack("<I", 4 + 4 * len(segments) if index == segment_index else 0)
                       for index in range(len(segments)))
    starts += struct.pack("<IHHQIHH", 24, 16384, fmt, segment_address - base, 0, 1, slots_in_segment)

    # One loaded dylib, independent inline and import addends with a net +4,
    # and an unresolved authenticated weak symbol that must remain null.
    names = b""
    imports = b""
    for name, weak, addend in [(b"_arm64e_shared", False, 0),
                               (b"_arm64e_shared_data", False, 8),
                               (b"_missing_weak", True, 0)]:
        imports += struct.pack("<Ii", 1 | (int(weak) << 8) | (len(names) << 9), addend)
        names += name + b"\0"

    starts_offset = 28
    imports_offset = starts_offset + len(starts)
    blob = struct.pack("<7I", 0, starts_offset, imports_offset, imports_offset + len(imports), 3, 2, 0)
    blob += starts + imports + names
    assert offset == 32 + commands_size
    assert binary[offset:offset + 16] == bytes(16)  # linker header padding
    binary += bytes(-len(binary) % 8)
    struct.pack_into("<IIII", binary, offset, 0x80000034, 16, len(binary), len(blob))
    struct.pack_into("<II", binary, 16, count + 1, commands_size + 16)
    binary += blob
    linkedit_size = len(binary) - linkedit_file_offset
    struct.pack_into("<Q", binary, linkedit_command + 32, (linkedit_size + 16383) & ~16383)
    struct.pack_into("<Q", binary, linkedit_command + 48, linkedit_size)
    path.write_bytes(binary)
    path.chmod(0o755)


def main():
    mine, runtime, clang, linker = sys.argv[1:]
    fixture = Path(__file__).parent / "guest" / "arm64e_pointer_auth.c"
    with tempfile.TemporaryDirectory(prefix="mine-arm64e-pointer-auth-") as temp:
        directory = Path(temp)
        main_object, shared_object = directory / "main.o", directory / "shared.o"
        library, unlinked = directory / "libpac-fixture.dylib", directory / "chain-base"
        compile_command = [clang, "-target", "arm64e-apple-macos15.6", "-O2", "-fno-stack-protector",
                           "-c", str(fixture)]
        link_command = [linker, "-arch", "arm64e", "-platform_version", "macos", "15.6", "15.6",
                        "-no_fixup_chains", "-no_adhoc_codesign"]
        run([*compile_command, "-o", str(main_object)])
        run([*compile_command, "-DMINE_AUTH_DEPENDENCY", "-o", str(shared_object)])
        run([*link_command, "-dylib", "-install_name", "@loader_path/" + library.name,
             str(shared_object), "-o", str(library)])
        run([*link_command, "-headerpad", "400", str(main_object), "-needed_library", str(library),
             "-o", str(unlinked)])

        for fmt in (1, 9, 12):
            executable = directory / f"chains-{fmt}"
            link_fixture(unlinked, fmt, executable)
            command = [mine, "run", "--runtime", runtime, str(executable)]
            for jit in ("0", "1"):
                env = dict(os.environ, MINE_ARM64_JIT=jit, MINE_ARM64_METRICS="1")
                result = subprocess.run(command, env=env, capture_output=True, text=True, timeout=15)
                assert result.returncode == 0, (fmt, jit, result.returncode, result.stdout, result.stderr)
                metrics = next(json.loads(line) for line in result.stderr.splitlines()
                               if line.startswith('{"event":"arm64_translation"'))
                assert bool(metrics["native_executions"]) == (jit == "1"), metrics
                print(f"chain format {fmt}, JIT {jit}, native executions {metrics['native_executions']}")

                if fmt != 9:
                    continue
                for mode in ("branch", "load"):
                    result = subprocess.run([*command, mode], env=env, capture_output=True, text=True, timeout=15)
                    assert result.returncode and "arm64_pointer_auth" in result.stderr and \
                           f"ARM64 {mode} authentication failed" in result.stderr, (jit, mode, result)
                    print(f"{mode} authentication rejects a changed code with JIT {jit}")


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as error:
        print(error.stderr, file=sys.stderr)
        raise
