#!/usr/bin/env python3
"""Compile Linux-produced ML packages with original compiled-MIL gates; no inference claim."""
import argparse, json, re, shutil, struct, subprocess, time
from pathlib import Path
import numpy as np

def compile_one(src,out,name):
    p=src/f"{name}.mlpackage"
    assert (p/"Manifest.json").is_file()
    start=time.monotonic()
    subprocess.run(["xcrun","coremlcompiler","compile",str(p),str(out)],check=True)
    dst=out/f"{name}.mlmodelc"
    assert dst.is_dir() and (dst/"model.mil").is_file() and (dst/"weights"/"weight.bin").is_file()
    return dst,round(time.monotonic()-start,2)

def blob_fp16(mc, offset):
    # Same binary blob metadata check as pinned upstream t5_layers.py.
    with (mc/"weights"/"weight.bin").open("rb") as f:
        f.seek(offset)
        sentinel,dt,size,off=struct.unpack("<IIQQ",f.read(24))
        assert sentinel==0xDEADBEEF and size%2==0 and size<=1_000_000
        f.seek(off)
        data=f.read(size)
        assert len(data)==size
        return np.frombuffer(data,dtype="<f2").astype(np.float64)

def main():
    p=argparse.ArgumentParser()
    p.add_argument("src",type=Path);p.add_argument("out",type=Path)
    p.add_argument("--part",choices=("layers","final"),required=True)
    a=p.parse_args()
    a.out.mkdir(parents=True,exist_ok=True)
    for layer in ((21,22,23) if a.part=="layers" else ()):
        name=f"T5Layer{layer:02d}"
        meta=json.loads((a.src/f"{name}.prebuild.json").read_text())
        assert meta["compiled"] is False and meta["conversion"]["compiled"] is False
        assert set(meta["checks"])=={"q","k","v","o","wi0","wi1","wo"}
        mc,seconds=compile_one(a.src,a.out,name)
        mil=(mc/"model.mil").read_text()
        chk={}
        for k,expected in meta["checks"].items():
            want=np.asarray(expected["expected_scales"],dtype=np.float64)
            assert expected["int8_identical"] is True and want.size==expected["outdim"]
            m=re.search(rf"w_{k}_to_fp16_quantized = constexpr_blockwise_shift_scale\(data = .*?offset = uint64\((\d+)\).*?"
                        rf"scale = tensor<fp16, \[(\d+), 1\]>\(BLOBFILE\(path = string\(\"@model_path/weights/weight.bin\"\), "
                        rf"offset = uint64\((\d+)\)",mil)
            blob=blob_fp16(mc,int(m.group(3))) if m else None
            if blob is not None: assert blob.shape==want.shape and np.isfinite(blob).all() and (want>0).all()
            lin=re.search(rf"(\S+) = linear\([^)]*weight = w_{k}_to_fp16_quantized",mil)
            lin_out=lin.group(1) if lin else None
            mul=re.search(rf"= mul\(x = {re.escape(lin_out)}, y = (\S+)\)",mil) if lin_out else None
            ydecl=re.search(rf"tensor<fp16, \[([\d, ]+)\]> {re.escape(mul.group(1))} = const",mil) if mul else None
            chk[k]=dict(int8_identical=True,blob_scale_rel_err_vs_q8_x_s=float(np.abs(blob/want-1).max()) if blob is not None else None,
                        blob_min_scale=float(blob.min()) if blob is not None else None,
                        rows_rescaled=expected["rows_rescaled"], post_mul_separate=bool(mul),post_mul_shape=ydecl.group(1) if ydecl else None)
        info=dict(meta["conversion"],compiled=True,coremlcompiler_s=seconds,checks=chk,knobs=meta["knobs"],
            all_int8_identical=all(v["int8_identical"] for v in chk.values()),
            all_scales_carry_s=all(v["blob_scale_rel_err_vs_q8_x_s"] is not None and v["blob_scale_rel_err_vs_q8_x_s"]<2e-3 for v in chk.values()),
            vector_post_mul_for_rescaled=all(v["post_mul_separate"] and v["post_mul_shape"]==f"1, 1, {meta['checks'][k]['outdim']}" for k,v in chk.items() if v["rows_rescaled"]),
            physical_ANE_inference_pass=False)
        assert info["all_int8_identical"] and info["all_scales_carry_s"] and info["vector_post_mul_for_rescaled"],info
        (a.out/f"{name}.build.json").write_text(json.dumps(info,indent=2))
        for ext in ("sims","knobs"):shutil.copyfile(a.src/f"{name}.{ext}.json",a.out/f"{name}.{ext}.json")
        print(name,"compiled with all upstream int8, compiled-scale and vector checks",flush=True)
    for n in ("MobileDiffuser-LICENSE","FastWan-Apache-2.0.txt","FastWan-model-card.md"):
        shutil.copyfile(a.src/n,a.out/n)
    if a.part=="layers": return
    name="T5Final"
    report=json.loads((a.src/f"{name}.build.json").read_text())
    assert report["prompt_count"]==34 and report["max_relative_error"]<=1e-4 and report["weight_bytes"]==8192
    assert report["conversion"]["compiled"] is False
    mc,seconds=compile_one(a.src,a.out,name)
    report["conversion"].update(compiled=True,coremlcompiler_s=seconds,path=str(mc))
    (a.out/f"{name}.build.json").write_text(json.dumps(report,indent=2))
    shutil.copyfile(a.src/"t5_encoder.json",a.out/"t5_encoder.json")
    print(name,"compiled, 34 FP32 reference gates passed on Linux; physical ANE untested",flush=True)

if __name__=="__main__":
    main()
