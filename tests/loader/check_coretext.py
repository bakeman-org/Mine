#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Run CoreText font/layout contracts with installed OFL fonts and private state."""
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
from xml.sax.saxutils import escape


def main():
    if len(sys.argv) != 9:
        raise SystemExit('check_coretext.py MINE RUNTIME FONT_PROBE LAYOUT_PROBE LATIN CJK ARABIC VARIABLE')
    mine, runtime, font_probe, layout_probe, latin, cjk, arabic, variable = map(lambda s: Path(s).resolve(), sys.argv[1:])
    if any(not p.is_file() for p in (latin, cjk, arabic, variable)):
        return 77
    with tempfile.TemporaryDirectory(prefix='mine-coretext-') as folder:
        root = Path(folder)
        env = dict(os.environ, MINE_RUNTIME=str(runtime))
        for key in ('HOME', 'XDG_CONFIG_HOME', 'XDG_DATA_HOME', 'XDG_CACHE_HOME', 'XDG_STATE_HOME', 'TMPDIR'):
            path = root / key.lower()
            path.mkdir()
            env[key] = str(path)
        config = root / 'fonts.conf'
        directories = sorted({p.parent for p in (latin, cjk, arabic, variable)})
        config.write_text('<fontconfig>' + ''.join('<dir>' + escape(str(p)) + '</dir>' for p in directories) +
                          '<cachedir>' + escape(str(root / 'cache')) + '</cachedir></fontconfig>')
        env['FONTCONFIG_FILE'] = str(config)
        for probe, args, output in ((font_probe, (latin, cjk, variable), 'coretext-fonts'),
                                    (layout_probe, (latin, cjk, arabic), 'coretext-layout')):
            result = subprocess.run([str(mine), 'run', str(probe), *map(str, args)],
                                    env=env, capture_output=True, text=True, timeout=20)
            if result.returncode or result.stderr or not re.match(r'^' + output + r': [1-9][0-9]* checks;', result.stdout):
                raise RuntimeError(str(probe) + '\n' + result.stdout + result.stderr)
            print(result.stdout, end='')
    return 0


if __name__ == '__main__':
    sys.exit(main())
