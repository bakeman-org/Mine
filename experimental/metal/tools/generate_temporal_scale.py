# SPDX-License-Identifier: MIT
"""Regenerate the Vulkan temporal scaler's checked-in SPIR-V."""
from pathlib import Path
import struct
import subprocess
import tempfile

src = Path(__file__).resolve().parents[1] / 'src'
with tempfile.TemporaryDirectory() as directory:
    raw = Path(directory) / 'temporal.spv'
    optimized = raw.with_name('optimized.spv')
    subprocess.run(['glslangValidator', '-V', '--target-env', 'vulkan1.1', '-Os',
                    str(src / 'temporal_scale.frag'), '-o', str(raw)], check=True)
    subprocess.run(['spirv-opt', '--strip-debug', '-O', str(raw), '-o', str(optimized)], check=True)
    subprocess.run(['spirv-val', '--target-env', 'vulkan1.1', str(optimized)], check=True)
    words = [word for word, in struct.iter_unpack('<I', optimized.read_bytes())]
lines = ['// SPDX-License-Identifier: MIT -- generated from temporal_scale.frag.',
         'static constexpr uint32_t temporal_scale_fragment[] = {']
for start in range(0, len(words), 8):
    lines.append('    ' + ', '.join(hex(word) for word in words[start:start + 8]) + ',')
(src / 'temporal_scale_spv.h').write_text('\n'.join(lines + ['};', '']))
