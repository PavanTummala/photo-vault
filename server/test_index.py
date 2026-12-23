#!/usr/bin/env python3
"""Index photos, print people clusters + search/delete checks.
Server must be running. Usage: test_index.py img... """
import json, os, sys, urllib.request
URL = os.environ.get("FACE_API_URL", "http://127.0.0.1:8765")
H = {"Authorization": "Bearer " + os.environ.get("FACE_API_TOKEN", "")}
def call(method, path, data=None, ctype=None):
    h = dict(H);  h.update({"Content-Type": ctype} if ctype else {})
    req = urllib.request.Request(URL + path, data=data, headers=h, method=method)
    return json.load(urllib.request.urlopen(req))
for p in sys.argv[1:]:
    pid = os.path.basename(p)
    r = call("POST", f"/embed?photo_id={pid}", open(p, "rb").read())
    print(pid, len(r["faces"]), "faces, people",
          [f["person_id"] for f in r["faces"]])
people = call("GET", "/people")["people"]
print(f"\n{len(people)} people/clusters:")
for p in people:
    print(f"  person {p['id']} name={p['name']} faces={p['face_count']} "
          f"photos={p['photo_count']}")
if people:
    top = max(people, key=lambda p: p["photo_count"])
    r = call("POST", "/search", json.dumps({"person_id": top["id"]}).encode(),
             "application/json")["results"]
    print(f"\nsearch person {top['id']}:",
          [(x["photo_id"][:12], x["score"]) for x in r])
