#!/usr/bin/env python3
"""Make a complete byte-level inventory for the pinned local Wan runtime.
Use only after all independently verified stages have been assembled.
"""
from pathlib import Path
import argparse
import hashlib
import json

REV="3e187042a324f6f5fb68fd22110a78725253de8f"
CONVERTER="a3b157ce8bab26a6690a9ad6169deaeca9d3110a"
REQUIRED=[*(f"Block{i:02d}.mlmodelc" for i in range(30)),
          *(f"T5Layer{i:02d}.mlmodelc" for i in range(24)),
          "T5Final.mlmodelc","TextProj.mlmodelc","PatchEmbed.mlmodelc","Head.mlmodelc","TaeDecoder.mlmodelc",
          "t5_encoder.json","t5_embed.json","t5_embed.int8","t5_embed_rowscale.f32",
          "t5_embed_fallback_ids.i32","t5_embed_fallback_rows.f16","sampler.json","rope_cos.bin","rope_sin.bin",
          "tokenizer.json",*(f"{prefix}_t{i}.bin" for i in (1000,757,522) for prefix in ("mod","head"))]

def inventory(root):
    records=[]
    for name in REQUIRED:
        p=root/name
        if name.endswith(".mlmodelc"):
            assert p.is_dir() and not p.is_symlink(),p
            files=[f for f in sorted(p.rglob("*")) if f.is_file()]
            assert len(files)>1,p
            assert not any(x.is_symlink() for x in p.rglob("*")),p
        else:
            assert p.is_file() and not p.is_symlink(),p
            files=[p]
        for f in files:
            with f.open("rb") as stream: digest=hashlib.file_digest(stream,"sha256").hexdigest()
            records.append(dict(path=f.relative_to(root).as_posix(),size=f.stat().st_size,sha256=digest))
    assert len({r["path"] for r in records})==len(records)
    return dict(schema=1,modelRevision=REV,converterRevision=CONVERTER,files=records)

def validate_constants(root):
    encoder=json.loads((root/"t5_encoder.json").read_text())
    embedding=json.loads((root/"t5_embed.json").read_text())
    sampler=json.loads((root/"sampler.json").read_text())
    assert encoder["layers"]==24 and encoder["R"]==1024 and encoder["S"]==256 and encoder["dim"]==4096
    assert embedding["vocab"]==256384 and embedding["dim"]==4096
    assert sampler["timesteps"]==[1000,757,522] and len(sampler["sigmas"])==3
    assert (root/"t5_embed.int8").stat().st_size==256384*4096
    assert (root/"t5_embed_rowscale.f32").stat().st_size==256384*4
    n=(root/"t5_embed_fallback_ids.i32").stat().st_size
    assert n%4==0 and (root/"t5_embed_fallback_rows.f16").stat().st_size==n//4*4096*2
    for name in ("rope_cos.bin","rope_sin.bin"):
        assert (root/name).stat().st_size==8190*128*4
    for i in (1000,757,522):
        assert (root/f"mod_t{i}.bin").stat().st_size==6*3072*4
        assert (root/f"head_t{i}.bin").stat().st_size==2*3072*4

if __name__=="__main__":
    p=argparse.ArgumentParser()
    p.add_argument("root",type=Path)
    p.add_argument("--verify",action="store_true")
    a=p.parse_args()
    validate_constants(a.root)
    m=inventory(a.root)
    path=a.root/"resource-manifest.json"
    if a.verify:
        assert json.loads(path.read_text())==m,"resource inventory mismatch"
    else:
        path.write_text(json.dumps(m,indent=2)+"\n")
    print(json.dumps(dict(files=len(m["files"]),size=sum(x["size"] for x in m["files"]),
                          manifest_sha256=hashlib.sha256(path.read_bytes()).hexdigest())))
