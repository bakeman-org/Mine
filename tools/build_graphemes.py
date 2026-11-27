# SPDX-License-Identifier: MIT
"""Build compact Unicode grapheme properties from the checked, pinned UCD files."""
import hashlib
import json
from pathlib import Path
import tempfile

GCB = ('Other', 'CR', 'LF', 'Control', 'Extend', 'ZWJ', 'Regional_Indicator',
       'Prepend', 'SpacingMark', 'L', 'V', 'T', 'LV', 'LVT')

def generate(root: Path, build: Path):
    recipe = json.loads((root/'third_party/recipes/unicode-graphemes.json').read_text())
    directory = root/'third_party/unicode-graphemes'
    props = bytearray(0x110000)
    for item in recipe['inputs']:
        data = (directory/item['file']).read_bytes()
        if hashlib.sha256(data).hexdigest() != item['sha256']:
            raise ValueError(f"Unicode input differs from its lock: {item['file']}")
        if item['file'] == 'GraphemeBreakTest.txt':
            continue
        for line in data.decode().splitlines():
            fields = [p.strip() for p in line.partition('#')[0].split(';')]
            if len(fields) < 2:
                continue
            if item['file'] == 'GraphemeBreakProperty.txt':
                if fields[1] in ('LV', 'LVT'):
                    continue  # Hangul syllables use the arithmetic rule in the reader.
                flag = GCB.index(fields[1])
            elif fields[1] == 'Extended_Pictographic':
                flag = 16
            elif fields[1] == 'InCB':
                flag = {'Consonant': 32, 'Linker': 64, 'Extend': 96}[fields[2]]
            else:
                continue
            bounds = fields[0].split('..')
            lo, hi = int(bounds[0],16), int(bounds[-1],16)
            for i in range(lo,hi+1):
                props[i] |= flag
    lines = ['// Generated from Unicode '+recipe['version']+' by Mine. See third_party/licenses/Unicode.txt.',
             '#pragma once', '#include <stdint.h>', 'namespace mine::text {',
             'enum GraphemeClass : uint8_t { '+', '.join(GCB)+' };',
             'struct PropertyRange { uint32_t first, last; uint8_t flags; };',
             'inline constexpr PropertyRange properties[] = {']
    start = 0
    for i in range(1, len(props)+1):
        if i == len(props) or props[i] != props[start]:
            if props[start]:
                lines.append(f'    {{0x{start:X}, 0x{i-1:X}, {props[start]}}},')
            start = i
    dest = build/'framework-tables'
    dest.mkdir(parents=True, exist_ok=True)
    target=dest/'MineGraphemeProperties.hpp'
    content='\n'.join(lines+['};','}'])+'\n'
    if not target.exists() or target.read_text()!=content:
        # Native and guest builds consume the same locked data. Publish a whole
        # header and leave its timestamp alone when the content is unchanged.
        with tempfile.NamedTemporaryFile(mode='w', dir=dest, delete=False) as output:
            output.write(content)
            temporary=Path(output.name)
        temporary.replace(target)

if __name__=='__main__':
    import argparse
    parser=argparse.ArgumentParser()
    parser.add_argument('--root',type=Path,required=True)
    parser.add_argument('--build',type=Path,required=True)
    args=parser.parse_args()
    generate(args.root.resolve(),args.build.resolve())
