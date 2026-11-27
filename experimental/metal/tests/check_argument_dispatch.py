#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
import subprocess
import sys
import tempfile
from pathlib import Path

from fixture_builder import pack

def main():
    assembler, source, mine, runtime, probe, *entry = sys.argv[1:]
    bitcode = subprocess.check_output([assembler, source, '-o', '-'])
    with tempfile.TemporaryDirectory(prefix='mine-metal-arguments-') as work:
        library = Path(work) / 'argument_dispatch.metallib'
        library.write_bytes(pack([(name, 2, bitcode) for name in (entry or ['argument_dispatch'])]))
        return subprocess.run([mine, 'run', '--runtime', runtime, probe, library]).returncode

if __name__ == '__main__':
    sys.exit(main())
