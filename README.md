# Photo Vault — one blob, searchable, previewable

Turn a photo/video library into a single portable `.vault` blob that you can
**search and preview without decoding it**, then decode only what you share.

> Tyniy and PhotoShrink make files smaller. Photo Vault turns your whole
> library into one searchable, previewable vault — find any person, peek at
> any region or moment, and only decode what you actually send.

## The idea

You select, say, 100 photos and 20 videos. The app:

1. **Indexes first** — face embeddings, perceptual hash, metadata, thumbnails.
2. **Compresses** to balanced archive quality (great on a phone/Instagram,
   not lossless): photos capped at 2560px, videos at 1080p.
3. **Packs everything into one `.vault` blob** with independently
   extractable chunks, so one corrupt chunk never kills the archive.
4. **Verifies** hashes and decoding before you delete the originals.
5. Days later — a friend's birthday — you give it his photo, it searches
   the **index only** and shows matching thumbnails. You preview a region
   or scrub a video, hit share, and only then is that item decoded. The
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

### Planned iOS app

Swift + SwiftUI, PhotoKit import/deletion, ImageIO (HEIC/AVIF),
VideoToolbox (HEVC hardware encode), Vision + Core ML face embeddings,
SQLite (GRDB) index, per-chunk AES-GCM with the key in Keychain,
share-sheet decode-on-send with temp-file cleanup.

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

## Design

Extremely minimal, artistic, surreal — an empty gallery, one painting
per wall. No tab bar, no icons, no cards: a vast Rothko color field, one
enormous word, one gold hairline, one floating Magritte orb, and
photographs hung as arch windows with museum captions ("N° 01 — 2026").
Typography is the wow: bundled **Italiana** (ultra-minimal high-fashion
serif) for giant lowercase display words and **Cormorant Garamond Light /
Italic** for body text — both SIL OFL assets with licenses included, not
code dependencies, never fetched at runtime. Navigation and actions are
words only (`add · people · lock`). Rationale, palette, and do/don't:
[docs/DESIGN.md](docs/DESIGN.md).

## Honest limits

- This is the working product core + demo, not yet the iPhone app.
- Balanced archive quality is not lossless. If you delete originals, the
  archive copy becomes permanent — verify first and back up the blob.
- AVIF software encoding is slow; on iPhone use hardware HEIC/HEVC paths
  or background encoding while charging.
- Face search quality depends on the model; SFace is a solid free baseline,
  ArcFace-class Core ML models are the iOS upgrade path.

## Roadmap

- [ ] Test on a real iPhone library (HEIC/4K) for personal numbers
- [x] Swift/SwiftUI iOS app: PhotoKit, tile viewer, storyboard scrubber (see docs/IOS.md)
- [ ] Semantic search (MobileCLIP) alongside face search
- [ ] Per-chunk encryption + vault export/backup to Files/iCloud Drive
- [ ] JPEG XL progressive/region decoding evaluation
- [ ] Burst/near-duplicate review UI

## License

MIT — see [LICENSE](LICENSE). Face models are from OpenCV Zoo (Apache-2.0)
and are downloaded separately, not redistributed here.
