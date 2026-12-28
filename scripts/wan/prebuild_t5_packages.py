#!/usr/bin/env python3
"""Prepare the exact upstream iOS18 ML packages without pretending to compile them."""
import argparse, inspect, json, runpy, sys
from pathlib import Path
import numpy as np

def main():
    p=argparse.ArgumentParser()
    p.add_argument("scripts",type=Path)
    p.add_argument("calibration",type=Path)
    p.add_argument("checkpoint",type=Path)
    p.add_argument("out",type=Path)
    p.add_argument("final_script",type=Path)
    a=p.parse_args()
    sys.path.insert(0,str(a.scripts.resolve()))
    import t5_common as C
    import t5_layers as M
    import t5_layer0 as L0
    import t5_stage as T
    # Execute exactly the pinned converter's trace, MIL conversion, quantize and
    # save prefix, stopping before xcrun; no changed quantization or precision.
    src=inspect.getsource(C.convert_compile)
    marker='    tmp = out_dir / f"_compile_{name}"'
    assert src.count(marker)==1
    prefix=src.split(marker)[0]
    suffix='''    info = dict(name=name, path=str(pkg), convert_s=round(t_conv,1),
                quantize_s=round(t_q,1), mlpackage_mb=pkg_mb, int8=int8,
                compiled=False)
    if int8:
        info["_quant"] = quant
    return pkg, info
'''
    exec(prefix+suffix,C.__dict__)
    a.out.mkdir(parents=True,exist_ok=True)
    checkpoint=json.loads((a.checkpoint/"checkpoint.json").read_text())
    assert checkpoint["layer"]==23 and len(checkpoint["prompts"])==34
    for layer in (21,22,23):
        import shutil
        name=f"T5Layer{layer:02d}"
        s=json.loads((a.calibration/f"{name}.sims.json").read_text())
        assert max(s["G1"][g]["e_upd_all"] for g in L0.GROUPS)<=1e-4
        assert max(s["sim_int8"][g]["e_upd_normal"] for g in L0.GROUPS)<=0.05
        knobs=json.loads((a.calibration/f"{name}.knobs.json").read_text())
        spec=M.knobs_to_spec(knobs)
        q8=a.calibration/f"layer{layer:02d}.npz"
        sd,_=L0.load_q8(q8)
        module=T.build_stage(T.hf_config(),sd,spec)
        pkg,info=C.convert_compile(module,T.IN_SPECS(),[M.out_name(spec)],name,a.out,int8=True)
        del module,sd
        quant=info.pop("_quant")
        checks={}
        with np.load(q8) as z:
            for k in M.GROUP_OF:
                rows=spec["rowscale"].get(k,np.ones(M.OUTDIM[k],np.float32))
                want=z[f"{k}_s"].astype(np.float64)*rows
                hits=[q for q in quant if q[2].shape==z[f"{k}_q"].shape and np.array_equal(q[2],z[f"{k}_q"])]
                assert hits, (name,k,"int8 mismatch")
                checks[k]=dict(int8_identical=True, expected_scales=want.reshape(-1).tolist(),
                               rows_rescaled=int((rows!=1).sum()),outdim=M.OUTDIM[k])
        (a.out/f"{name}.prebuild.json").write_text(json.dumps(dict(compiled=False,conversion=info,checks=checks,
                  knobs={k:v for k,v in knobs.items() if k!="rowscale_log2"})))
        for ext in ("sims","knobs"):
            shutil.copyfile(a.calibration/f"{name}.{ext}.json",a.out/f"{name}.{ext}.json")
        assert (pkg/"Manifest.json").is_file()
        print(name, "authentic INT8 equality passed; package saved, NOT COMPILED",flush=True)
    # The existing final script executes all 34 FP32 comparisons. Our exact
    # upstream converter prefix returns the uncompiled package instead.
    sys.argv=[str(a.final_script),str(a.scripts),str(a.checkpoint),str(a.out)]
    runpy.run_path(str(a.final_script),run_name="__main__")
    report=json.loads((a.out/"T5Final.build.json").read_text())
    assert report["prompt_count"]==34 and report["max_relative_error"]<=1e-4 and report["weight_bytes"]==8192
    assert report["conversion"]["compiled"] is False
    assert (a.out/"T5Final.mlpackage/Manifest.json").is_file()
if __name__=="__main__":
    main()
