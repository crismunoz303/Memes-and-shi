#!/usr/bin/env python3
"""Optional desktop downloader for the exact selected public Qwen assets.

No API key, login, user reference video, or personal data is transmitted. Only
the pinned public model and tokenizer are downloaded, with per-file SHA-256
and atomic completion. The app can then read this local folder via Files.
"""
import argparse
import hashlib
import json
from pathlib import Path, PurePosixPath
import re
import urllib.request
import urllib.parse
import shutil

SOURCE={
    "qwen":("mlboydaisuke/qwen3-vl-2b-stateful-coreml","d6b9724596491d268b1688ef606263be2471563f"),
    "qwen-tokenizer":("Qwen/Qwen3-VL-2B-Instruct","89644892e4d85e24eaac8bacfd4f463576704203"),
}
CATALOG=Path(__file__).with_name("qwen-resource-catalog.json")

def require(ok,message):
    if not ok: raise ValueError(message)

def digest(file):
    with file.open("rb") as f: return hashlib.file_digest(f,"sha256").hexdigest()

def verify(file,r):
    return file.is_file() and not file.is_symlink() and file.stat().st_size==r["size"] and digest(file)==r["sha256"]

def destination(root,r):
    parts=r["path"].split("/")
    require(len(parts)>1 and all(p not in ("",".","..") and "\\" not in p and ":" not in p for p in parts),"Unsafe resource path")
    key=parts[0]
    require(key in SOURCE and (r["repo"],r["revision"])==SOURCE[key],"Unexpected model source")
    require(r["sourcePath"]=="/".join(parts[1:]),"Mismatched source path")
    require(isinstance(r["size"],int) and r["size"]>0 and re.fullmatch("[a-f0-9]{64}",r["sha256"]),"Invalid resource hash or size")
    path=root
    for p in parts:
        path=path/p
        require(not path.is_symlink(),f"Symbolic link in install location: {path}")
    return path

def download(root,r,verify_only=False):
    file=destination(root,r)
    if file.exists():
        require(verify(file,r),f"Existing file does not match pinned asset; move it aside: {file}")
        return
    require(not verify_only,f"Missing resource: {file}")
    file.parent.mkdir(parents=True,exist_ok=True)
    temp=file.with_name(file.name+".part")
    require(not temp.is_symlink(),f"Symbolic link: {temp}")
    size=temp.stat().st_size if temp.exists() else 0
    require(size<=r["size"],f"Partial file too long: {temp}")
    if size==r["size"]:
        require(verify(temp,r),f"Invalid completed partial file: {temp}")
        temp.rename(file)
        return
    url=f'https://huggingface.co/{r["repo"]}/resolve/{r["revision"]}/{urllib.parse.quote(r["sourcePath"],safe="/")}'
    headers={"User-Agent":"Sensei local model installer/1.0","Accept-Encoding":"identity"}
    if size: headers["Range"]=f"bytes={size}-"
    with urllib.request.urlopen(urllib.request.Request(url,headers=headers),timeout=90) as response:
        require(response.geturl().startswith("https://"),"Non-HTTPS asset redirect")
        status=response.status
        if status==206:
            cr=response.headers.get("Content-Range","")
            require(cr==f"bytes {size}-{r['size']-1}/{r['size']}","Unexpected resumed byte range")
            mode="ab"
        elif status==200:
            mode="wb";size=0
        else:
            raise ValueError(f"Unexpected HTTP status: {status}")
        with temp.open(mode) as out:
            while chunk:=response.read(1<<20):
                size+=len(chunk)
                require(size<=r["size"],"Asset exceeds pinned size")
                out.write(chunk)
    require(verify(temp,r),f"Incomplete or corrupted download: {temp}")
    require(not file.exists(),"Destination appeared during download")
    temp.rename(file)

def run(root,verify_only=False):
    data=json.loads(CATALOG.read_text())
    require(data["schema"]==1 and len(data["files"])==28,"Incomplete pinned catalog")
    paths=[r["path"] for r in data["files"]]
    require(len(set(paths))==len(paths),"Duplicate resource path")
    root.mkdir(parents=True,exist_ok=True)
    require(not root.is_symlink(),"Symbolic link model root")
    for r in data["files"]: destination(root,r)
    if not verify_only:
        remaining=sum(r["size"] for r in data["files"] if not destination(root,r).exists())
        require(shutil.disk_usage(root).free>=remaining,"Not enough free space for the selected model files")
    for i,r in enumerate(data["files"],1):
        download(root,r,verify_only)
        print(f"{i}/28 verified {r['path']}",flush=True)
    print(f"Verified {len(paths)} files, {sum(r['size'] for r in data['files'])} bytes.")

if __name__=="__main__":
    p=argparse.ArgumentParser()
    p.add_argument("model_root",type=Path)
    p.add_argument("--verify-only",action="store_true")
    args=p.parse_args()
    run(args.model_root,args.verify_only)
