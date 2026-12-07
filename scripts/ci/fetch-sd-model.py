#!/usr/bin/env python3
"""Download a compiled Core ML Stable Diffusion resource folder from Hugging Face (CI only; build-time test asset).
Usage: fetch-sd-model.py REPO_ID DEST_DIR  -> prints the resource folder path on the last line."""
import hashlib, os, sys, zipfile
from huggingface_hub import HfApi, hf_hub_download, snapshot_download

repo, dest = sys.argv[1], sys.argv[2]
prefer = sys.argv[3].lower() if len(sys.argv) > 3 and sys.argv[3] else ""
files = HfApi().list_repo_files(repo)
print(f"{repo}: {len(files)} files", file=sys.stderr)
for f in files[:80]: print("  ", f, file=sys.stderr)

def folder_score(prefix):
    p = prefix.lower(); s = 0
    if "compiled" in p: s += 4
    if "split_einsum" in p or "split-einsum" in p: s += 2
    if "controlnet" in p or "packages" in p: s -= 10
    if prefer and prefer in p: s += 20
    return s

# Case 1: unpacked resource folders (contain Unet*.mlmodelc/… and merges.txt)
prefixes = set()
for f in files:
    for marker in ("/Unet.mlmodelc/", "/UnetChunk1.mlmodelc/"):
        if marker in f: prefixes.add(f.split(marker)[0])
    if f.startswith("Unet.mlmodelc/"): prefixes.add("")
prefixes = [p for p in prefixes if any(x == (p + "/merges.txt" if p else "merges.txt") for x in files)]
if prefixes:
    best = sorted(prefixes, key=folder_score, reverse=True)[0]
    pattern = (best + "/*") if best else "*"
    print(f"Downloading folder '{best}'", file=sys.stderr)
    root = snapshot_download(repo, allow_patterns=[pattern], local_dir=dest)
    res = os.path.join(root, best) if best else root
else:
    zips = [f for f in files if f.endswith(".zip") and "compiled" in f.lower()]
    if not zips: sys.exit("No compiled Core ML resources found in " + repo)
    z = sorted(zips, key=folder_score, reverse=True)[0]
    print(f"Downloading archive {z}", file=sys.stderr)
    path = hf_hub_download(repo, z, local_dir=dest)
    out = os.path.join(dest, "unzipped"); zipfile.ZipFile(path).extractall(out)
    res = None
    for r, ds, fs in os.walk(out):
        if "merges.txt" in fs and any(d.startswith("Unet") for d in ds): res = r; break
    if not res: sys.exit("Archive did not contain a resource folder")

# Manifest checksum (what the Model Center verifies after an on-device download)
h = hashlib.sha256(); total = 0
for r, ds, fs in sorted(os.walk(res)):
    ds.sort()
    for f in sorted(fs):
        p = os.path.join(r, f); rel = os.path.relpath(p, res)
        fh = hashlib.sha256(open(p, "rb").read()).hexdigest(); total += os.path.getsize(p)
        h.update(f"{rel}:{fh}\n".encode())
print(f"resource size {total/1e9:.2f} GB, manifest sha256 {h.hexdigest()}", file=sys.stderr)
with open(os.path.join(dest, "manifest.txt"), "w") as m: m.write(f"repo={repo}\nfolder={os.path.relpath(res, dest)}\nbytes={total}\nmanifest_sha256={h.hexdigest()}\n")
print(res)
