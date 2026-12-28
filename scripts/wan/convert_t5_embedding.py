#!/usr/bin/env python3
"""Convert the pinned FastWan umT5 shared embedding in bounded-memory chunks.
Same runtime format as MobileDiffuser (int8 row x float32 scale + fp16 row
exceptions). Use upstream's 1.5x Gaussian-quantization-floor criterion as a
conservative whole-vocabulary fallback policy. This is a reproducible
reconstruction of the documented format, not a claim of bit identity to
the upstream developer's unpublished converted assets.
"""
from pathlib import Path
import argparse
import hashlib
import json
import sys
import numpy as np

V = 256384
DIM = 4096
SHARD = "text_encoder/model-00001-of-00003.safetensors"
ROWS = 1024


def convert(scripts, output):
    sys.path.insert(0, str(scripts.resolve()))
    import wan22_http as h
    from t5_embed import gauss_floor
    output.mkdir(parents=True, exist_ok=True)
    headers, base, _ = h.header(SHARD)
    weight = headers["shared.weight"]
    start, end = weight["data_offsets"]
    assert weight["dtype"] == "BF16" and weight["shape"] == [V, DIM]
    assert end - start == V * DIM * 2
    threshold = 1.5 * gauss_floor()["median"]
    raw_digest = hashlib.sha256()
    counts = dict(rows=0, fallback=0)
    max_error = 0.0
    max_fallback_error = 0.0
    weighted_error = 0.0
    with (output/"t5_embed.int8").open("wb") as qf, (output/"t5_embed_rowscale.f32").open("wb") as sf, \
         (output/"t5_embed_fallback_ids.i32").open("wb") as ids, (output/"t5_embed_fallback_rows.f16").open("wb") as rows:
        for lo in range(0, V, ROWS):
            hi = min(V, lo + ROWS)
            data = h.get_range(h.url_of(SHARD), base + start + lo*DIM*2,
                               base + start + hi*DIM*2-1, "range")
            raw_digest.update(data)
            x = (np.frombuffer(data, dtype="<u2").astype(np.uint32) << 16).view(np.float32).reshape(hi-lo, DIM).astype(np.float64)
            assert np.isfinite(x).all()
            scales = np.abs(x).max(axis=1) / 127
            scales[scales == 0] = 1.0
            # Use the exact scale as represented by the runtime's float32 table.
            scales = scales.astype("<f4")
            quantized = np.clip(np.rint(x / scales[:,None]), -127, 127).astype(np.int8)
            dequant = quantized.astype(np.float64) * scales[:,None]
            norm = np.linalg.norm(x, axis=1)
            norm[norm == 0] = 1.0
            err = np.linalg.norm(dequant-x, axis=1) / norm
            fallback = err > threshold
            alt = x[fallback].astype("<f2")
            if len(alt):
                assert np.isfinite(alt).all(), "fp16 fallback cannot preserve finite embedding"
                ferror = np.linalg.norm(alt.astype(np.float64)-x[fallback], axis=1) / norm[fallback]
                assert np.all(ferror <= err[fallback]), "fallback must improve quantization error"
                err[fallback] = ferror
                max_fallback_error = max(max_fallback_error, float(ferror.max()))
            qf.write(quantized.tobytes())
            sf.write(scales.tobytes())
            ids.write((np.nonzero(fallback)[0]+lo).astype("<i4").tobytes())
            rows.write(alt.tobytes())
            counts["rows"] += hi-lo
            counts["fallback"] += int(fallback.sum())
            max_error = max(max_error, float(err.max()))
            weighted_error += float(err.sum())
            if lo % (32*ROWS) == 0:
                print(f"embedding {hi}/{V} rows; {counts['fallback']} fallback rows",flush=True)
    assert counts["rows"] == V
    assert (output/"t5_embed.int8").stat().st_size == V*DIM
    assert (output/"t5_embed_rowscale.f32").stat().st_size == V*4
    assert (output/"t5_embed_fallback_ids.i32").stat().st_size == counts["fallback"]*4
    assert (output/"t5_embed_fallback_rows.f16").stat().st_size == counts["fallback"]*DIM*2
    assert max_error <= threshold + 1e-6
    meta=dict(vocab=V,dim=DIM,format="int8 per-row scale + fp16 exception rows",
              threshold=threshold,counts=counts,max_relative_row_error=max_error,
              mean_relative_row_error=weighted_error/V,max_fallback_relative_error=max_fallback_error,
              raw_bf16_sha256=raw_digest.hexdigest(),source=h.url_of(SHARD),
              fallback_policy="All rows above 1.5x median Gaussian int8 floor; fp16 row must improve error")
    (output/"t5_embed.json").write_text(json.dumps(meta,indent=2))
    print(json.dumps(meta,indent=2))

if __name__ == "__main__":
    p=argparse.ArgumentParser()
    p.add_argument("scripts",type=Path)
    p.add_argument("output",type=Path)
    a=p.parse_args()
    convert(a.scripts,a.output)
