#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Run genuine cmap/CF ownership checks with a private installed-font config."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile
from xml.sax.saxutils import escape

def main():
    mine,runtime,probe,latin,cjk=map(lambda s:Path(s).resolve(),sys.argv[1:])
    if any(not f.is_file() for f in (latin,cjk)):return 77
    with tempfile.TemporaryDirectory(prefix='mine-character-set-') as folder:
        root=Path(folder);env=dict(os.environ,MINE_RUNTIME=str(runtime))
        for key in ('HOME','XDG_CONFIG_HOME','XDG_DATA_HOME','XDG_CACHE_HOME','XDG_STATE_HOME','TMPDIR'):
            path=root/key.lower();path.mkdir();env[key]=str(path)
        config=root/'fonts.conf';config.write_text('<fontconfig>'+''.join('<dir>'+escape(str(f))+'</dir>'for f in sorted({latin.parent,cjk.parent}))+'<cachedir>'+escape(str(root/'cache'))+'</cachedir></fontconfig>');env['FONTCONFIG_FILE']=str(config)
        q=subprocess.run([str(mine),'run',str(probe),str(latin),str(cjk)],env=env,capture_output=True,text=True,timeout=20)
        if q.returncode or q.stderr or q.stdout!='coretext-character-set:real cmap coverage copies lifetime collection duplicates UTF32 and ICU membership\n':raise RuntimeError(q.stdout+q.stderr)
        print(q.stdout,end='')
    return 0
if __name__=='__main__':sys.exit(main())
