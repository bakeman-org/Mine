#!/usr/bin/env python3
"""Verify the Metal binary archive in independent guest processes."""
import os
from pathlib import Path
import struct
import subprocess
import sys
import tempfile


def main():
    mine, runtime, probe = map(Path, sys.argv[1:4])
    arch = sys.argv[4] if len(sys.argv) > 4 else 'x86_64'
    env = dict(os.environ, MINE_VULKAN_PIPELINE_CACHE='0',
               MESA_SHADER_CACHE_DISABLE='true', __GL_SHADER_DISK_CACHE='0')
    with tempfile.TemporaryDirectory(prefix='mine-metal-archive-') as directory:
        archive = Path(directory) / 'pipelines.bin'

        def run(mode, path=archive):
            return subprocess.run(
                [mine, 'run', '--arch', arch, '--runtime', runtime, probe, mode, path],
                env=env, timeout=20, check=False,
            ).returncode

        status = run('write')
        if status:
            return status
        data = archive.read_bytes()
        _, _, count, cache_size = struct.unpack_from('<8sIII', data)
        assert count == 2 and cache_size > 32
        assert len(data) == 52 + count * 33 + cache_size
        print(f'Archive contains {count} pipeline identities and {cache_size} bytes of vendor cache.', flush=True)
        status = run('read')
        if status:
            return status
        damaged = archive.with_suffix('.damaged')
        damaged.write_bytes(data[:-1] + bytes([data[-1] ^ 1]))
        return run('invalid', damaged)


if __name__ == '__main__':
    sys.exit(main())
