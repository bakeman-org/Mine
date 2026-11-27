# SPDX-License-Identifier: MIT
"""Independent wire-format samples, generated without Mine's framework writers."""
import plistlib
import struct

def keyed_sample():
    uid = plistlib.UID
    objects = ['$null', {'$class': uid(4), 'NS.objects': [uid(2), uid(2), uid(3)]},
               {'$class': uid(5), 'label': uid(3), 'back': uid(2), 'count': 17}, 'independent',
               {'$classname': 'NSArray', '$classes': ['NSArray', 'NSObject']},
               {'$classname': 'ArchiveNode', '$classes': ['ArchiveNode', 'NSObject']}]
    return plistlib.dumps({'$archiver': 'NSKeyedArchiver', '$version': 100000,
                           '$objects': objects, '$top': {'root': uid(1)}}, fmt=plistlib.FMT_BINARY)

def nib_sample():
    def varint(n):
        result = bytearray()
        while n >= 128:
            result.append(n & 127)
            n >>= 7
        result.append(n | 128)
        return bytes(result)
    def ref(index):
        return b'\x0a' + struct.pack('<I', index)
    def data(value):
        buf = value.encode()
        return b'\x08' + varint(len(buf)) + buf
    def string(value):
        return ('NSString', [('NS.bytes', data(value))])
    nodes = [
        ('NSObject', [('IB.objectdata', ref(1))]),
        ('NSIBObjectData', [('NSRoot', ref(2)), ('NSTopLevelObjects', ref(4)), ('NSConnections', ref(5))]),
        ('NSCustomObject', [('NSClassName', ref(10))]),
        ('NSButton', [('NSFrame', ref(11)), ('NSTag', b'\x02' + struct.pack('<i',41)), ('NSCell', ref(9))]),
        ('NSArray', [('UINibEncoderEmptyKey', ref(3))]),
        ('NSArray', [('UINibEncoderEmptyKey', ref(6)), ('UINibEncoderEmptyKey', ref(7))]),
        ('NSNibOutletConnector', [('NSSource', ref(2)), ('NSDestination', ref(3)), ('NSLabel', ref(12))]),
        ('NSNibControlConnector', [('NSSource', ref(3)), ('NSDestination', ref(2)), ('NSLabel', ref(13))]),
        string('Go'), ('NSButtonCell', [('NSContents',ref(8))]), string('NibOwner'),
        string('{{3, 6}, {80, 24}}'), string('go'), string('clicked:')]
    classes = list(dict.fromkeys(c for c, _ in nodes))
    keys = list(dict.fromkeys(k for _, fields in nodes for k, _ in fields))
    objects, values, value_count = bytearray(), bytearray(), 0
    for cls, fields in nodes:
        objects += varint(classes.index(cls)) + varint(value_count) + varint(len(fields))
        for k, v in fields:
            values += varint(keys.index(k)) + v
        value_count += len(fields)
    key_table = b''.join(varint(len(k)) + k.encode() for k in keys)
    names = b''.join(varint(len(c)+1) + varint(0) + c.encode()+b'\0' for c in classes)
    tables = [(len(nodes), objects), (len(keys), key_table), (value_count, values), (len(classes), names)]
    header = bytearray(b'NIBArchive' + struct.pack('<II', 1, 9))
    payload = bytearray()
    for count, table in tables:
        header += struct.pack('<II', count, 50 + len(payload))
        payload += table
    return header + payload
