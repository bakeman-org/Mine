#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""check_font_fallback.py MINE RUNTIME GUEST_PROBE NOTO_SANS_TTF NOTO_CJK_TTC

Use installed OFL Noto files through a process-private Fontconfig configuration.
No font data is copied or distributed. Missing fixture fonts produce exit 77.
"""
import os
from pathlib import Path
import subprocess
import sys
import tempfile
from xml.sax.saxutils import escape


def main():
    if len(sys.argv) != 6:
        raise SystemExit(__doc__)
    mine, runtime, probe, latin, cjk = (Path(p).resolve() for p in sys.argv[1:])
    if not latin.is_file() or not cjk.is_file():
        return 77
    with tempfile.TemporaryDirectory(prefix="mine-font-fallback-") as directory:
        config = Path(directory) / "fonts.conf"
        fonts = Path(directory) / 'fonts'
        fonts.mkdir()
        (fonts / 'NotoSans.ttf').symlink_to(latin)
        (fonts / 'NotoCJK.ttc').symlink_to(cjk)
        config.write_text('<fontconfig><dir>' + escape(str(fonts)) + '</dir><cachedir>' +
                          escape(directory) + '/cache</cachedir></fontconfig>')
        result = subprocess.run([str(mine), 'run', str(probe)], timeout=20,
                                env=dict(os.environ, FONTCONFIG_FILE=str(config), MINE_RUNTIME=str(runtime)),
                                capture_output=True, text=True)
        if result.returncode == 77:
            return 77
        if result.returncode or result.stdout != 'font-fallback:guest mixed text glyph owners clusters measured width and 1x2x pixels\n':
            raise RuntimeError(result.stdout + result.stderr)
        print(result.stdout, end='')
    return 0


if __name__ == '__main__':
    sys.exit(main())
