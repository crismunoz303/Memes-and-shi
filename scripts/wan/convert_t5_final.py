#!/usr/bin/env python3
"""Compile the authentic final umT5 RMS norm against layer-23 FP32 checkpoints.
The final iOS ANE numerical and end-to-end text-encoding gates remain separate.
"""
import argparse
import json
import hashlib
from pathlib import Path
import sys
import numpy as np
import torch

def main():
    p=argparse.ArgumentParser()
    p.add_argument("scripts",type=Path)
    p.add_argument("checkpoint",type=Path)
    p.add_argument("output",type=Path)
    a=p.parse_args()
    sys.path.insert(0,str(a.scripts.resolve()))
    import t5_common as C
    import t5_stage as T
    import t5_layers as TL
    import t5_final as F
    import wan22_http as H
    torch.set_grad_enabled(False)
    check=json.loads((a.checkpoint/"checkpoint.json").read_text())
    assert check["layer"]==23
    prompts=check["prompts"]
    assert len(prompts)==34
    # Use the actual indexed tensor and exact pinned revision, not a guessed gain.
    headers,base,_=H.header(C.TE[2])
    t=headers["encoder.final_layer_norm.weight"]
    assert t["dtype"]=="BF16" and t["shape"]==[4096]
    off0,off1=t["data_offsets"]
    assert off1-off0==8192
    raw=H.get_range(H.url_of(C.TE[2]),base+off0,base+off1-1,"range")
    assert len(raw)==8192
    gain=(np.frombuffer(raw,dtype="<u2").astype(np.uint32)<<16).view(np.float32).copy()
    assert np.isfinite(gain).all()
    model=F.build_final(gain)
    metrics=[]
    for item in prompts:
        h=np.load(a.checkpoint/f"{item['name']}.npy")
        assert h.ndim==2 and h.shape==(len(item["ids"]),4096) and np.isfinite(h).all()
        true=F.final_norm_ref(gain,h)
        ins=T.stage_inputs(h,len(item["ids"]),TL.RVAL)
        out=model(torch.from_numpy(ins["hidden"]),torch.from_numpy(ins["row_mask"]))[0].numpy()
        assert np.isfinite(out).all() and np.all(out[len(item["ids"]):]==0)
        rel=C.rel(out[:len(item["ids"])],true)
        metrics.append(dict(prompt=item["name"],rel=float(rel)))
    maxrel=max(x["rel"] for x in metrics)
    assert maxrel<=1e-4,metrics
    a.output.mkdir(parents=True,exist_ok=True)
    mc,info=C.convert_compile(model,[("hidden",(1,C.S,C.D)),("row_mask",(1,C.S,1))],["text_emb"],"T5Final",a.output)
    assert mc.is_dir()
    meta=dict(model="Pinned FastWan2.2 TI2V-5B umT5 encoder",layers=24,R=TL.RVAL,S=C.S,dim=C.D,
              stages=[f"T5Layer{i:02d}.mlmodelc" for i in range(24)]+["T5Final.mlmodelc"],
              layer_io=dict(inputs=dict(hidden="[1,256,4096] residual / R",key_bias="[1,1,1,256]",row_mask="[1,256,1]"),
                            output="[1,256,4096] update / R; caller accumulates in float32"),
              final_io=dict(inputs=dict(hidden="[1,256,4096] residual / R",row_mask="[1,256,1]"),output="[1,256,4096] true scale"),
              source_revision="3e187042a324f6f5fb68fd22110a78725253de8f")
    (a.output/"t5_encoder.json").write_text(json.dumps(meta,indent=2))
    report=dict(authentic_weight_sha256=hashlib.sha256(raw).hexdigest(),weight_bytes=len(raw),prompt_count=len(metrics),
                max_relative_error=maxrel,metrics=metrics,conversion=info,physical_ANE_inference_pass=False)
    (a.output/"T5Final.build.json").write_text(json.dumps(report,indent=2,default=str))
    print(json.dumps(report,default=str),flush=True)

if __name__=="__main__":
    main()
