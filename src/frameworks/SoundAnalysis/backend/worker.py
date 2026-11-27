# SPDX-License-Identifier: MIT -- persistent genuine CPU YAMNet worker, fixed binary PCM protocol.
from pathlib import Path
import sys,os,struct,json,hashlib,ctypes,traceback
ROOT=Path(sys.argv[1]);OUTPUT=sys.stdout.buffer;INPUT=sys.stdin.buffer
MAGIC_IN=0x534e4149;MAGIC_OUT=0x534e4152

def response(code,scores=None,message=''):
    payload=message.encode('utf8')[:4096]
    OUTPUT.write(struct.pack('<IIII',MAGIC_OUT,code,0 if scores is None else len(scores),len(payload)))
    OUTPUT.write(payload if scores is None else scores.astype('<f4').tobytes());OUTPUT.flush()

def read_exact(size):
    result=bytearray()
    while len(result)<size:
        block=INPUT.read(size-len(result))
        if not block:return None
        result.extend(block)
    return bytes(result)

try:
    config=json.loads((ROOT/'backend.json').read_text());deps=Path(config['deps_path']);sys.path.insert(0,str(deps if deps.is_absolute()else ROOT/deps))
    import numpy as np
    from tflite_runtime.interpreter import Interpreter
    model=ROOT/'yamnet.tflite'
    if hashlib.sha256(model.read_bytes()).hexdigest()!=config['model_sha256']:raise ValueError('model checksum mismatch')
    interpreter=Interpreter(model_path=str(model),num_threads=1);interpreter.allocate_tensors()
    audio=interpreter.get_input_details()[0];prediction=interpreter.get_output_details()[0]
    shape=tuple(map(int,audio['shape']));samples=int(np.prod(shape))
    if samples!=15600 or int(np.prod(prediction['shape']))!=521:raise ValueError('Unexpected YAMNet model signature')
    library=ctypes.CDLL(str(ROOT/'resample.so'))
    F32=ctypes.POINTER(ctypes.c_float)
    library.mine_sa_resample.argtypes=[F32,ctypes.c_uint32,ctypes.c_double,ctypes.POINTER(F32),ctypes.POINTER(ctypes.c_uint32)]
    library.mine_sa_resample.restype=ctypes.c_int;library.mine_sa_free.argtypes=[ctypes.c_void_p]
    OUTPUT.write(struct.pack('<IIII',MAGIC_OUT,0,521,0))
    OUTPUT.flush()
except Exception as e:
    traceback.print_exc(file=sys.stderr);response(5,message=str(e));raise SystemExit(2)

while True:
    header=read_exact(16)
    if header is None:break
    try:
        magic,frames,rate=struct.unpack('<IId',header)
        if magic!=MAGIC_IN or not 0<frames<=6000000:raise ValueError('Invalid PCM request')
        raw=read_exact(frames*4)
        if raw is None:raise ValueError('Truncated PCM request')
        source=np.frombuffer(raw,dtype='<f4')
        if not np.isfinite(source).all():raise ValueError('Nonfinite PCM input')
        pointer=F32();length=ctypes.c_uint32()
        error=library.mine_sa_resample(source.ctypes.data_as(F32),frames,rate,ctypes.byref(pointer),ctypes.byref(length))
        if error:raise ValueError('Audio sample-rate conversion failed')
        try:waveform=np.ctypeslib.as_array(pointer,shape=(length.value,)).copy()
        finally:library.mine_sa_free(pointer)
        if len(waveform)<samples:waveform=np.pad(waveform,(0,samples-len(waveform)))
        starts=list(range(0,len(waveform)-samples+1,7680))
        if starts[-1]!=len(waveform)-samples:starts.append(len(waveform)-samples)
        scores=[]
        for start in starts:
            value=waveform[start:start+samples].reshape(shape)
            if audio['dtype']!=np.float32:
                scale,zero=audio['quantization'];limits=np.iinfo(audio['dtype']);value=np.clip(np.rint(value/scale+zero),limits.min,limits.max).astype(audio['dtype'])
            interpreter.set_tensor(audio['index'],value);interpreter.invoke()
            result=interpreter.get_tensor(prediction['index']).reshape(-1)
            if np.issubdtype(result.dtype,np.integer):
                scale,zero=prediction['quantization'];result=(result.astype(np.float32)-zero)*scale
            scores.append(result)
        result=np.mean(np.asarray(scores,dtype=np.float64),axis=0).astype('<f4')
        if len(result)!=521 or not np.isfinite(result).all()or np.min(result)<0 or np.max(result)>1:raise ValueError('Invalid model scores')
        response(0,result)
    except Exception as e:
        traceback.print_exc(file=sys.stderr);response(2,message=str(e));break
