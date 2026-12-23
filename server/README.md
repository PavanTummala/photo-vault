# Photo Vault — Face API (MacBook server)

YuNet detection + SFace 128-d embeddings (OpenCV Zoo, Apache-2.0).
The iOS/web app sends a photo, gets face embeddings back, and does
clustering / "all photos of me" locally. Photos are never stored here.

## Run on your MacBook

```sh
cd server
python3 -m venv .venv && .venv/bin/pip install -r requirements.txt
sh fetch-models.sh          # pinned download, SHA-256 verified (~38 MB)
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

## API

```sh
curl localhost:8765/health
curl -H "Authorization: Bearer $FACE_API_TOKEN" \
     --data-binary @photo.jpg localhost:8765/embed
# or JSON: {"image_base64": "..."}
```

Response: `{"faces":[{"bbox":[x,y,w,h],"landmarks":[[x,y]×5],"score":0.9,
"quality":0.9,"embedding":[128 floats]}]}` — embedding L2-normalized.
Cosine similarity **≥ 0.363 = same person** (OpenCV's SFace threshold);
cluster with assign ≥ 0.42 to be safe against merging different people.

## Test

```sh
.venv/bin/python test_embed.py photo1.jpg photo2.jpg   # faces + pairwise similarity
```
