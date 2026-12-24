# Photo Vault — one blob, searchable, previewable

Turn a photo/video library into a single portable `.vault` blob that you can
**search and preview without decoding it**, then decode only what you share.

> Tyniy and PhotoShrink make files smaller. Photo Vault turns your whole
> library into one searchable, previewable vault — find any person, peek at
> any region or moment, and only decode what you actually send.

## Brief

Photo Vault compresses selected photos/videos into one portable,
encrypted `.vault` blob, indexes faces and thumbnails first, and lets
you search, preview regions, and scrub videos **without decoding the
archive**. Only the item you share is decoded, then the temp copy is
deleted. Native iOS + macOS (Mac Catalyst) app + desktop core; zero network, zero third-party
code; product-grade design (tab bar, storage hero, labeled buttons)
faithful to its surreal minimalism — Italiana/Cormorant Garamond.

| Feature | How it works | Why it matters |
|---|---|---|
| One blob | Independently extractable chunks + manifest in a single file | Own, back up, and move your archive; one bad chunk never kills it |
| Face search inside the blob | SFace 128-d embeddings (flip-augmented) in the index; query matches the index only; multiple enrollments per person, closest wins, cosine ≥ 0.32 | Find every photo of a person without decoding anything |
| Clustering-first people | All faces cluster into unknown Person groups; naming a cluster — or uploading a named photo that falls into it — names the whole cluster; multi-face photos join several clusters, selecting two people intersects; strict membership — a photo counts only if an indexed face in it belongs to the cluster (no maybe/closest in person results); prominence gate — only clear faces (relative size + detection score + sharpness + centrality) seed/join a Person, background/small/blurry faces are not clustered at all, chips explain overlap ("3 photos · with Person 2 in 3"), Storage diagnostics collapsed under Details | People appear before you name them; "is this you?" confirms a cluster as Me |
| Invisible indexing | Background at import + resume on unlock, faces first, parallel on Neural Engine, recent first, progressive counts, hash-dedupe copies indexes, failures retry (never silently "checked"); diagnostics only in Storage | Search is index-only milliseconds; indexing never blocks or nags |
| Semantic search | Web/API: TinyCLIP-40M (MIT) 512-d image+text embeddings, int8 vision+text; native: Vision labels + OCR | Ask "me in black jacket": face cluster intersected with CLIP ranking — vectors never added |
| Draw-to-reveal region | Gallery + photo open blurred; scratch directly on a filtered tile or in the full viewer (same strokes both ways), only tiles under the stroke decode, exact % badge live; tap opens full, vertical drag scrolls | Decoding is your decision: peek at detail reading kilobytes, then share the region, decode fully, or reset the blur |
| Video preview | 360p proxy + storyboard strip alongside the 1080p HEVC chunk | Scrub and watch before deciding to decode/send |
| Decode-on-share | Selected item decoded to a protected temp file, deleted after | Originals stay compressed; storage stays saved |
| Verify before delete | SHA-256 + decode check on every chunk | Originals are deleted only after the vault copy is proven good |
| Security | AES-256-GCM chunks, Face ID lock, biometric Keychain key, no network | Nothing leaves the phone; nothing for outsiders to hijack |
| Storage page | Minimal: total memory saved hero, monthly blurry-vs-gallery saving (opened/shared once a week, ~15% revealed, decoded copy kept that day), per-photo original → compressed; diagnostics/API/clear collapsed under Details | See the saving at a glance, no clutter |
| Design | Search-first home ("show all images on my birthday"), tab bar + storage hero + labeled buttons over Rothko fields, Magritte orb, Italiana/Cormorant; clean rectangular results grid | Ask in words, filter first, gallery second |

## Diagrams

### Architecture

```mermaid
flowchart TB
    subgraph iOS["iOS app (SwiftUI)"]
        V["Views - lock, vault wall, people, preview"]
        VS["VaultStore"]
        MI["MediaImporter - PhotoKit"]
        FS["FaceSearch - Vision"]
        CB["CryptoBox - AES-256-GCM"]
        KM["KeyManager - Keychain + Face ID"]
        V --> VS
        MI --> VS
        FS --> VS
        VS --> CB
        CB --> KM
    end
    subgraph Desktop["Desktop core (Python)"]
        V2["vault2.py - pack, search, region, extract, verify"]
        DM["make_demo.py - HTML demo"]
    end
    BLOB["library.vault - one portable blob"]
    VS --> BLOB
    V2 --> BLOB
    BLOB --> DM
```

### Blob format

```mermaid
flowchart LR
    M["manifest - encrypted on iOS<br/>metadata, phash, face embeddings, tile map"]
    M --> T["thumbs - browse and search previews"]
    M --> TI["tiles - 640px HEIC or AVIF photo archive"]
    M --> VD["media - 1080p HEVC video chunk"]
    M --> PX["proxy - 360p video preview"]
    M --> SB["storyboard - 1 fps scrub strip"]
```

### Flow

```mermaid
flowchart LR
    A["Import"] --> B["Background index: faces, labels, clusters (invisible)"]
    B --> C["Compress to tiles / HEVC"]
    C --> D["Verify hashes + decode"]
    D --> E["Delete originals"]
    F["Search by face / cluster / meaning"] --> G["Scratch tile or photo: only stroked tiles decode"]
    G --> H["Decode on share"]
    H --> I["Delete temp copy"]
```

### App screens

```mermaid
stateDiagram-v2
    [*] --> Lock
    Lock --> Search: Face ID
    Search --> Results: type a query, filter chips
    Search --> Results: people + Person clusters below search bar
    Results --> Results: scratch a blurred tile inline
    Results --> Preview: tap a photo (blurred)
    Preview --> Preview: draw zigzag, tiles under stroke decode
    Preview --> Share: share revealed region or decode fully
    Share --> Results: temp deleted
    Search --> Lock: lock tab / background
```

## The idea

You select, say, 100 photos and 20 videos. The app:

1. **Indexes first** — face embeddings, perceptual hash, metadata, thumbnails.
2. **Compresses** to balanced archive quality (great on a phone/Instagram,
   not lossless): photos capped at 2560px, videos at 1080p.
3. **Packs everything into one `.vault` blob** with independently
   extractable chunks, so one corrupt chunk never kills the archive.
4. **Verifies** hashes and decoding before you delete the originals.
5. Days later — a friend's birthday — you give it his photo, it searches
   the **index only** and shows matching thumbnails — blurred. You open
   one, draw a zigzag to reveal only the tiles under your finger (watch
   the KB-decoded meter), then decide: share that region, decode fully,
   or reset the blur. The
   temporary copy is deleted after sending; the blob never inflates.

## Differentiators

| | Tyniy | PhotoShrink | **Photo Vault** |
|---|---|---|---|
| Goal | Visually identical, in Apple Photos | Smaller library inside its app | One portable, searchable blob |
| Photo cap | Mostly full resolution (jpegli) | 1920px HEIC | 2560px AVIF tiles |
| Video | HEVC, visually identical | 1080p HEVC | 1080p HEVC + 360p proxy + storyboard |
| Face/person search | No | No | **Yes, inside the blob** |
| Selected-region view | No | No | **Yes, tile decode** |
| Video preview before decode | No | No | **Storyboard + proxy** |
| If you delete the app | Files stay in Photos | Library data is deleted | Blob is a file you own/back up |

Compression alone is a commodity — this project competes on the blob,
search, and preview experience, with competitive state-of-the-art codecs.

## Measured results

Sample set: 12 real 4032×3024 photos (14.04 MB) + 1 synthetic 4K clip.

| Mode | Result | Saved |
|---|---:|---:|
| Visually-identical re-encode (WebP q92, full res) | 19.16 MB | −36.5% (bigger!) |
| Balanced WebP q82, 2560px | 6.09 MB | 56.6% |
| PhotoShrink-style 1920px proxy | ~3.98 MB | ~71.6% |
| **Vault AVIF tiles, 2560px** | **2.71 MB** | **80.7%** (avg 0.23 MB/photo) |

- Region demo: a 640×640 region decoded from 2 tiles, reading **18 KB**
  of a 0.43 MB photo — the rest of the blob untouched.
- Face search: query photo matched itself at cosine **1.0**, index only.
- Whole sample library: 59.66 MB → 5.54 MB (video was synthetic; the
  photo numbers are the transferable ones).
- Extrapolated example (100 photos + 20×30s 4K videos, ~2.0 GB):
  ~23 MB photos + ≤450 MB video ≈ **475 MB, ~76% saved**.

Full methodology and caveats: [docs/RESULTS.md](docs/RESULTS.md).

## Stack

Everything is free and open:

| Layer | Choice | Why |
|---|---|---|
| Photo codec | **AVIF** via libaom (`ffmpeg -c:v libaom-av1 -crf 30`) | ~2.3× smaller than WebP q82 at comparable quality |
| Photo layout | **640px AVIF tiles** | Tiles *are* the archive; region view decodes only intersecting tiles, no duplicate full copy |
| Video codec | **HEVC** via libx265 (CRF 23, 1080p, 6 Mbps cap) | State-of-the-art, hardware-decodable everywhere |
| Video preview | 360p H.264 proxy + 1 fps storyboard sprite | Scrub/watch without decoding the archive chunk |
| Face search | **YuNet** detector + **SFace** embeddings (OpenCV Zoo, Apache-2.0) | On-device, 128-d embeddings in the manifest index |
| Similarity/dedupe | Perceptual hash (dHash) | Near-duplicate and similar-image detection |
| Container | Stored ZIP with `manifest.json` | Independently extractable chunks, SHA-256 per item |
| Language | Python 3 + Pillow + ffmpeg | Product core / reference implementation |
| Demo | Generated static HTML (`make_demo.py`) | Browse/search the blob, storyboard included |

### iOS app

Swift + SwiftUI, PhotoKit import/deletion, ImageIO HEIC tiles,
AVFoundation HEVC video, SFace face search (Vision landmarks + 128-d embeddings; upload or camera photo of a person, search-only and not stored unless saved as a named person, combined with text filters; "photos of me"/"my birthday" enroll your own face on-device first), per-chunk AES-256-GCM
with a biometric-gated Keychain key, decode-on-share with temp-file
cleanup. See [docs/IOS.md](docs/IOS.md).

## Download / build the app

**macOS (build it yourself, one command):**

```bash
git clone https://github.com/PavanTummala/photo-vault.git
cd photo-vault
sh scripts/build-macos.sh   # builds build/PhotoVault.app and opens it
```

**iOS:** `sh scripts/build-ios.sh` compile-checks for the simulator;
installing on your iPhone is Xcode + free Personal Team, Cmd+R.
Exact steps, GitHub Releases download-button route, and CI artifact
route: [docs/MACOS.md](docs/MACOS.md) and [docs/IOS.md](docs/IOS.md).
No prebuilt signed download exists yet — Apple signing requires a
developer certificate (see the honest note in docs/MACOS.md).

## Setup

Requirements: Python 3.10+, Pillow, and `ffmpeg`/`ffprobe` built with
`libaom-av1` and `libx265` (check: `ffmpeg -encoders | grep -E 'aom|x265'`).

```bash
git clone https://github.com/PavanTummala/photo-vault.git
cd photo-vault
pip install Pillow opencv-python-headless   # opencv only for face search
mkdir -p models
curl -L -o models/yunet.onnx \
  https://github.com/opencv/opencv_zoo/raw/main/models/face_detection_yunet/face_detection_yunet_2023mar.onnx
curl -L -o models/sface.onnx \
  https://github.com/opencv/opencv_zoo/raw/main/models/face_recognition_sface/face_recognition_sface_2021dec.onnx
```

## Usage

```bash
# Index + compress a folder into one blob
python3 vault2.py pack ~/Pictures/selected library.vault

# Search the blob by a person's photo (index only, nothing decoded)
python3 vault2.py search library.vault friend.jpg

# View only a selected region of photo 0000 (decodes intersecting tiles)
python3 vault2.py region library.vault 0000 640 480 640 640 --out region.jpg

# Decode one item for sharing (delete the temp copy after sending)
python3 vault2.py extract library.vault 0000 --out share/

# Verify every chunk hash before deleting originals
python3 vault2.py verify library.vault

# Generate a browse/search demo page from the blob
python3 make_demo.py library.vault demo.html
```

`vault.py` is the earlier v1 prototype (WebP/HEVC presets:
visually-identical / balanced / aggressive) kept for comparison.

## Blob format

```
library.vault                  (stored ZIP, chunks independently readable)
├── manifest.json              index: metadata, phash, face embeddings, tile map
├── tiles/<id>/<row>_<col>.avif  photo archive tiles (640px)
├── media/<id>.mp4             video archive chunk (1080p HEVC)
├── thumbs/<id>.jpg            browse/search thumbnails
├── proxy/<id>.mp4             360p video preview
└── storyboard/<id>.jpg        1 fps sprite strip for scrubbing
```

## iOS app

Native SwiftUI app in [`ios/`](ios/) — Face ID lock, AES-256-GCM encrypted
vault, face search, region tile viewer, video proxy/storyboard preview.
**Zero third-party code dependencies, no network code, no analytics** — see
[SECURITY.md](SECURITY.md) for the threat model and guarantees, and
[docs/IOS.md](docs/IOS.md) for exact step-by-step instructions to build
and install it on your iPhone (free Xcode route, TestFlight, App Store).
The bundled Italiana/Cormorant font files are fetched automatically
at build time (pinned URLs, SHA-256 verified, build fails on mismatch)
by an Xcode build phase — no manual step. `ios/fetch-fonts.sh` does the
same fetch standalone. This is build-time only; the app itself has no
network code.

## Design

Product-grade structure faithful to the original surreal minimalism:
a bottom tab bar (Search · People · Add · Storage · Lock), a
search-first home ("what are you looking for?" — example queries and
text facets, filter chips, then a clean rectangular results grid), a
storage hero card ("2.1 GB → 512 MB · 76% saved", slim sage meter,
"one blob · sealed · on this iPhone"), section headers with counts,
and labeled icon buttons (sage primary, pale-butter on the lock
screen) — light minimalist palette: warm bone ground, ink text,
soft sage/sea-glass accent, pale yellow only on initial pages —
over a vast Rothko color field with one floating Magritte orb.
Typography is the wow: bundled **Italiana** (ultra-minimal high-fashion
serif) for giant lowercase display words and **Cormorant Garamond Light /
Italic** for body text, SF for product UI — fonts are SIL OFL assets
with licenses included, not code dependencies, never fetched at
runtime. Rationale, palette, and do/don't: [docs/DESIGN.md](docs/DESIGN.md).

## Honest limits

- Desktop core is measured and verified; the iOS app is complete source
  but not yet compiled — first build is Xcode on a Mac (docs/IOS.md).
- Balanced archive quality is not lossless. If you delete originals, the
  archive copy becomes permanent — verify first and back up the blob.
- AVIF software encoding is slow; on iPhone use hardware HEIC/HEVC paths
  or background encoding while charging.
- Face search quality depends on the model; SFace is a solid free baseline,
  ArcFace-class Core ML models are the iOS upgrade path.
- Semantic search is Vision-label based, not CLIP: it finds scenes/objects
  Apple labels well (temple/building, coffee/cup) plus OCR text, with
  synonym expansion. Abstract queries ("happy day") need MobileCLIP,
  a ~50 MB model that would break the <15 MB app-size budget.

## Roadmap

- [ ] Test on a real iPhone library (HEIC/4K) for personal numbers
- [x] Swift/SwiftUI iOS app: PhotoKit, tile viewer, storyboard scrubber (see docs/IOS.md)
- [x] Semantic search via Apple Vision labels + OCR (no bundled model)
- [x] Semantic search upgrade (TinyCLIP-40M MIT on API; MobileCLIP2 rejected — Apple AMLR research-only)
- [ ] Per-chunk encryption + vault export/backup to Files/iCloud Drive
- [ ] JPEG XL progressive/region decoding evaluation
- [ ] Burst/near-duplicate review UI

## License

MIT — see [LICENSE](LICENSE). Face models are from OpenCV Zoo (Apache-2.0)
and are downloaded separately, not redistributed here.


**Named people:** save people by name (upload or camera); the right-side face bar multi-selects them, and search returns the intersection — “me and Naveen” means photos containing both.

### Face model choice (evaluated 2026-12-23)

SFace (MobileFaceNet, OpenCV Zoo, Apache-2.0, 128-d, LFW 99.40) stays
for now. EdgeFace-XS (1.77M params, 512-d, LFW 99.73, CP-LFW 91.58)
is stronger on paper and would fit int8 in ~2 MB, but its weights
licence is ambiguous (BSD-3-Clause repo vs CC BY-NC-SA model card),
conversion needs torch/timm in the build, and its cosine threshold
needs calibration on real photos. AdaFace IR-18/50 is MIT but far
larger. Until EdgeFace licence + conversion are proven, recall is
maximized around SFace: 5-point alignment, flip-augmented embeddings,
multiple enrollments per person (closest wins), cosine ≥ 0.32,
clustering-first rescue with "is this you?" confirmation, and ranked
closest matches instead of a silent 0. Web uses YuNet+SFace ONNX so
both platforms share one embedding space.

## Web app (GitHub Pages + free backend)

Live: https://pavantummala.github.io/photo-vault/ · Face API: https://photo-vault-face.onrender.com (baked in as default, no paste needed)
Static `docs/index.html` (mirrored in `web/`): per-visitor IndexedDB vault, add/compress
(tiny blur + sealed AVIF 640px tiles, WebP/JPEG fallback where canvas AVIF unsupported; scratch decodes only touched tiles, share stitches JPEG q92; measured AVIF tiles 61% smaller than JPEG q92 on 6 real photos; outline share + download icons under
every photo export that full stored image, never the thumbnail),
blurred scratch-to-reveal with exact %, clustering-first people,
Add person names the whole matching cluster. Face embeddings come
from the free Render service (`render.yaml`, `server/Dockerfile`,
YuNet+SFace, stateless embed-only, CORS locked to Pages origin,
60 req/min/IP, 3MB cap; sleeps after 15 min, UI shows
"waking face server…"). Semantic labels off in free web v1
(search by people/name/date). Feedback via GitHub Issues.

```mermaid
flowchart LR
  P["GitHub Pages web/"] --> I["IndexedDB vault per visitor"]
  P -->|"1024px copy once"| R["Render free face API"]
  R -->|"faces + 128-d embeddings"| P
  P --> C["clustering in browser"]
```

Enable: repo Settings → Pages → Deploy from branch → main → /docs.
Backend: render.com → New → Blueprint → this repo (render.yaml),
the service URL is baked into the web app (override in Storage if self-hosting).

## Face + semantic API (2026-12-24)

Best research pair, benchmarked vs TinyCLIP+SFace: **YuNet + EdgeFace-XS**
face (512-d, LFW 99.73, 7 MB, ~14 ms/face) + **MobileCLIP2-S0** semantic
(512-d, ImageNet zero-shot 71.5, fp32 vision + int8 text ~106 MB).
**Personal research only**: MobileCLIP2 = Apple AMLR research-only weights,
EdgeFace-XS weights CC-BY-NC-SA-4.0 — not commercial/public-product use;
TinyCLIP (MIT) + SFace (Apache-2.0) remains the licence-clean pair.
Absent-concept separation: beach/dog max cos 0.10/0.08 vs TinyCLIP 0.26/0.25.
Subtitles are zero-shot MobileCLIP2 tags (no generative caption model).

```mermaid
flowchart LR
    P[photo] --> F[YuNet+EdgeFace-XS<br/>face 512-d]
    P --> C[MobileCLIP2-S0 vision<br/>image 512-d + tags]
    Q["me in black jacket"] --> T[MobileCLIP2 text int8<br/>query 512-d, LRU cached]
    F --> I{intersect<br/>face sim ≥ 0.42}
    C --> R[rank 0.8·CLIP + 0.2·face]
    T --> R
    I --> R
```

Endpoints: `POST /embed` (faces + clip_embedding + tags/subtitle, backward
compatible), `/embed/batch`, `/text-embed`, `/semantic-search`
(`{text, person_id|face_embedding}`, returns `prompts[]` few-shot questions
in the ambiguous band), `/feedback` (yes/no updates prototype / enrolls
face), existing `/people`, `/search`, `/health`. Web search parses structure + meaning with no LLM (nothing extra on the
512 MB backend): optional autocomplete chips / syntax
(`name:Pavan date:2024-11 place:Hyderabad`) and natural phrasing share one
parser — known names (exact/prefix/1-typo), dates (natural + relative),
known places and and/or/not become filters, remaining meaning ranks locally
by CLIP cosine inside that set ("Pavan and Naveen in Hyderabad, Nov 2024,
black jacket, not blurry"). Varied-phrasing cases:
`node web/search-parser.test.mjs` (51 assertions). shows subtitle under each photo, and teaches ambiguous faces with
"Who is this? Person 1 / Person 2 / Someone new" (face crops; pick
clusters it, re-reads the face hi-res with flip-averaged embedding, and
trains the personal merge threshold).
Measured locally (shared 1.5 CPU): CLIP vision ~103 ms/photo single,
text ~11 ms warm / ~3 ms cached, semantic search ~3-107 ms, black-jacket
photo ranked #1 for "a man in a black jacket" and for face-intersected query.
