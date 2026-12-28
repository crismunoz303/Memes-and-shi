"""Publish only the previously authenticated, exact FastWan model-only draft.

The user granted approval to publish these 13 public model packs and the
three matching index/notices assets. No other draft is edited.
"""
from __future__ import annotations
import hashlib
import json
import re
import subprocess
import tempfile
import time
import urllib.request
from pathlib import Path
from urllib.parse import quote, urlparse

REPO = "crismunoz303/Memes-and-shi"
TAG = "native-runtime-verified-staging"
SOURCE_TAG = "native-model-development-staging"
PUBLIC_HOSTS = {"github.com", "release-assets.githubusercontent.com", "objects.githubusercontent.com"}
SMALL = {"distribution-manifest.json", "resource-manifest.json", "wan-runtime-notices.zip"}
EXPECTED = Path(__file__).with_name("verified-release-expected.json")
DIST_SHA = "c4a9681f76db94600568c8e5d20b3ed46479a866ca8ce5052378b2af623bef1f"
RESOURCE_SHA = "d7c4f4bec7dade10c0f9c2b03ce3d330324ef82842e720483b91368c2fcf9b76"
NOTICE_SHA = "c9f40db1808e305408fd31eb8c00f6005ae581fe3392811b8fc48a2f898a75cb"

def require(ok, message):
    if not ok: raise RuntimeError(message)

def read_expected(path=EXPECTED):
    records=json.loads(path.read_text())
    names={f"wan-runtime-{i:02d}.zip" for i in range(13)} | SMALL
    require(isinstance(records,list) and len(records)==16, "Expected exactly 16 release assets")
    records={x["path"]:x for x in records}
    require(set(records)==names and len(records)==16, "Unexpected verified inventory")
    for name,x in records.items():
        require(set(x)=={"path","size","sha256"} and x["path"]==name
                and re.fullmatch(r"[a-zA-Z0-9_.-]+",name)
                and type(x["size"]) is int and 0<x["size"]<2_147_483_648
                and re.fullmatch(r"[0-9a-f]{64}",x["sha256"]), "Invalid pinned asset record")
    for name,sha in [("distribution-manifest.json",DIST_SHA),("resource-manifest.json",RESOURCE_SHA),("wan-runtime-notices.zip",NOTICE_SHA)]:
        require(records[name]["sha256"]==sha, "Manifest digest differs from app pin")
    require(sum(records[n]["size"] for n in names-SMALL)==9_551_519_315,"Wrong total model pack bytes")
    return records

def gh(*args):
    return subprocess.check_output(["gh",*args],text=True)

def api_pages(path):
    pages=json.loads(gh("api","--paginate","--slurp",path))
    require(isinstance(pages,list) and all(isinstance(p,list) for p in pages), "Unexpected GitHub paginated response")
    return [r for page in pages for r in page]

def find_release():
    releases=api_pages(f"repos/{REPO}/releases?per_page=100")
    matching=[r for r in releases if r["tag_name"]==TAG]
    source=[r for r in releases if r["tag_name"]==SOURCE_TAG]
    require(len(matching)==1,"The approved model release tag was not found uniquely")
    require(len(source)==1 and source[0]["draft"] is True,"Unpublished source draft must remain private")
    release=matching[0]
    require(type(release["id"]) is int and release["id"]!=source[0]["id"],"Unexpected release identity")
    return release

def validate_assets(assets, expected):
    names=[a["name"] for a in assets]
    require(len(names)==len(set(names)) and set(names)==set(expected),"Unexpected, missing or duplicate asset on approved release; will not publish")
    missing=[]
    for a in assets:
        n=a["name"]; r=expected[n]
        require(a["state"]=="uploaded" and a["size"]==r["size"],f"Asset not ready or wrong size: {n}")
        digest=a.get("digest")
        if digest: require(digest=="sha256:"+r["sha256"],f"GitHub digest mismatch: {n}")
        else: missing.append(n)
    return missing

def verify_file(path, record):
    require(path.is_file() and path.stat().st_size==record["size"],f"Wrong file size: {record['path']}")
    sha=hashlib.sha256()
    with path.open("rb") as f:
        while chunk:=f.read(8*1024*1024): sha.update(chunk)
    require(sha.hexdigest()==record["sha256"],f"Wrong file digest: {record['path']}")

def download_authenticated(name,expected):
    with tempfile.TemporaryDirectory(prefix="verify-wan-asset-") as temp:
        gh("release","download",TAG,"--repo",REPO,"--pattern",name,"--dir",temp)
        verify_file(Path(temp)/name,expected[name])
    print(f"Exact bytes verified: {name}",flush=True)

def remote_public_probe(name,record):
    url=f"https://github.com/{REPO}/releases/download/{TAG}/{quote(name,safe='')}"
    headers={"User-Agent":"MemesStudio-verified-runtime-check/1.0","Accept-Encoding":"identity"}
    if name not in SMALL: headers["Range"]="bytes=0-0"
    request=urllib.request.Request(url,headers=headers)
    with urllib.request.urlopen(request,timeout=120) as r:
        final=urlparse(r.geturl())
        require(final.scheme=="https" and final.hostname in PUBLIC_HOSTS,f"Unapproved download redirect: {name}")
        if name in SMALL:
            require(r.status==200,f"Public metadata fetch failed: {name}")
            data=r.read(record["size"]+1)
            require(len(data)==record["size"] and hashlib.sha256(data).hexdigest()==record["sha256"],f"Public metadata digest mismatch: {name}")
        else:
            require(r.status in (200,206),f"Public archive fetch failed: {name}")
            if r.status==206:
                require(r.headers.get("Content-Range")==f"bytes 0-0/{record['size']}",f"Public archive total size mismatch: {name}")
            else:
                require(r.headers.get("Content-Length")==str(record["size"]),f"Public archive total size mismatch: {name}")
            require(len(r.read(1))==1,f"Public archive unreadable: {name}")
    print(f"Anonymous public endpoint verified: {name}",flush=True)

def run(publish=False):
    expected=read_expected()
    release=find_release();identity=release["id"]
    assets=lambda: api_pages(f"repos/{REPO}/releases/{identity}/assets?per_page=100")
    missing=validate_assets(assets(),expected)
    print(f"Exact 16-asset release allowlist verified; model bytes 9551519315; draft={release['draft']}",flush=True)
    # Independently verify all three small files. If a server digest is missing,
    # verify the entire corresponding shard's bytes, one at a time, never overwrite.
    for name in sorted(SMALL|set(missing)): download_authenticated(name,expected)
    current=find_release()
    require(current["id"]==identity and current["draft"]==release["draft"],"Release identity/state changed during verification")
    require(set(validate_assets(assets(),expected))<=set(missing),"Asset digest metadata changed; will not publish")
    if current["draft"]:
        require(publish, "Explicit user-approved publication switch required")
        notes=Path(__file__).with_name("verified-release-notes.md")
        gh("release","edit",TAG,"--repo",REPO,"--draft=false","--prerelease","--latest=false","--title","FastWan2.2 verified iPhone model download packs","--notes-file",str(notes))
        print("Published only the approved model-only release.",flush=True)
    current=find_release()
    require(current["id"]==identity and current["draft"] is False and current["prerelease"] is True,"Published model release not confirmed")
    validate_assets(assets(),expected)
    # Check exact anonymous endpoints, including response lengths for large
    # archives, without downloading/duplicating all 9.55 GB on the CI runner.
    for name,r in expected.items():
        for attempt in range(4):
            try:
                remote_public_probe(name,r)
                break
            except Exception as e:
                if attempt==3: raise
                print(f"Waiting for public asset {name}: {type(e).__name__}",flush=True)
                time.sleep(8*(attempt+1))
    print("Verified 13 public model packs and all three exact metadata/notices endpoints. No device-generation claim.",flush=True)

if __name__=="__main__":
    import argparse
    p=argparse.ArgumentParser()
    p.add_argument("--publish-user-approved",action="store_true")
    run(p.parse_args().publish_user_approved)
