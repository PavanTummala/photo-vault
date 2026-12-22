# Balanced-archive vault prototype — measured results

Date: 2026-12-23. Desktop proof-of-concept (`vault.py`), not the iPhone app yet.
It implements: index/manifest + thumbnails first, compress, pack into one
`.vault` blob with independently extractable chunks, verify hashes/decode,
extract only the selected item for sharing, delete the temp copy afterwards.
Face embeddings are a reserved manifest field (iOS: Vision + CoreML ArcFace).

## Photo test: 12 real 4032x3024 (12 MP) JPEGs, 14.04 MB total (avg 1.17 MB)

| Preset | Settings | Vault | Avg/photo | Saved vs source | Avg PSNR* |
|---|---|---:|---:|---:|---:|
| Visually-identical | full res, WebP q92 | 19.16 MB | 1.60 MB | **-36.5% (bigger!)** | — |
| Balanced-12MP | 4032px, WebP q82 | 11.48 MB | 0.96 MB | 18.3% | 41.0 dB |
| **Balanced** | **2560px (~4.9 MP), WebP q82** | **6.09 MB** | **0.51 MB** | **56.6%** | **39.1 dB** |
| Aggressive | 1920px, WebP q74 | 2.85 MB | 0.24 MB | 79.7% | 36.5 dB |

*PSNR vs the original resized to the same dimensions; ~39 dB is high quality
for phone-screen/Instagram viewing, not pixel-identical.

### What this proves / corrects
- Our earlier estimate said 100 photos -> ~120 MB. Measured: **~96 MB at
  true 12 MP, or ~51 MB at 2560px**. The estimate was conservative.
- Correction: 2560px long edge at 4:3 is ~4.9 MP, not 12 MP. "Balanced"
  as tested is really a ~5 MP archive — still above Instagram/phone needs.
- Re-encoding at full resolution/high quality made files *bigger* than the
  already-compressed source. Lesson (now in code): if a re-encode is not
  smaller at the same resolution, keep the original bytes. This is exactly
  what Tyniy does, and why same-quality compression alone saves little.
- Caveat: sources were web JPEGs (avg 1.17 MB), already smaller than typical
  iPhone 24 MP HEIC (~3 MB). Against real iPhone originals the % saved will
  be higher; the absolute archive size per photo (~0.5-1.0 MB) is the
  transferable number. AVIF/HEIC on iOS should beat WebP slightly.

## Video test: synthetic 4K30 clip, 6 s
- Balanced output: 1080p HEVC, CRF 23, capped 6 Mbps -> 2.49 MB = ~3.3 Mbps
  average for this clip (under the cap).
- The synthetic source bitrate (~60 Mbps) is not representative, so no %
  saving is claimed from it. For a real iPhone 4K30 clip (~170 MB/min),
  the 6 Mbps cap alone bounds archive video at ~45 MB/min (~74% saved),
  typically less when CRF comes in under the cap, as here.

## Extrapolation to the original example (100 photos + 20x30 s 4K videos, ~2.0 GB)
- Photos at balanced 2560px: ~51 MB (vs 120 MB estimated)
- Photos at balanced-12MP: ~96 MB
- Videos at 1080p/6 Mbps cap: <=~450 MB for 10 min (vs 510 MB estimated)
- **Total: roughly 500-550 MB, ~73-75% saved** — better than the 630 MB /
  68% estimate, mainly because measured per-photo archive size is smaller.

## Verified working
- `pack` (all presets), `list`, `verify` (12/12 hashes + decode OK),
  `extract 0000` (single chunk out, hash OK, vault untouched)
- Near-duplicate detection via perceptual hash (none in this sample set)
- Thumbnails + manifest overhead: included in vault sizes above

## Not yet built
- Face detection/embeddings/search (needs iOS Vision + CoreML model, or a
  desktop model), region/progressive preview (JPEG XL), encryption,
  iOS app itself. Next step: run this on 20-30 of Pavan's real iPhone
  photos/videos for a trustworthy personal number, then Swift MVP.

## Product direction (Pavan, 2026-12-23)
The goal is NOT to beat Tyniy/PhotoShrink on compression alone. The
differentiators are: (1) one portable blob/vault, (2) search inside the
blob (face/person, later semantic) without decoding it, (3) viewing only
a selected region of a photo, and (4) video previews (storyboard/scrub
proxy) before deciding to decode/send. Compression just needs to be
competitive (balanced preset); the experience is the product.

## V2 product (2026-12-23): AVIF tiles + face search + video preview
- Photos: 12 samples 14.04 MB -> 2.71 MB AVIF tile archive (80.7% saved,
  avg 0.23 MB/photo) vs 6.09 MB WebP balanced. Tiles (640px) ARE the
  archive; region view decodes only intersecting tiles (demo: 640x640
  region read 18 KB of a 0.43 MB photo).
- Face search: YuNet + SFace embeddings in manifest; query with a sample
  photo matched itself at cosine 1.0 reading index only. 3 faces indexed
  in the sample set (most samples are landscapes).
- Video: 1080p HEVC main + 360p proxy + 1fps storyboard in blob.
- Whole sample library (12 photos + synthetic 4K clip): 59.66 -> 5.54 MB.
  Synthetic video bitrate is unrepresentative; photo numbers are the
  transferable ones. Extrapolated example (100 photos + 20x30s 4K):
  ~23 MB photos + <=450 MB video = ~475 MB, ~76% saved.
- Verified: 13/13 hashes, region decode, share extract, face search, demo.
