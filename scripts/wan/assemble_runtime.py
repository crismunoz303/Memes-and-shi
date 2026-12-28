#!/usr/bin/env python3
"""Assemble only proven, pinned FastWan runtime assets from exact artifact ZIPs.

The catalog must list a SHA-256 obtained from the verified CI artifact record,
not a freshly computed hash of an untrusted download. No object from outside
the runtime inventory is installed. Work sequentially from local archives;
do not require another full extraction of all archived build evidence.
"""
from pathlib import Path, PurePosixPath
import argparse
import hashlib
import json
import shutil
import stat
import tempfile
import zipfile
from resource_manifest import REQUIRED, REV, CONVERTER, inventory, validate_constants

BLOCK_PREFIX = "upstream/coreml_wan22_5b_480x832_81f/"
T5_PREFIX = "upstream/t5-converted/"
# Compiler-only workflow retained its verified incoming archive beneath prior/.
T5_ALTERNATE_PREFIX = "prior/" + T5_PREFIX
SUPPORT_PREFIX = "support-stage/"

def require(test, what):
    if not test:
        raise ValueError(what)

def sha256(file):
    with file.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()

def safe_members(archive):
    entries = {}
    for info in archive.infolist():
        name = info.filename
        parts = name.rstrip("/").split("/")
        require(not name.startswith("/") and not "\\" in name
                and all(x not in ("", ".", "..") for x in parts)
                and not any(":" in x for x in parts),
                f"Unsafe ZIP path: {name}")
        mode = info.external_attr >> 16
        require(not stat.S_ISLNK(mode), f"Symbolic link in ZIP: {name}")
        require(name not in entries, f"Duplicate ZIP entry: {name}")
        if not info.is_dir():
            entries[name] = info
    return entries

def read_json(archive, name):
    return json.loads(archive.read(name))

def t5_prefix(members, report_name):
    allowed = (T5_PREFIX, T5_ALTERNATE_PREFIX)
    found = [p for p in allowed if p + report_name in members]
    require(len(found) == 1, f"Missing or ambiguous T5 archive layout: {report_name}")
    return found[0]

def valid_t5_report(report):
    return all(report.get(k) is True for k in (
        "all_int8_identical", "all_scales_carry_s", "vector_post_mul_for_rescaled"))

def install_one(archive, entries, prefix, name, root, expected=None):
    require(name in REQUIRED, f"Unrecognized runtime name: {name}")
    matched = {k[len(prefix):]: v for k,v in entries.items()
               if k == prefix + name or k.startswith(prefix + name + "/")}
    require(len(matched) > 1 if name.endswith(".mlmodelc") else
            set(matched) == {name}, f"Incomplete resource {name}")
    require(all(x.startswith(name+"/") for x in matched) if name.endswith(".mlmodelc") else
            True, f"Invalid model bundle {name}")
    if expected is not None:
        require(set(matched) == set(expected), f"Inventory mismatch for {name}")
    require(not (root/name).exists(), f"Duplicate installed resource: {name}")
    for relative, info in sorted(matched.items()):
        dest = root.joinpath(*PurePosixPath(relative).parts)
        dest.parent.mkdir(parents=True, exist_ok=True)
        with archive.open(info) as src, dest.open("xb") as dst:
            shutil.copyfileobj(src, dst, length=1<<20)
        require(dest.stat().st_size == info.file_size, f"Truncated resource: {relative}")
        if expected is not None:
            record = expected[relative]
            require(info.file_size == record["size"] and sha256(dest) == record["sha256"],
                    f"CI checksum mismatch: {relative}")

def process_archive(path, record, root, evidence):
    require(sha256(path) == record["sha256"], f"Artifact hash mismatch: {path.name}")
    with zipfile.ZipFile(path) as archive:
        members = safe_members(archive)
        kind = record["kind"]
        if kind == "blocks":
            manifest = read_json(archive, BLOCK_PREFIX+"conversion-manifest.json")
            require(manifest["source_revision"] == REV and manifest["converter_revision"] == CONVERTER,
                    "Wrong block source revision")
            blocks = manifest["blocks"]
            require([b["block"] for b in blocks] == list(range(record["start"], record["end"]+1)),
                    "Wrong block range")
            for block in blocks:
                i = block["block"]
                facts = block["conversion"]
                require(facts["block"] == i and facts["guards"] is True and facts["fetch_bytes"] == 327313408,
                        f"Unverified block {i}")
                expected = {x["path"]:x for x in block["files"]}
                require(len(expected) == len(block["files"]), "Duplicate block file in manifest")
                install_one(archive,members,BLOCK_PREFIX,f"Block{i:02d}.mlmodelc",root,expected)
            evidence[record["name"]] = manifest
        elif kind == "t5":
            reports = []
            prefix = t5_prefix(members, f'T5Layer{record["start"]:02d}.build.json')
            for i in range(record["start"],record["end"]+1):
                name = f"T5Layer{i:02d}"
                report = read_json(archive,prefix+name+".build.json")
                require(valid_t5_report(report), f"Unverified T5 stage {i}")
                install_one(archive,members,prefix,name+".mlmodelc",root)
                reports.append(report)
            checkpoint_prefix = "upstream/calibration-checkpoint/" if record["end"]==0 else "upstream/verified-checkpoint/"
            if prefix == T5_ALTERNATE_PREFIX:
                checkpoint_prefix = "prior/" + checkpoint_prefix
            checkpoint = read_json(archive,checkpoint_prefix+"checkpoint.json")
            require(checkpoint["layer"]==record["end"] and len(checkpoint["prompts"])==34,
                    "Incomplete T5 reference checkpoint")
            evidence[record["name"]] = reports
        elif kind == "support":
            checks = {}
            for line in archive.read("support-SHA256.txt").decode().splitlines():
                digest, name = line.split("  ",1)
                require(len(digest)==64 and all(c in "0123456789abcdef" for c in digest)
                        and name.startswith("./"), "Invalid support checksum record")
                name=name[2:]
                require(name not in checks and SUPPORT_PREFIX+name in members,
                        "Missing/duplicate support checksum record")
                checks[name] = {"sha256":digest,"size":members[SUPPORT_PREFIX+name].file_size}
            require(set(checks) == {n[len(SUPPORT_PREFIX):] for n in members if n.startswith(SUPPORT_PREFIX)},
                    "Support inventory mismatch")
            for name in REQUIRED:
                if not any(n==name or n.startswith(name+"/") for n in checks):
                    continue
                require(not name.startswith(("Block","T5Layer","T5Final")) and name!="t5_encoder.json",
                        "Unexpected support asset")
                expected={n:v for n,v in checks.items() if n==name or n.startswith(name+"/")}
                install_one(archive,members,SUPPORT_PREFIX,name,root,expected)
            embed = json.loads((root/"t5_embed.json").read_text())
            require(embed["counts"]["rows"]==256384 and embed["max_relative_row_error"]<=embed["threshold"]+1e-6,
                    "Embedding calibration gate failed")
            evidence[record["name"]] = embed
        elif kind == "final":
            prefix = t5_prefix(members,"T5Final.build.json")
            report = read_json(archive,prefix+"T5Final.build.json")
            require(report["prompt_count"]==34 and report["max_relative_error"]<=1e-4
                    and report["weight_bytes"]==8192, "Unverified final layer")
            for n in ("T5Final.mlmodelc","t5_encoder.json"):
                install_one(archive,members,prefix,n,root)
            evidence[record["name"]] = report
        else:
            raise ValueError(f"Unsupported artifact kind: {kind}")
        # Retain source notices, separated from runtime names and hashes.
        notices=root/"licenses"
        notices.mkdir(exist_ok=True)
        for n,info in members.items():
            base=PurePosixPath(n).name
            if base in ("MobileDiffuser-LICENSE","Apple-stable-diffusion-LICENSE",
                        "FastWan-Apache-2.0.txt","FastWan-model-card.md","TAEHV-model-card.md"):
                require(info.file_size<1_000_000,"Oversized license")
                data=archive.read(info)
                p=notices/base
                if p.exists():
                    require(p.read_bytes()==data, f"Inconsistent source notice {base}")
                else:
                    p.write_bytes(data)

def assemble(catalog, archive_dir, destination):
    require(not destination.exists(), "Destination already exists; choose an empty new directory")
    require(catalog["source_revision"]==REV and catalog["converter_revision"]==CONVERTER,
            "Incorrect catalog source revision")
    records=catalog["artifacts"]
    # Confirm coverage before potentially writing many gigabytes.
    require(catalog.get("schema")==1 and catalog.get("complete") is True,
            "Development catalog is not a complete runtime")
    for kind,count in (("blocks",30),("t5",24)):
        covered=[i for r in records if r["kind"]==kind for i in range(r["start"],r["end"]+1)]
        require(sorted(covered)==list(range(count)),f"Incomplete or duplicate {kind} range")
    require(sum(r["kind"]=="support" for r in records)==1 and sum(r["kind"]=="final" for r in records)==1,
            "Support or final stage missing/duplicated")
    names=[r["name"] for r in records]
    require(len(set(names))==len(names),"Duplicate artifact name")
    for name in names:
        require(PurePosixPath(name).name==name and name.endswith(".zip") and "/" not in name and "\\" not in name,
                "Invalid archive name")
    destination.parent.mkdir(parents=True,exist_ok=True)
    # Do not make a partially installed directory selectable in the app.
    with tempfile.TemporaryDirectory(prefix=".wan-stage-",dir=destination.parent) as staging:
        root=Path(staging)/"wan"
        root.mkdir()
        evidence={}
        for r in records:
            process_archive(archive_dir/r["name"],r,root,evidence)
            print("Verified and assembled",r["name"],flush=True)
        require(all((root/n).exists() for n in REQUIRED),"Runtime incomplete; missing "+str([n for n in REQUIRED if not (root/n).exists()]))
        validate_constants(root)
        manifest=inventory(root)
        (root/"resource-manifest.json").write_text(json.dumps(manifest,indent=2)+"\n")
        (root/"conversion-evidence.json").write_text(json.dumps(evidence,indent=2)+"\n")
        root.rename(destination)
    print(json.dumps(dict(stages=59,files=len(manifest["files"]),bytes=sum(x["size"] for x in manifest["files"]),
                          manifest_sha256=sha256(destination/"resource-manifest.json"))))

if __name__=="__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("catalog",type=Path)
    parser.add_argument("archives",type=Path)
    parser.add_argument("destination",type=Path)
    a=parser.parse_args()
    assemble(json.loads(a.catalog.read_text()),a.archives,a.destination)
