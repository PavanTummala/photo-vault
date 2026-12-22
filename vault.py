#!/usr/bin/env python3
"""
Balanced-archive photo/video vault prototype.

This is a desktop proof-of-concept for Pavan's iPhone app idea:
  index first -> compress (photos <=2560px, video <=1080p HEVC)
  -> pack into one .vault blob with independently extractable chunks
  -> search/preview from thumbnails+manifest without decoding media
  -> extract/decode only the selected item -> delete the temp copy.

The .vault container is a stored (uncompressed) ZIP with a manifest.
ZIP itself adds ~0% saving on HEIC/JPEG/MP4; the savings come from
re-encoding at archive quality. On iOS this maps to a custom chunked
container + HEIC/AVIF (ImageIO) + HEVC (VideoToolbox) + Vision/CoreML
face embeddings. Face embeddings are stubbed here (no model bundled);
the manifest reserves the field so the search flow can be tested.
"""
import argparse, hashlib, io, json, os, subprocess, sys, time, zipfile
from pathlib import Path
from PIL import Image, ImageOps

PHOTO_EXTS = {".jpg", ".jpeg", ".png", ".webp", ".heic", ".heif", ".tif", ".tiff"}
VIDEO_EXTS = {".mp4", ".mov", ".m4v", ".mkv", ".webm"}

PRESETS = {
    # name: (photo long edge, webp quality, video height cap, x265 crf, maxrate)
    "visually-identical": dict(photo_edge=100000, photo_q=92, video_h=100000, crf=18, maxrate="25M"),
    "balanced":           dict(photo_edge=2560,   photo_q=82, video_h=1080,   crf=23, maxrate="6M"),
    "balanced-12mp":      dict(photo_edge=4032,   photo_q=82, video_h=1080,   crf=23, maxrate="6M"),
    "aggressive":         dict(photo_edge=1920,   photo_q=74, video_h=720,    crf=26, maxrate="3M"),
}

def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()

def dhash(img: Image.Image, size=8) -> str:
    g = img.convert("L").resize((size + 1, size), Image.LANCZOS)
    px = list(g.getdata())
    bits = 0
    for row in range(size):
        for col in range(size):
            bits = (bits << 1) | (1 if px[row * (size + 1) + col] > px[row * (size + 1) + col + 1] else 0)
    return f"{bits:016x}"

def hamming(a: str, b: str) -> int:
    return bin(int(a, 16) ^ int(b, 16)).count("1")

def encode_photo(src: Path, preset: dict):
    """Return (webp_bytes, thumb_bytes, meta)."""
    with Image.open(src) as im:
        im = ImageOps.exif_transpose(im).convert("RGB")
        orig_size = im.size
        phash = dhash(im)
        thumb = im.copy(); thumb.thumbnail((320, 320), Image.LANCZOS)
        tb = io.BytesIO(); thumb.save(tb, "JPEG", quality=70)
        out = im.copy()
        if max(out.size) > preset["photo_edge"]:
            out.thumbnail((preset["photo_edge"], preset["photo_edge"]), Image.LANCZOS)
        buf = io.BytesIO()
        out.save(buf, "WEBP", quality=preset["photo_q"], method=6)
        meta = dict(orig_w=orig_size[0], orig_h=orig_size[1],
                    w=out.size[0], h=out.size[1], codec="webp", phash=phash)
        return buf.getvalue(), tb.getvalue(), meta

def probe_video(src: Path):
    r = subprocess.run(["ffprobe", "-v", "error", "-select_streams", "v:0",
                        "-show_entries", "stream=width,height,duration,r_frame_rate",
                        "-of", "json", str(src)], capture_output=True, text=True, check=True)
    s = json.loads(r.stdout)["streams"][0]
    return s

def encode_video(src: Path, preset: dict, tmp: Path):
    info = probe_video(src)
    out = tmp / (src.stem + ".mp4")
    vf = f"scale=-2:'min({preset['video_h']},ih)'"
    cmd = ["ffmpeg", "-y", "-v", "error", "-i", str(src),
           "-vf", vf, "-c:v", "libx265", "-preset", "medium",
           "-crf", str(preset["crf"]), "-maxrate", preset["maxrate"],
           "-bufsize", preset["maxrate"], "-pix_fmt", "yuv420p",
           "-tag:v", "hvc1", "-c:a", "aac", "-b:a", "128k",
           "-movflags", "+faststart", str(out)]
    subprocess.run(cmd, check=True)
    # poster thumbnail at 1s (or start)
    thumb_path = tmp / (src.stem + ".jpg")
    subprocess.run(["ffmpeg", "-y", "-v", "error", "-ss", "1", "-i", str(src),
                    "-frames:v", "1", "-vf", "scale=320:-2", "-q:v", "5",
                    str(thumb_path)], check=False)
    if not thumb_path.exists():
        subprocess.run(["ffmpeg", "-y", "-v", "error", "-i", str(src),
                        "-frames:v", "1", "-vf", "scale=320:-2", "-q:v", "5",
                        str(thumb_path)], check=True)
    oinfo = probe_video(out)
    meta = dict(orig_w=info["width"], orig_h=info["height"],
                w=oinfo["width"], h=oinfo["height"], codec="hevc",
                duration=float(info.get("duration") or 0), phash=None)
    return out.read_bytes(), thumb_path.read_bytes(), meta

def pack(input_dir: Path, vault_path: Path, preset_name="balanced"):
    preset = PRESETS[preset_name]
    files = sorted(p for p in input_dir.rglob("*")
                   if p.is_file() and p.suffix.lower() in PHOTO_EXTS | VIDEO_EXTS)
    if not files:
        sys.exit(f"No photos/videos found in {input_dir}")
    tmp = vault_path.parent / ".vault-tmp"; tmp.mkdir(parents=True, exist_ok=True)
    items, t0 = [], time.time()
    with zipfile.ZipFile(vault_path, "w", compression=zipfile.ZIP_STORED) as z:
        for i, src in enumerate(files):
            kind = "photo" if src.suffix.lower() in PHOTO_EXTS else "video"
            if kind == "photo":
                data, thumb, meta = encode_photo(src, preset)
                ext = ".webp"
                # Tyniy's key trick: never store a re-encode bigger than the
                # original at the same resolution; keep the original bytes.
                if len(data) >= src.stat().st_size and meta["w"] == meta["orig_w"]:
                    data = src.read_bytes(); ext = src.suffix.lower()
                    meta["codec"] = "original-kept"
            else:
                data, thumb, meta = encode_video(src, preset, tmp)
                ext = ".mp4"
            item_id = f"{i:04d}"
            chunk = f"media/{item_id}{ext}"
            thumb_name = f"thumbs/{item_id}.jpg"
            z.writestr(chunk, data)
            z.writestr(thumb_name, thumb)
            items.append(dict(
                id=item_id, kind=kind, name=src.name, chunk=chunk, thumb=thumb_name,
                orig_bytes=src.stat().st_size, vault_bytes=len(data),
                thumb_bytes=len(thumb), sha256=sha256(data),
                face_embeddings=[],  # iOS: Vision + CoreML ArcFace fills this
                **meta))
            print(f"[{i+1}/{len(files)}] {src.name}: "
                  f"{src.stat().st_size/1e6:.2f} MB -> {len(data)/1e6:.2f} MB")
        # near-duplicate report (report only; never auto-delete)
        dupes = []
        photos = [it for it in items if it["phash"]]
        for a in range(len(photos)):
            for b in range(a + 1, len(photos)):
                d = hamming(photos[a]["phash"], photos[b]["phash"])
                if d <= 5:
                    dupes.append([photos[a]["name"], photos[b]["name"], d])
        manifest = dict(format="photo-vault", version=1, preset=preset_name,
                        created=time.strftime("%Y-%m-%dT%H:%M:%S"),
                        items=items, near_duplicates=dupes)
        z.writestr("manifest.json", json.dumps(manifest, indent=1))
    orig = sum(it["orig_bytes"] for it in items)
    total = vault_path.stat().st_size
    report = dict(preset=preset_name, items=len(items),
                  photos=sum(1 for it in items if it["kind"] == "photo"),
                  videos=sum(1 for it in items if it["kind"] == "video"),
                  orig_bytes=orig, vault_bytes=total,
                  saved_pct=round(100 * (1 - total / orig), 1) if orig else 0,
                  seconds=round(time.time() - t0, 1),
                  near_duplicates=manifest["near_duplicates"])
    print(json.dumps(report, indent=1))
    return report

def load_manifest(vault_path: Path):
    with zipfile.ZipFile(vault_path) as z:
        return json.loads(z.read("manifest.json"))

def cmd_list(vault_path: Path):
    m = load_manifest(vault_path)
    for it in m["items"]:
        print(f"{it['id']}  {it['kind']:5}  {it['name']}  "
              f"{it['orig_w']}x{it['orig_h']} -> {it['w']}x{it['h']}  "
              f"{it['orig_bytes']/1e6:.2f} MB -> {it['vault_bytes']/1e6:.2f} MB")

def cmd_extract(vault_path: Path, item_id: str, out_dir: Path):
    """Decode-on-share: extract ONE chunk, verify hash, leave vault untouched."""
    m = load_manifest(vault_path)
    it = next((x for x in m["items"] if x["id"] == item_id), None)
    if not it:
        sys.exit(f"No item {item_id}")
    with zipfile.ZipFile(vault_path) as z:
        data = z.read(it["chunk"])  # only this chunk is read/decoded
    assert sha256(data) == it["sha256"], "hash mismatch!"
    out_dir.mkdir(parents=True, exist_ok=True)
    out = out_dir / (Path(it["name"]).stem + Path(it["chunk"]).suffix)
    out.write_bytes(data)
    print(f"Extracted {it['name']} -> {out} ({len(data)/1e6:.2f} MB), hash OK. "
          f"Share it, then delete this temp copy; the vault keeps the archive copy.")
    return out

def cmd_verify(vault_path: Path):
    m = load_manifest(vault_path)
    ok = 0
    with zipfile.ZipFile(vault_path) as z:
        for it in m["items"]:
            data = z.read(it["chunk"])
            assert sha256(data) == it["sha256"], f"hash mismatch {it['name']}"
            if it["kind"] == "photo":
                Image.open(io.BytesIO(data)).verify()
            ok += 1
    print(f"Verified {ok}/{len(m['items'])} items: hashes + photo decode OK. "
          f"Safe to delete originals only after this passes (and vault is backed up).")

if __name__ == "__main__":
    ap = argparse.ArgumentParser(description=__doc__)
    sub = ap.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("pack"); p.add_argument("input"); p.add_argument("vault")
    p.add_argument("--preset", default="balanced", choices=list(PRESETS))
    p = sub.add_parser("list"); p.add_argument("vault")
    p = sub.add_parser("extract"); p.add_argument("vault"); p.add_argument("id")
    p.add_argument("--out", default="extracted")
    p = sub.add_parser("verify"); p.add_argument("vault")
    a = ap.parse_args()
    if a.cmd == "pack": pack(Path(a.input), Path(a.vault), a.preset)
    elif a.cmd == "list": cmd_list(Path(a.vault))
    elif a.cmd == "extract": cmd_extract(Path(a.vault), a.id, Path(a.out))
    elif a.cmd == "verify": cmd_verify(Path(a.vault))
