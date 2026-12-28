#!/usr/bin/env python3
"""Reproduce upstream FastWan umT5 layer calibration on authentic weights.
A successful run establishes CPU reference/simulation and compiled INT8
structure only; the separate real Neural Engine numerical checks remain
mandatory. No synthetic or uncalibrated model is treated as ready.
"""
import argparse
from pathlib import Path
import sys
import json
import subprocess
import gc
import shutil
from concurrent.futures import ThreadPoolExecutor
import numpy as np
import torch


def main():
    a=argparse.ArgumentParser()
    a.add_argument("scripts",type=Path)
    a.add_argument("--layer",type=int,required=True)
    a.add_argument("--previous",type=Path,help="Exact FP32 reference output directory from previous calibrated layer")
    a.add_argument("--calibration-only",action="store_true",help="Save verified pre-compile inputs on a non-Mac host; not a compiled model")
    a=a.parse_args()
    sys.path.insert(0,str(a.scripts.resolve()))
    import t5_common as C
    import t5_stage as T
    import t5_layer0 as L0
    import t5_layers as M
    import t5_prompts as PR
    import wan22_http as H
    from transformers import T5TokenizerFast
    assert 0<=a.layer<24
    torch.set_grad_enabled(False)
    torch.set_num_threads(min(4,torch.get_num_threads()))
    tok=T5TokenizerFast.from_pretrained(str(C.STAGE/"tokenizer"),local_files_only=True)
    P=[]
    for group, texts in (("cal", PR.CAL),("test",PR.TEST),("p01",[PR.EXISTING["p0"],PR.EXISTING["p1"]])):
        for i,text in enumerate(texts):
            ids=tok(text,truncation=True,max_length=512,add_special_tokens=True)["input_ids"]
            assert 1<=len(ids)<=255
            name=f"p{i}" if group=="p01" else f"{group}{i:02d}"
            P.append(dict(name=name,group=group,text=text,ids=ids,L=len(ids)))
    assert len(P)==34
    C.P4.mkdir(parents=True,exist_ok=True)
    (C.P4/"prompts.json").write_text(json.dumps({"prompts":P},ensure_ascii=False,indent=2))
    if a.layer==0:
        # Select only the true embedding rows needed for calibration.
        shard=C.TE[0]
        head,base,_=H.header(shard)
        info=head["shared.weight"]
        assert info["dtype"]=="BF16" and info["shape"]==[256384,4096]
        rows=sorted({i for p in P for i in p["ids"]})
        groups=[]
        for i in rows:
            if not groups or i-groups[-1][-1]>24:
                groups.append([])
            groups[-1].append(i)
        url=H.url_of(shard)
        rowbytes=8192
        off=base+info["data_offsets"][0]
        def fetch(ids):
            lo,hi=ids[0],ids[-1]+1
            raw=H.get_range(url,off+lo*rowbytes,off+hi*rowbytes-1,"rows")
            x=(np.frombuffer(raw,dtype="<u2").astype(np.uint32)<<16).view(np.float32).reshape(hi-lo,4096)
            return {i:x[i-lo].copy() for i in ids}
        embedded={}
        with ThreadPoolExecutor(max_workers=4) as pool:
            for chunk in pool.map(fetch,groups): embedded.update(chunk)
        h_in=[np.stack([embedded[i] for i in p["ids"]]).astype(np.float32) for p in P]
        del embedded
    else:
        assert a.previous is not None and a.previous.is_dir(),"Missing previous true reference states"
        prev=json.loads((a.previous/"checkpoint.json").read_text())
        assert prev["layer"]==a.layer-1 and prev["prompts"]==[{"name":p["name"],"ids":p["ids"]} for p in P]
        h_in=[np.load(a.previous/f"{p['name']}.npy").astype(np.float32) for p in P]
        assert all(x.shape==(p["L"],4096) and np.isfinite(x).all() for x,p in zip(h_in,P))
    L=a.layer
    cfg=T.hf_config()
    ld=M.ldir(L);ld.mkdir(parents=True,exist_ok=True)
    M.Q8.mkdir(parents=True,exist_ok=True)
    raw=M.fetch_layer(L)
    # Full precision HF reference first, then rowwise INT8 as in upstream.
    blk=T.hf_block(cfg,L0.sd_fp32(raw))
    h_out=[M.hf_forward(blk,h) for h in h_in]
    assert all(np.isfinite(v).all() for v in h_out)
    L0.save_q8(M.q8_path(L),dict(blk.state_dict()),dict(R_in=M.RVAL,R=M.RVAL,prefolded=True),"raw weights")
    del blk
    gc.collect()
    ref=Path("calibration-checkpoint")
    ref.mkdir(exist_ok=True)
    for p,h in zip(P,h_out): np.save(ref/f"{p['name']}.npy",h.astype(np.float32))
    (ref/"checkpoint.json").write_text(json.dumps(dict(layer=L,prompts=[dict(name=p["name"],ids=p["ids"]) for p in P]),indent=2))
    sd=L0.sd_fp32(raw)
    st=M.layer_stats(cfg,sd,h_in,P,M.q8_path(L))
    M.save_stats(L,st,"authentic BF16 checkpoint scaled FP32")
    z=np.load(M.q8_path(L))
    kn=M.choose_knobs(L,st["bound"],st["chmax"],{k:z[f"{k}_s"] for k in M.GROUP_OF},st["max_score"])
    kn["range"]=M.range_report(kn,st)
    (ld/"knobs.json").write_text(json.dumps(kn,indent=2,default=float))
    spec=M.knobs_to_spec(kn)
    sims={"G1":M.metrics(P,h_in,h_out,M.sim_stage(cfg,sd,dict(spec,prefolded=False),h_in))}
    del sd
    gc.collect()
    sdq,_=L0.load_q8(M.q8_path(L))
    sims["sim_int8"]=M.metrics(P,h_in,h_out,M.sim_stage(cfg,sdq,spec,h_in))
    del sdq
    gc.collect()
    (ld/"sims.json").write_text(json.dumps(sims,indent=2,default=float))
    # Use upstream's equalisation path, where beneficial, retaining the same
    # numerical quality checks and authentic weights.
    if max(sims["sim_int8"][g]["e_upd_normal"] for g in L0.GROUPS)>0.01:
        scope=dict(G=dict(raw=raw,cfg=cfg,P=P,L=L,h_in=h_in,h_out=h_out,spec=spec,sims=sims),np=np,C=C,T=T,L0=L0,M=M,json=json)
        p=a.scripts.resolve()/"t5_eq_ctl.py"
        exec(compile(p.read_text(),str(p),"exec"),scope)
        del scope
        sims=json.loads((ld/"sims.json").read_text())
    del raw
    gc.collect()
    assert max(sims["G1"][g]["e_upd_all"] for g in L0.GROUPS)<=1e-4,sims["G1"]
    # Conservative simulation gate. Actual Core ML numerical comparison on the
    # Neural Engine is not performed here and must pass independently.
    assert max(sims["sim_int8"][g]["e_upd_normal"] for g in L0.GROUPS)<=0.05,sims["sim_int8"]
    if a.calibration_only:
        # No Apple compiler required here. Keep exact q8/knob/simulation data
        # to run the original compiled MIL structure checks on macOS later.
        out=Path("calibrated-inputs").resolve()
        out.mkdir(exist_ok=True)
        name=f"T5Layer{L:02d}"
        for src,dst in ((M.q8_path(L),out/f"layer{L:02d}.npz"),(ld/"knobs.json",out/f"{name}.knobs.json"),(ld/"sims.json",out/f"{name}.sims.json")):
            assert src.is_file() and not dst.exists()
            shutil.copyfile(src,dst)
        print(json.dumps(dict(layer=L,compiled=False,fp32_and_int8_simulation_pass=True,physical_ANE_inference_pass=False)),flush=True)
        return
    out=Path("t5-converted").resolve()
    out.mkdir(exist_ok=True)
    subprocess.run([sys.executable,str(a.scripts.resolve()/"t5_layers.py"),"build","--layer",str(L),"--out",str(out)],check=True)
    name=f"T5Layer{L:02d}"
    report=json.loads((out/f"{name}.build.json").read_text())
    assert all(report[k] for k in ("all_int8_identical","all_scales_carry_s","vector_post_mul_for_rescaled")),report
    shutil.copy(ld/"sims.json",out/f"{name}.sims.json")
    shutil.copy(ld/"knobs.json",out/f"{name}.knobs.json")
    print(json.dumps(dict(layer=L,compiled=True,fp32_and_int8_simulation_pass=True,physical_ANE_inference_pass=False)),flush=True)

if __name__=="__main__":main()
