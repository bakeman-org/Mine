#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Independent positioned WAVE/CAF fixtures and exact float/WAVE assertions."""
import argparse
import json
from pathlib import Path
import struct
import subprocess
import tempfile

GUID=bytes.fromhex('0100000000001000800000aa00389b71')
FLOAT_GUID=bytes.fromhex('0300000000001000800000aa00389b71')
FRAMES=128

def riff(fmt,payload):
    body=b'WAVEfmt '+struct.pack('<I',len(fmt))+fmt+b'data'+struct.pack('<I',len(payload))+payload
    return b'RIFF'+struct.pack('<I',len(body))+body

def extensible(channels,mask,bits=16,valid=None,guid=GUID):
    block=channels*(bits//8)
    return struct.pack('<HHIIHHHHI',0xfffe,channels,48000,48000*block,block,bits,22,valid or bits,mask)+guid

def chunks(raw):
    assert raw[:4]==b'RIFF'and raw[8:12]==b'WAVE'
    assert struct.unpack_from('<I',raw,4)[0]+8==len(raw)
    result={};offset=12
    while offset<len(raw):
        kind,size=struct.unpack_from('<4sI',raw,offset)
        assert size<=len(raw)-offset-8
        result[kind]=raw[offset+8:offset+8+size];offset+=8+size+(size&1)
    assert offset==len(raw)
    return result

def main():
    p=argparse.ArgumentParser();p.add_argument('--mine',type=Path,required=True);p.add_argument('--build',type=Path,required=True)
    a=p.parse_args();build=a.build.resolve();results=[]
    with tempfile.TemporaryDirectory(prefix='mine-sound-layout-')as temporary:
        directory=Path(temporary)
        def run(name,data,positions,expected,reject=False):
            source=directory/(name+'.audio');source.write_bytes(data)
            pcm=directory/(name+'.f32');wave=directory/(name+'.wav')
            arguments=['reject']if reject else[str(len(positions)),str(FRAMES),','.join(map(str,positions)),str(pcm),str(wave)]
            command=[str(a.mine.resolve()),'run','--runtime',str(build/'runtime'),str(build/'probes/nssound_layout'),str(source),*arguments]
            q=subprocess.run(command,capture_output=True,text=True,timeout=10)
            row=dict(case=name,command=command,exit=q.returncode,stdout=q.stdout,stderr=q.stderr);results.append(row)
            (build/'nssound-layout-results.json').write_text(json.dumps(results,indent=2)+'\n')
            assert q.returncode==0,row
            if reject:return
            assert pcm.read_bytes()==expected,(name,'decoded samples')
            parts=chunks(wave.read_bytes());ch=len(positions)
            assert struct.unpack('<I',parts[b'fact'])==(FRAMES,)
            assert parts[b'data']==expected,(name,'pasteboard samples')
            if positions in ([0],[1,2]):
                assert struct.unpack('<HHIIHH',parts[b'fmt '])==(3,ch,48000,48000*ch*4,ch*4,32)
            else:
                mask=sum(positions)
                assert struct.unpack_from('<HHIIHHHHI',parts[b'fmt '])==(0xfffe,ch,48000,48000*ch*4,ch*4,32,22,32,mask)
                assert parts[b'fmt '][24:]==FLOAT_GUID
            row['exact_PCM_and_pasteboard']=True
        for name,positions in [('wave-center',[4]),('wave-center-lfe',[4,8]),('wave-six',[1,2,4,8,16,32]),('wave-eight',[1,2,4,8,16,32,512,1024])]:
            values=[(i*19+c*211)%2001-1000 for i in range(FRAMES)for c in range(len(positions))]
            payload=struct.pack('<'+'h'*len(values),*values)
            expected=struct.pack('<'+'f'*len(values),*(x/32768 for x in values))
            run(name,riff(extensible(len(positions),sum(positions)),payload),positions,expected)
        values=[(i*7919+c*137)%8000001-4000000 for i in range(FRAMES)for c in range(2)]
        payload=struct.pack('<'+'i'*len(values),*(x<<8 for x in values))
        expected=struct.pack('<'+'f'*len(values),*(x/8388608 for x in values))
        run('wave-valid24-in32',riff(extensible(2,3,32,24),payload),[1,2],expected)
        expected=struct.pack('<128f',*((i-64)/256 for i in range(FRAMES)))
        # CAF flags are float1/little2, distinct from AudioStreamBasicDescription.
        # https://developer.apple.com/library/archive/documentation/MusicAudio/Reference/CAFSpec/CAF_spec/CAF_spec.html
        desc=struct.pack('>d4sIIIII',48000.0,b'lpcm',3,4,1,1,32)
        chunk=lambda tag,data:tag+struct.pack('>q',len(data))+data
        for name,chan,pos in [('unspecified',None,0),('mono-tag',struct.pack('>III',(100<<16)|1,0,0),0),('center-bitmap',struct.pack('>III',1<<16,4,0),4),('center-label',struct.pack('>IIIIIfff',0,0,1,3,0,0,0,0),4),('mono-label',struct.pack('>IIIIIfff',0,0,1,42,0,0,0,0),0)]:
            caf=b'caff\x00\x01\x00\x00'+chunk(b'desc',desc)
            if chan is not None:caf+=chunk(b'chan',chan)
            caf+=chunk(b'data',b'\0'*4+expected)
            run('caf-'+name,caf,[pos],expected)
        run('wave-invalid-valid-bits',riff(extensible(2,3,32,33),payload),[],b'',True)
        run('wave-invalid-float-valid-bits',riff(extensible(2,3,32,24,FLOAT_GUID),payload),[],b'',True)
    (build/'nssound-layout-results.json').write_text(json.dumps(results,indent=2)+'\n')
    print('nssound-layout:10 exact WAVE/CAF object-layout cases and2 malformed rejections passed')

if __name__=='__main__':main()
