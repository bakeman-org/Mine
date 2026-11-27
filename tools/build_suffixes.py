# SPDX-License-Identifier: MIT
"""Compile the locked Public Suffix List into the guest cookie implementation."""
import hashlib
import json
from pathlib import Path

def generate(root: Path,build: Path):
    lock = json.loads((root/'third_party/recipes/public-suffix-list.json').read_text())
    data = (root/lock['input']).read_bytes()
    if hashlib.sha256(data).hexdigest() != lock['sha256']:
        raise ValueError('Public Suffix List input differs from lock')
    rules = sorted(line.strip() for line in data.decode().splitlines()
                   if line.strip() and not line.startswith('//'))
    dest = build/'framework-tables'
    dest.mkdir(exist_ok=True)
    content = ['// Generated from the locked publicsuffix.org list. See third_party/licenses/PublicSuffix.txt.',
               '#pragma once', '#include <string_view>', 'namespace mine::cookies {',
               'inline constexpr std::string_view suffixRules[] = {']
    content.extend('    '+json.dumps(rule,ensure_ascii=False)+',' for rule in rules)
    (dest/'MineSuffixRules.hpp').write_text('\n'.join(content+['};','}'])+'\n')
