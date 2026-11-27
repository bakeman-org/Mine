# SPDX-License-Identifier: MIT
"""Regenerate Mine's typed half, binary, and layout tensor SPIR-V variants."""
from pathlib import Path
import struct
import subprocess
import tempfile

src = Path(__file__).resolve().parent.parent / 'src'
variants = {
    '16_to_32': ['INPUT_HALF', 'CAST_ONLY'],
    '32_to_16': ['OUTPUT_HALF', 'CAST_ONLY'],
    '16_to_16': ['INPUT_HALF', 'OUTPUT_HALF'],
    '32_binary': ['BINARY_ONLY'],
    '16_binary': ['INPUT_HALF', 'OUTPUT_HALF', 'BINARY_ONLY'],
    '32_rearrange': ['REARRANGE_ONLY'],
    '16_rearrange': ['INPUT_HALF', 'OUTPUT_HALF', 'REARRANGE_ONLY'],
    '32_matmul': ['BINARY_ONLY', 'MATMUL'],
    '16_matmul': ['INPUT_HALF', 'OUTPUT_HALF', 'BINARY_ONLY', 'MATMUL'],
}
modes = ('DenormPreserve', 'SignedZeroInfNanPreserve', 'RoundingModeRTE')

def add_float_controls(assembly):
    lines = assembly.splitlines()
    caps = [i for i, line in enumerate(lines) if line.strip().startswith('OpCapability ')]
    assert any(lines[i].strip()=='OpCapability Shader' for i in caps)
    lines[caps[-1]+1:caps[-1]+1] = [f'OpCapability {mode}' for mode in modes] + [
        'OpExtension "SPV_KHR_float_controls"']
    entry_modes = [i for i, line in enumerate(lines) if line.strip().startswith('OpExecutionMode ')]
    entry = lines[entry_modes[0]].split()[1]
    lines[entry_modes[-1]+1:entry_modes[-1]+1] = [
        f'OpExecutionMode {entry} {mode} {width}' for mode in modes for width in (16,32)]
    return '\n'.join(lines)+'\n'

header = ['// SPDX-License-Identifier: MIT -- generated from own tensor.comp.']
with tempfile.TemporaryDirectory() as tmp:
    work = Path(tmp)
    for name, macros in variants.items():
        raw, text, final = (work/f'{name}.{suffix}' for suffix in ('raw.spv','spvasm','spv'))
        subprocess.run(['glslangValidator','-V','--target-env','vulkan1.1','-S','comp',
                        *(f'-DMINE_TENSOR_{macro}=1' for macro in macros),
                        str(src/'tensor.comp'),'-o',str(raw)],check=True)
        if 'REARRANGE_ONLY' not in macros and ('INPUT_HALF' in macros or 'OUTPUT_HALF' in macros):
            assembly=subprocess.check_output(['spirv-dis',str(raw)],text=True)
            text.write_text(add_float_controls(assembly))
            subprocess.run(['spirv-as','--target-env','spv1.3',str(text),'-o',str(final)],check=True)
        else:
            final=raw
        subprocess.run(['spirv-val','--target-env','vulkan1.1',str(final)],check=True)
        words=tuple(word for word, in struct.iter_unpack('<I',final.read_bytes()))
        header.append(f'static const uint32_t mps_tensor_{name}[]={{')
        for i in range(0,len(words),8):
            header.append(' '+','.join(hex(word) for word in words[i:i+8])+',')
        header.append('};')
(src/'tensor_half_spv.h').write_text('\n'.join(header)+'\n')
