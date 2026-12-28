#!/usr/bin/env python3
"""Create runtime-only ZIPs one verified source archive at a time.

Can operate with local archives, or in free CI using two unpublished drafts.
Unlike full assembly, the peak temporary disk use is one original ZIP,
one expanded stage group, and one runtime ZIP. Do not publish from this tool.
"""
from pathlib import Path
import argparse
import hashlib
import json
import shutil
import subprocess
import tempfile
import zipfile
from assemble_runtime import process_archive, require
from resource_manifest import REQUIRED, REV, CONVERTER

MAX_GITHUB_ASSET=2_147_483_648

# Fixed timestamps, file modes and entry order make a retry produce the same
# byte stream from the same verified inputs on the pinned packaging runner.
def zip_entry(name):
    info=zipfile.ZipInfo(name,date_time=(2020,1,1,0,0,0))
    info.create_system=3
    info.external_attr=(0o100644 << 16)
    info.compress_type=zipfile.ZIP_DEFLATED
    info._compresslevel=1
    return info

def zip_file(archive,path,name):
    info=zip_entry(name)
    info.file_size=path.stat().st_size
    with path.open("rb") as src, archive.open(info,"w",force_zip64=True) as dst:
        shutil.copyfileobj(src,dst,length=1<<20)


def file_record(p,root):
    with p.open("rb") as f: digest=hashlib.file_digest(f,"sha256").hexdigest()
    return dict(path=p.relative_to(root).as_posix(),size=p.stat().st_size,sha256=digest)

def validate_catalog(catalog):
    require(catalog.get("schema")==1 and catalog.get("source_revision")==REV and catalog.get("converter_revision")==CONVERTER and catalog.get("complete") is True,
            "A complete, pinned development catalog is required")
    records=catalog["artifacts"]
    require(len({r["name"] for r in records})==len(records),"Duplicate source archive")
    for kind,count in (("blocks",30),("t5",24)):
        covered=[i for r in records if r["kind"]==kind for i in range(r["start"],r["end"]+1)]
        require(sorted(covered)==list(range(count)),f"Incomplete or overlapping {kind} stages")
    require(sum(r["kind"]=="support" for r in records)==1 and sum(r["kind"]=="final" for r in records)==1,
            "Support or final stage missing/duplicated")
    require(all(r["kind"] in ("blocks","t5","support","final") for r in records),"Unknown stage kind")
    return records

def build_shard(source,record,root,target):
    root.mkdir()
    evidence={}
    process_archive(source,record,root,evidence)
    assets=[p for name in REQUIRED if (root/name).exists()
            for p in ([root/name] if (root/name).is_file() else sorted((root/name).rglob("*")))
            if p.is_file()]
    require(len(assets)>0,"No runtime assets in shard")
    files=[file_record(p,root) for p in assets]
    # ZIP64 handles large aggregate sizes; each archive must remain below the
    # GitHub release asset limit. Already-quantized model weights compress poorly.
    with zipfile.ZipFile(target,"x",compression=zipfile.ZIP_DEFLATED,compresslevel=1,allowZip64=True) as archive:
        for p in assets: zip_file(archive,p,p.relative_to(root).as_posix())
    require(target.stat().st_size<MAX_GITHUB_ASSET,"Runtime archive exceeds release limit")
    with zipfile.ZipFile(target) as archive:
        require(archive.testzip() is None and set(archive.namelist())=={f["path"] for f in files},
                "Runtime archive integrity check failed")
    return dict(**file_record(target,target.parent),files=files,sourceArchive=record["name"])

def gh(*args):
    return subprocess.check_output(["gh",*args],text=True)

def draft(repo,tag):
    data=json.loads(gh("release","view",tag,"--repo",repo,"--json","isDraft,assets"))
    require(data["isDraft"] is True,"Only unpublished draft releases are allowed")
    return data

def verify_draft_asset(file,repo,tag,asset):
    expected=file_record(file,file.parent)
    require(int(asset["size"])==expected["size"], "Draft asset size mismatch; will not overwrite")
    digest=asset.get("digest")
    if digest:
        require(digest=="sha256:"+expected["sha256"], "Draft asset digest mismatch; will not overwrite")
    else:
        # Older gh JSON responses omit the server digest. Verify downloaded
        # bytes rather than assuming a matching name/size proves identity.
        with tempfile.TemporaryDirectory(prefix="wan-runtime-verify-") as tmp:
            gh("release","download",tag,"--repo",repo,"--pattern",file.name,"--dir",tmp)
            received=Path(tmp)/file.name
            require(received.is_file() and file_record(received,received.parent)==expected,
                    "Draft asset bytes mismatch; will not overwrite")

def publish_to_draft(file,repo,tag):
    data=draft(repo,tag)
    matches=[a for a in data["assets"] if a["name"]==file.name]
    require(len(matches)<=1,"Duplicate draft asset name")
    if matches:
        verify_draft_asset(file,repo,tag,matches[0])
        print("Reusing verified draft asset",file.name,flush=True)
        return
    gh("release","upload",tag,str(file),"--repo",repo)
    data=draft(repo,tag)
    matches=[a for a in data["assets"] if a["name"]==file.name]
    require(len(matches)==1,"Draft asset was not confirmed")
    verify_draft_asset(file,repo,tag,matches[0])

def run(catalog,local,output,repo=None,source_tag=None,target_tag=None,manifest_output=None):
    records=validate_catalog(catalog)
    online=repo is not None
    if online:
        require(source_tag and target_tag and source_tag!=target_tag,"Separate source and target drafts required")
        draft(repo,source_tag); draft(repo,target_tag)
    else:
        require(local is not None and output is not None,"Local archive and output folders are required")
        output.mkdir(parents=True,exist_ok=True)
    shard_records=[]; all_files={}; license_data={}; encoder_meta=None; support_meta=None
    for i,row in enumerate(records):
        name=row["name"]
        require(Path(name).name==name and name.endswith(".zip") and "\\" not in name,"Invalid input name")
        with tempfile.TemporaryDirectory(prefix="wan-runtime-") as tmp:
            work=Path(tmp)
            if online:
                gh("release","download",source_tag,"--repo",repo,"--pattern",name,"--dir",str(work))
                src=work/name
            else: src=local/name
            pack=work/f"wan-runtime-{i:02d}.zip"
            stage=work/"stage"
            shard=build_shard(src,row,stage,pack)
            for f in shard["files"]:
                require(f["path"] not in all_files,"Duplicate runtime path across archives")
                all_files[f["path"]]=f
            for p in (stage/"licenses").glob("*"):
                b=p.read_bytes()
                require(p.name not in license_data or license_data[p.name]==b,"Inconsistent source license")
                license_data[p.name]=b
            if row["kind"]=="support":
                support_meta=json.loads((stage/"t5_embed.json").read_text())
                sampler=json.loads((stage/"sampler.json").read_text())
            if row["kind"]=="final":
                encoder_meta=json.loads((stage/"t5_encoder.json").read_text())
            if online: publish_to_draft(pack,repo,target_tag)
            else:
                require(not (output/pack.name).exists(),"Local output already exists")
                shutil.move(pack,output/pack.name)
            shard_records.append(shard)
            print("Packaged verified runtime shard",pack.name,shard["size"],flush=True)
    require(set(f.split("/")[0] for f in all_files)==set(REQUIRED),"Incomplete runtime file coverage")
    require(encoder_meta and encoder_meta["layers"]==24 and encoder_meta["R"]==1024 and encoder_meta["S"]==256 and encoder_meta["dim"]==4096,
            "Incorrect T5 final metadata")
    require(support_meta and support_meta["vocab"]==256384 and support_meta["dim"]==4096,
            "Incorrect embedding metadata")
    require(sampler["timesteps"]==[1000,757,522] and len(sampler["sigmas"])==3,"Incorrect sampler metadata")
    sizes={k:v["size"] for k,v in all_files.items()}
    require(sizes["t5_embed.int8"]==256384*4096 and sizes["t5_embed_rowscale.f32"]==256384*4,"Incorrect embedding file dimensions")
    n=sizes["t5_embed_fallback_ids.i32"]
    require(n%4==0 and sizes["t5_embed_fallback_rows.f16"]==n//4*4096*2,"Incorrect fallback file dimensions")
    for name in ("rope_cos.bin","rope_sin.bin"): require(sizes[name]==8190*128*4,"Incorrect RoPE dimensions")
    for t in (1000,757,522):
        require(sizes[f"mod_t{t}.bin"]==6*3072*4 and sizes[f"head_t{t}.bin"]==2*3072*4,"Incorrect timestep constants")
    ordered=[all_files[k] for name in REQUIRED for k in sorted(all_files) if k==name or k.startswith(name+"/")]
    manifest=dict(schema=1,modelRevision=REV,converterRevision=CONVERTER,files=ordered)
    with tempfile.TemporaryDirectory(prefix="wan-runtime-index-") as tmp:
        root=Path(tmp)
        resource=root/"resource-manifest.json"
        resource.write_text(json.dumps(manifest,indent=2)+"\n")
        notices=root/"wan-runtime-notices.zip"
        with zipfile.ZipFile(notices,"x",compression=zipfile.ZIP_DEFLATED) as z:
            for key,b in sorted(license_data.items()): z.writestr(zip_entry(key),b)
        require(license_data,"No source notices were retained")
        distribution=root/"distribution-manifest.json"
        distribution.write_text(json.dumps(dict(schema=1,sourceRevision=REV,converterRevision=CONVERTER,
            shards=shard_records,resourceManifest=file_record(resource,root),notices=file_record(notices,root)),indent=2)+"\n")
        for p in (resource,notices,distribution):
            if online:
                publish_to_draft(p,repo,target_tag)
                if manifest_output is not None:
                    manifest_output.mkdir(parents=True,exist_ok=True)
                    dest=manifest_output/p.name
                    require(not dest.exists(), "Manifest output already exists")
                    shutil.copyfile(p,dest)
            else:
                require(not (output/p.name).exists(),"Local output already exists")
                shutil.move(p,output/p.name)
    print("Complete 59-stage runtime packaging verified; draft assets are not a released app.")

if __name__=="__main__":
    p=argparse.ArgumentParser()
    p.add_argument("catalog",type=Path)
    p.add_argument("--local-archives",type=Path)
    p.add_argument("--output-directory",type=Path)
    p.add_argument("--repo")
    p.add_argument("--source-draft")
    p.add_argument("--target-draft")
    p.add_argument("--manifest-output-directory",type=Path)
    a=p.parse_args()
    run(json.loads(a.catalog.read_text()),a.local_archives,a.output_directory,a.repo,a.source_draft,a.target_draft,a.manifest_output_directory)
