# SPDX-License-Identifier: MIT -- deterministic adapter, not Apple taxonomy equivalence.
from pathlib import Path
import argparse,csv,hashlib,json,zipfile
p=argparse.ArgumentParser();p.add_argument('--csv',type=Path,required=True);p.add_argument('--model',type=Path,required=True);p.add_argument('--output',type=Path,required=True);a=p.parse_args()
if hashlib.sha256(a.csv.read_bytes()).hexdigest()!='cdf24d193e196d9e95912a2667051ae203e92a2ba09449218ccb40ef787c6df2':raise SystemExit('Class-map checksum mismatch')
rows=list(csv.DictReader(a.csv.open()));aliases={0:'speech',132:'music',494:'silence'}
with zipfile.ZipFile(a.model)as z:embedded=z.read('yamnet_label_list.txt').decode().splitlines()
if len(rows)!=521 or [r['display_name']for r in rows]!=embedded:raise SystemExit('Model/class-map order mismatch')
result=[{'model_index':int(r['index']),'identifier':aliases.get(int(r['index']),'yamnet.'+r['mid']),'label':r['display_name'],'audioset_mid':r['mid'],'adapter_alias':aliases.get(int(r['index']))}for r in rows]
a.output.write_text(json.dumps(result,indent=2)+'\n')
