# Photo Vault — Face API (MacBook server)

YuNet detector + EdgeFace-XS face (512-d) + MobileCLIP2-S0 semantic (512-d).
**Personal research only** — MobileCLIP2 Apple AMLR research-only weights,
EdgeFace-XS weights CC-BY-NC-SA-4.0; not commercial/public-product use.
indexed in SQLite on the Mac. **Photos are never stored** — only face
embeddings + bounding boxes, keyed by the app's `photo_id`.

## Architecture

```
iPhone / web app                     MacBook (this server)
─────────────────                    ─────────────────────
add photo → vault blob (local)
send small copy + photo_id  ──────▶  POST /embed
                                       YuNet: detect all faces
                                       align 112×112 → EdgeFace embedding
                                       store in SQLite, assign to a
                                       person cluster (sim ≥ 0.42,
                                       else new Person N)
                              ◀──────  faces[{person_id, bbox, embedding}]
search "all photos of me"   ──────▶  POST /search {person_id}
                              ◀──────  photo_ids ranked by similarity
name a cluster              ──────▶  POST /people/{id}/name {"name":"Naveen"}
delete photo                ──────▶  DELETE /photos/{photo_id}
```

Embeddings live in `faces.db` beside `app.py` (override `FACE_DB`).
Re-embedding the same `photo_id` replaces its faces. Deleting a photo
removes its faces; empty unnamed clusters are cleaned up. Search is
cosine over the index (nearest member wins), so it stays fast and the
photo itself is never needed again after indexing.

## Run on your MacBook

```sh
cd server
python3 -m venv .venv && .venv/bin/pip install -r requirements.txt
sh fetch-models.sh          # pinned download, SHA-256 verified (~113 MB)
FACE_API_TOKEN=pick-a-long-secret .venv/bin/python app.py
# face api on 0.0.0.0:8765
```

## Reach it from iPhone

- **Same Wi-Fi:** `http://<macbook-LAN-IP>:8765` (System Settings → Wi-Fi → Details).
  Plain HTTP on LAN; iOS app needs an ATS exception for local networking.
- **Anywhere (recommended):** install [Tailscale](https://tailscale.com) on
  MacBook + iPhone, then use `http://<macbook-tailscale-name>:8765`.
  Encrypted, no port-forwarding, works off home Wi-Fi.

Keep the token secret; anyone with it + network reach can call the API.
All endpoints except `/health` require `Authorization: Bearer $FACE_API_TOKEN`.

## API

```sh
curl localhost:8765/health
# index a photo (raw bytes; or JSON {"image_base64": "...", "photo_id": "X"})
curl -H "Authorization: Bearer $FACE_API_TOKEN" \
     --data-binary @photo.jpg "localhost:8765/embed?photo_id=IMG_001"
# without photo_id: embed only, nothing stored
curl -H "Authorization: Bearer $FACE_API_TOKEN" localhost:8765/people
curl -H "Authorization: Bearer $FACE_API_TOKEN" -H 'Content-Type: application/json' \
     -d '{"name":"Naveen"}' localhost:8765/people/3/name
curl -H "Authorization: Bearer $FACE_API_TOKEN" -H 'Content-Type: application/json' \
     -d '{"person_id":3}' localhost:8765/search
# or {"embedding":[512 floats], "threshold":0.42, "limit":100}
curl -X DELETE -H "Authorization: Bearer $FACE_API_TOKEN" \
     localhost:8765/photos/IMG_001
```

`/embed` → `{"photo_id": ..., "faces":[{"face_id":1,"person_id":3,
"bbox":[x,y,w,h],"landmarks":[[x,y]×5],"score":0.9,"quality":0.9,
"embedding":[512 floats]}]}` — embedding L2-normalized.
`/people` → `{"people":[{"id":3,"name":"Naveen","face_count":8,
"photo_count":6,"photo_ids":[...]}]}`.
`/search` → `{"results":[{"photo_id":...,"score":0.91,"face_id":1,
"person_id":3}]}` ranked by similarity, best face per photo.

Cosine similarity **≥ 0.35** (`/search` default). Cluster assignment uses
**≥ 0.42** (`FACE_ASSIGN_SIM`, benchmark-stable 0.30–0.50 for EdgeFace);
faces under 7% frame width are indexed but never join a Person; a face that
doesn't join stays its own Person and can still be found via `/search`
at the lower threshold, or named/merged later.

## Test

```sh
.venv/bin/python test_embed.py photo1.jpg photo2.jpg  # faces + pairwise sim
.venv/bin/python test_index.py photo*.jpg             # index + clusters + search
```

Semantic: `POST /text-embed {text}`, `POST /semantic-search {text, person_id|face_embedding}` (face intersect ≥0.42, rank 0.8·CLIP+0.2·face), `POST /embed/batch`. `/embed` also returns `clip_embedding`, zero-shot `tags`/`subtitle`, timings.

Few-shot: `/semantic-search` returns `prompts[]` when clip score <0.24 or
face score <0.52 (ambiguous band); `POST /feedback` yes/no updates the
query prototype (semantic) or enrolls the face into the person (face).
Web client stores its own prototype locally and teaches from Yes/No cards.

Cache/latency: content-hash (SHA-256) embedding LRU cache (256 entries,
`X-Cache: HIT/MISS`, `cache` field, ms.total), text-query LRU (512) +
client localStorage text cache, semantic-search result cache (invalidated
on store/feedback), model+label warm-up thread at startup (`/health.warm`,
`/health.cache` stats), `Server-Timing` header, batch skips cached items.
