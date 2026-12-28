"""Shrink storage only; leave inference float32 and preserve Fenrir's exact voice embedding."""
import argparse, hashlib, json, pathlib
import numpy as np
import onnx
from onnx import helper, numpy_helper, TensorProto

def convert(source, dest, mode):
    model=onnx.load(str(source/'model.onnx'))
    meta={x.key:x.value for x in model.metadata_props}
    names=meta['speaker_names'].split(',')
    assert names[14]=='am_fenrir', names
    styles=np.fromfile(source/'voices.bin',dtype='<f4')
    dims=[int(x) for x in meta['style_dim'].split(',')]
    assert styles.size==len(names)*np.prod(dims)
    fenrir=styles.reshape(len(names),*dims)[14].copy()
    dest.mkdir(parents=True,exist_ok=True)
    fenrir.tofile(dest/'voices.bin')
    assert (dest/'voices.bin').read_bytes()==fenrir.tobytes()
    meta.update(n_speakers='1',speaker_names='am_fenrir',id2speaker='0->am_fenrir',speaker2id='am_fenrir->0',memes_studio_original_speaker='14',memes_studio_compression=mode)
    helper.set_model_props(model,meta)
    g=model.graph
    consumers={}
    for n in g.node:
        for name in n.input:
            consumers.setdefault(name,[]).append((n.name,n.op_type))
    graph_inputs={x.name for x in g.input}
    old=list(g.initializer)
    del g.initializer[:]
    prep=[]
    counts={'int8':0,'fp16':0,'fp32':0}
    for t in old:
        name=t.name
        if t.data_type!=TensorProto.FLOAT or name in graph_inputs:
            g.initializer.append(t);continue
        a=numpy_helper.to_array(t)
        users=consumers.get(name,[])
        # Keep small constants, scalar normalization coefficients, and sensitive STFT/harmonic source kernels unchanged.
        special=any(any(s in n.lower() for s in ('stft','istft','m_source','l_sin_gen')) for n,_ in users)
        if a.nbytes<65536 or a.ndim<2 or special or not np.isfinite(a).all():
            g.initializer.append(t);counts['fp32']+=a.nbytes;continue
        gen=any('/decoder/generator/' in n for n,_ in users)
        if mode=='mixed' and not gen:
            # Weight-only, symmetric per-channel INT8. Dequantize before the
            # original FP32 operator, avoiding activation/ConvInteger artifacts.
            ops={op for _,op in users}
            axis=1 if 'LSTM' in ops and a.ndim>1 else (a.ndim-1 if 'MatMul' in ops or 'MatMul' in name else 0)
            if 'ConvTranspose' in ops and a.ndim>1:axis=1
            reduce=tuple(i for i in range(a.ndim) if i!=axis)
            scale=np.maximum(np.max(np.abs(a),axis=reduce)/127,np.float32(1e-12)).astype(np.float32)
            shape=[1]*a.ndim;shape[axis]=a.shape[axis]
            q=np.clip(np.rint(a/scale.reshape(shape)),-127,127).astype(np.int8)
            qn=name+'__ms_i8';sn=name+'__ms_scale';zn=name+'__ms_zero'
            g.initializer.extend((numpy_helper.from_array(q,qn),numpy_helper.from_array(scale,sn),numpy_helper.from_array(np.zeros(scale.shape,dtype=np.int8),zn)))
            prep.append(helper.make_node('DequantizeLinear',[qn,sn,zn],[name],axis=axis,name=name+'__ms_dequantize'))
            counts['int8']+=a.nbytes
        else:
            h=a.astype(np.float16)
            if not np.isfinite(h).all():g.initializer.append(t);counts['fp32']+=a.nbytes;continue
            hn=name+'__ms_f16'
            g.initializer.append(numpy_helper.from_array(h,hn))
            prep.append(helper.make_node('Cast',[hn],[name],to=TensorProto.FLOAT,name=name+'__ms_cast'))
            counts['fp16']+=a.nbytes
    nodes=list(g.node)
    del g.node[:]
    g.node.extend(prep);g.node.extend(nodes)
    onnx.checker.check_model(model)
    onnx.save(model,str(dest/'model.onnx'))
    print('Storage compression:',mode,counts,'model bytes:',(dest/'model.onnx').stat().st_size,'Fenrir voice bytes:',(dest/'voices.bin').stat().st_size,flush=True)
    print('Original Fenrir voice SHA256:',hashlib.sha256(fenrir.tobytes()).hexdigest(),flush=True)
    (dest/'compression.json').write_text(json.dumps({'mode':mode,'original_speaker':14,'packed_speaker':0,'voice_sha256':hashlib.sha256(fenrir.tobytes()).hexdigest(),'model_bytes':(dest/'model.onnx').stat().st_size,'weight_bytes_original':counts},indent=2))
if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('source',type=pathlib.Path);p.add_argument('dest',type=pathlib.Path);p.add_argument('--mode',choices=['mixed','fp16'],default='mixed')
    a=p.parse_args();convert(a.source,a.dest,a.mode)
