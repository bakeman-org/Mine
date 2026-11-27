#!/usr/bin/env python3
# SPDX-License-Identifier: MIT -- our own container encoder, only for authored fixtures.
import hashlib
import struct

def tag(name, value):
    return name.encode('ascii') + struct.pack('<H',len(value)) + value

def pack(entries, footer=False, extra_tags=b'', *, install_name=None, dependencies=()):
    """entries is [(name, TYPE, own LLVM bitcode), ...]. No real app assets."""
    air=bytearray();payloads={};records=[]
    for index,(name,kind,blob) in enumerate(entries):
        if blob not in payloads:
            payloads[blob]=len(air)
            air.extend(blob)
            # Alignment belongs to the section, not the raw bitcode payload.
            # Raw BC has no wrapper length with which LLVM can skip extra words.
            air.extend(bytes((-len(air))%16))
        relative=payloads[blob]
        # Intentionally use a tag order different from the first inspected file.
        body=(tag('NAME',name.encode()+b'\0')+tag('TYPE',bytes([kind]))+
              tag('MDSZ',struct.pack('<Q',len(blob)))+
              tag('HASH',hashlib.sha256(blob).digest())+
              tag('VERS',struct.pack('<4H',2,1,2,1))+
              tag('OFFT',struct.pack('<3Q',index*8,index*8,relative))+
              extra_tags+b'ENDT')
        records.append(struct.pack('<I',len(body)+4)+body)
    functions=b''.join(records); table=struct.pack('<I',len(entries))+functions
    public=(struct.pack('<I',8)+b'ENDT')*len(entries)
    private=public
    names = tag('NAME', install_name.encode() + b'\0') if install_name is not None else b''
    names += b''.join(tag('DYNL', item.encode() + b'\0') for item in dependencies)
    extension = b'ENDT' if footer else b''
    if names:
        names += b'ENDT'
        extent = 88 + len(table) + 26 + len(public) + len(private) + len(air)
        extension = tag('HDYN', struct.pack('<QQ', extent, len(names))) + b'ENDT'
    foff=88;poff=foff+len(table)+len(extension);qoff=poff+len(public);aoff=qoff+len(private)
    kind = 2 if install_name is not None else 0
    header=struct.pack('<4s6HQ8Q',b'MTLB',0x8001,2,3,kind,0,0,aoff+len(air)+len(names),foff,len(functions),poff,len(public),qoff,len(private),aoff,len(air))
    return header+table+extension+public+private+air+names

def fields(blob,index=0):
    """Fixture-only tag offsets for deliberate mutations; never product parsing."""
    at=struct.unpack_from('<Q',blob,24)[0]+4
    for _ in range(index):at+=struct.unpack_from('<I',blob,at)[0]
    end=at+struct.unpack_from('<I',blob,at)[0];pos=at+4;result={}
    while pos<end:
        name=blob[pos:pos+4].decode('ascii');pos+=4
        if name=='ENDT':break
        length=struct.unpack_from('<H',blob,pos)[0];pos+=2
        result[name]=(pos,length);pos+=length
    return at,end,result
