#!/usr/bin/env python3
"""Faces per photo + pairwise cosine similarity (server must be running,
or set FACE_API_URL). Usage: test_embed.py img... """
import json, os, sys, urllib.request
URL = os.environ.get("FACE_API_URL", "http://127.0.0.1:8765")
faces = []
for p in sys.argv[1:]:
    req = urllib.request.Request(URL + "/embed", data=open(p, "rb").read(),
        headers={"Authorization": "Bearer " + os.environ.get("FACE_API_TOKEN", "")})
    r = json.load(urllib.request.urlopen(req))["faces"]
    print(os.path.basename(p), len(r), "faces", [f["score"] for f in r])
    faces += [(os.path.basename(p)[:8], f["embedding"]) for f in r]
sims = [sum(a*b for a, b in zip(faces[i][1], faces[j][1]))
        for i in range(len(faces)) for j in range(i+1, len(faces))]
if sims:
    sims.sort()
    print(f"pairwise sim: min {sims[0]:.3f} median {sims[len(sims)//2]:.3f} "
          f"max {sims[-1]:.3f}  (>=0.363 same person)")
