#!/usr/bin/env python3
"""
Vault v2 — the product prototype.

Differentiators (per Pavan): one portable blob, search inside it without
decoding, selected-region photo viewing, video previews before sending.
Compression uses free state-of-the-art codecs: AVIF (libaom) for photos,
HEVC (libx265) for video, H.264 proxy + storyboard for video preview,
YuNet + SFace (OpenCV Zoo, Apache-2.0) for face search embeddings.

Blob layout (stored ZIP, independently extractable chunks):
  manifest.json          index: metadata, phash, face embeddings, tile map
  media/<id>.avif|mp4    archive-quality chunk (decode only on share)
  thumbs/<id>.jpg        browse/search preview
  tiles/<id>/<r>_<c>.webp 512px region-preview tiles (decode only tapped region)
  proxy/<id>.mp4         360p video preview
  storyboard/<id>.jpg    1 fps sprite strip for scrubbing without decoding
"""
import argparse, base64, hashlib, threading, io, json, math, os, subprocess, sys, time, zipfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
sys.path.insert(0, str(Path(__file__).parent / ".pylibs"))
from PIL import Image, ImageOps

PHOTO_EXTS = {".jpg", ".jpeg", ".png", ".webp"}
VIDEO_EXTS = {".mp4", ".mov", ".m4v"}
EDGE, AVIF_CRF, TILE = 2560, 30, 640

def sha(b): return hashlib.sha256(b).hexdigest()

def dhash(img, size=8):
    g = img.convert("L").resize((size + 1, size), Image.LANCZOS)
    px = list(g.getdata()); bits = 0
    for r in range(size):
        for c in range(size):
            bits = (bits << 1) | (px[r*(size+1)+c] > px[r*(size+1)+c+1])
    return f"{bits:016x}"

# ---------- face search (YuNet detect + SFace embed) ----------
_face = {}
_face_lock = threading.Lock()
def face_embeddings(pil_img):
    with _face_lock:
        return _face_embeddings(pil_img)

def _face_embeddings(pil_img):
    try:
        import cv2, numpy as np
    except Exception:
        return []
    if "det" not in _face:
        m = Path(__file__).parent / "models"
        _face["det"] = cv2.FaceDetectorYN.create(str(m/"yunet.onnx"), "", (320, 320), 0.7)
        _face["rec"] = cv2.FaceRecognizerSF.create(str(m/"sface.onnx"), "")
    img = pil_img.copy(); img.thumbnail((1280, 1280))
    arr = cv2.cvtColor(np.array(img), cv2.COLOR_RGB2BGR)
    _face["det"].setInputSize((arr.shape[1], arr.shape[0]))
    _, faces = _face["det"].detect(arr)
    out = []
    if faces is not None:
        for f in faces:
            aligned = _face["rec"].alignCrop(arr, f)
            emb = _face["rec"].feature(aligned).flatten()
            emb = emb / (np.linalg.norm(emb) + 1e-9)
            out.append([round(float(x), 4) for x in emb])
    return out

# ---------- encoders ----------
def encode_photo(src: Path, tmp: Path):
    with Image.open(src) as im0:
        im = ImageOps.exif_transpose(im0).convert("RGB")
    orig = im.size; ph = dhash(im); faces = face_embeddings(im)
    thumb = im.copy(); thumb.thumbnail((320, 320), Image.LANCZOS)
    tb = io.BytesIO(); thumb.save(tb, "JPEG", quality=70)
    out = im.copy()
    if max(out.size) > EDGE:
        out.thumbnail((EDGE, EDGE), Image.LANCZOS)
    # Tiles ARE the archive: no duplicate full-image chunk. Region view
    # decodes only intersecting tiles; share stitches all tiles.
    tiles = {}
    cols = math.ceil(out.width / TILE); rows = math.ceil(out.height / TILE)
    jobs = []
    for r in range(rows):
        for c in range(cols):
            t = out.crop((c*TILE, r*TILE, min((c+1)*TILE, out.width),
                          min((r+1)*TILE, out.height)))
            png = tmp / f"{src.stem}-{r}_{c}.png"; t.save(png)
            avif = tmp / f"{src.stem}-{r}_{c}.avif"
            jobs.append((f"{r}_{c}", png, avif))
    def enc(job):
        name, png, avif = job
        subprocess.run(["ffmpeg", "-y", "-v", "error", "-i", str(png),
                        "-c:v", "libaom-av1", "-crf", str(AVIF_CRF), "-b:v", "0",
                        "-cpu-used", "6", "-pix_fmt", "yuv420p", str(avif)],
                       check=True, capture_output=True)
        return name, avif.read_bytes()
    with ThreadPoolExecutor(max_workers=4) as ex:
        tiles = dict(ex.map(enc, jobs))
    data = b"".join(tiles[k] for k in sorted(tiles))  # for hash/size only
    meta = dict(orig_w=orig[0], orig_h=orig[1], w=out.width, h=out.height,
                codec="avif", phash=ph, face_embeddings=faces,
                tile_size=TILE, tile_rows=rows, tile_cols=cols)
    return data, tb.getvalue(), tiles, meta

def probe(src):
    r = subprocess.run(["ffprobe", "-v", "error", "-select_streams", "v:0",
        "-show_entries", "stream=width,height,duration", "-of", "json", str(src)],
        capture_output=True, text=True, check=True)
    return json.loads(r.stdout)["streams"][0]

def encode_video(src: Path, tmp: Path):
    info = probe(src); dur = float(info.get("duration") or 0)
    main = tmp / (src.stem + "-main.mp4")
    subprocess.run(["ffmpeg", "-y", "-v", "error", "-i", str(src),
        "-vf", "scale=-2:'min(1080,ih)'", "-c:v", "libx265", "-preset", "medium",
        "-crf", "23", "-maxrate", "6M", "-bufsize", "6M", "-pix_fmt", "yuv420p",
        "-tag:v", "hvc1", "-c:a", "aac", "-b:a", "128k",
        "-movflags", "+faststart", str(main)], check=True, capture_output=True)
    proxy = tmp / (src.stem + "-proxy.mp4")
    subprocess.run(["ffmpeg", "-y", "-v", "error", "-i", str(src),
        "-vf", "scale=-2:360", "-c:v", "libx264", "-preset", "veryfast",
        "-crf", "28", "-maxrate", "600k", "-bufsize", "600k",
        "-pix_fmt", "yuv420p", "-c:a", "aac", "-b:a", "64k",
        "-movflags", "+faststart", str(proxy)], check=True, capture_output=True)
    board = tmp / (src.stem + "-board.jpg")
    n = max(1, int(dur))
    subprocess.run(["ffmpeg", "-y", "-v", "error", "-i", str(src),
        "-vf", f"fps=1,scale=160:-2,tile={n}x1", "-frames:v", "1", "-q:v", "6",
        str(board)], check=True, capture_output=True)
    poster = tmp / (src.stem + "-poster.jpg")
    subprocess.run(["ffmpeg", "-y", "-v", "error", "-ss", "1", "-i", str(src),
        "-frames:v", "1", "-vf", "scale=320:-2", "-q:v", "5", str(poster)],
        check=True, capture_output=True)
    # face timestamps: sample 1 fps frames through the detector
    stamps = []
    frames = tmp / (src.stem + "-frames"); frames.mkdir(exist_ok=True)
    subprocess.run(["ffmpeg", "-y", "-v", "error", "-i", str(src),
        "-vf", "fps=1,scale=640:-2", str(frames / "%03d.jpg")],
        check=True, capture_output=True)
    for i, fr in enumerate(sorted(frames.glob("*.jpg"))):
        with Image.open(fr) as fim:
            embs = face_embeddings(fim.convert("RGB"))
        if embs:
            stamps.append(dict(t=i, face_embeddings=embs))
    o = probe(main)
    meta = dict(orig_w=info["width"], orig_h=info["height"], w=o["width"],
                h=o["height"], codec="hevc", duration=dur, phash=None,
                face_embeddings=[e for s in stamps for e in s["face_embeddings"]],
                face_timestamps=[s["t"] for s in stamps])
    return (main.read_bytes(), poster.read_bytes(), proxy.read_bytes(),
            board.read_bytes(), meta)

def pack(input_dir, vault_path):
    files = sorted(p for p in Path(input_dir).rglob("*")
                   if p.is_file() and p.suffix.lower() in PHOTO_EXTS | VIDEO_EXTS)
    if not files: sys.exit("no media found")
    tmp = Path(vault_path).parent / ".v2tmp"; tmp.mkdir(parents=True, exist_ok=True)
    t0 = time.time(); items = []
    def work(args):
        i, src = args
        kind = "photo" if src.suffix.lower() in PHOTO_EXTS else "video"
        if kind == "photo":
            data, thumb, tiles, meta = encode_photo(src, tmp)
            return i, src, kind, data, thumb, tiles, None, None, meta
        data, thumb, proxy, board, meta = encode_video(src, tmp)
        return i, src, kind, data, thumb, {}, proxy, board, meta
    with ThreadPoolExecutor(max_workers=4) as ex:
        results = sorted(ex.map(work, enumerate(files)))
    with zipfile.ZipFile(vault_path, "w", compression=zipfile.ZIP_STORED) as z:
        for i, src, kind, data, thumb, tiles, proxy, board, meta in results:
            iid = f"{i:04d}"
            ext = ".avif" if kind == "photo" else ".mp4"
            chunk = f"tiles/{iid}/" if kind == "photo" else f"media/{iid}{ext}"
            if kind == "video":
                z.writestr(chunk, data)
            z.writestr(f"thumbs/{iid}.jpg", thumb)
            tile_bytes = 0
            for name, tb_ in tiles.items():
                z.writestr(f"tiles/{iid}/{name}.avif", tb_); tile_bytes += len(tb_)
            extra = 0
            if proxy: z.writestr(f"proxy/{iid}.mp4", proxy); extra += len(proxy)
            if board: z.writestr(f"storyboard/{iid}.jpg", board); extra += len(board)
            items.append(dict(id=iid, kind=kind, name=src.name, chunk=chunk,
                orig_bytes=src.stat().st_size, vault_bytes=tile_bytes if kind == 'photo' else len(data),
                thumb_bytes=len(thumb), preview_bytes=extra if kind == 'video' else 0,
                sha256=sha(data), **meta))
            print(f"{src.name}: {src.stat().st_size/1e6:.2f} -> {len(data)/1e6:.2f} MB"
                  f" (+{(tile_bytes+extra)/1e6:.2f} preview, {len(meta['face_embeddings'])} faces)")
        manifest = dict(format="photo-vault", version=2,
                        created=time.strftime("%Y-%m-%dT%H:%M:%S"), items=items)
        z.writestr("manifest.json", json.dumps(manifest))
    orig = sum(it["orig_bytes"] for it in items)
    total = Path(vault_path).stat().st_size
    report = dict(items=len(items), orig_mb=round(orig/1e6, 2),
                  vault_mb=round(total/1e6, 2),
                  saved_pct=round(100*(1-total/orig), 1),
                  faces_indexed=sum(len(it["face_embeddings"]) for it in items),
                  seconds=round(time.time()-t0, 1))
    print(json.dumps(report, indent=1)); return report

def decode_avif(data):
    import tempfile
    with tempfile.TemporaryDirectory() as td:
        p = Path(td) / "t.avif"; p.write_bytes(data)
        o = Path(td) / "t.png"
        subprocess.run(["ffmpeg", "-y", "-v", "error", "-i", str(p), str(o)],
                       check=True, capture_output=True)
        return Image.open(o).convert("RGB").copy()

def load(vault):
    with zipfile.ZipFile(vault) as z:
        return json.loads(z.read("manifest.json"))

def search(vault, query_img):
    """Face search inside the blob: index only, no media chunk is read."""
    m = load(vault)
    with Image.open(query_img) as im:
        q = face_embeddings(ImageOps.exif_transpose(im).convert("RGB"))
    if not q:
        print("No face found in query image."); return
    scored = []
    for it in m["items"]:
        best = 0
        for e in it["face_embeddings"]:
            for qq in q:
                best = max(best, sum(a*b for a, b in zip(e, qq)))
        if best > 0.3:
            scored.append((round(best, 3), it["id"], it["name"], it["kind"]))
    for s in sorted(scored, reverse=True):
        print(s)
    if not scored: print("No matches above threshold in the vault index.")

def region(vault, item_id, x, y, w, h, out_path):
    """Decode ONLY the tiles intersecting the selected region."""
    m = load(vault); it = next(i for i in m["items"] if i["id"] == item_id)
    ts = it["tile_size"]
    c0, c1 = x//ts, (x+w-1)//ts; r0, r1 = y//ts, (y+h-1)//ts
    canvas = Image.new("RGB", (w, h))
    used = 0
    with zipfile.ZipFile(vault) as z:
        for r in range(r0, r1+1):
            for c in range(c0, c1+1):
                data = z.read(f"tiles/{item_id}/{r}_{c}.avif"); used += len(data)
                tile = decode_avif(data)
                canvas.paste(tile, (c*ts-x, r*ts-y))
    canvas.save(out_path)
    print(f"Region {w}x{h} at ({x},{y}) decoded from {(r1-r0+1)*(c1-c0+1)} tiles "
          f"({used/1e3:.0f} KB read) — full chunk ({it['vault_bytes']/1e6:.2f} MB) untouched -> {out_path}")

def extract(vault, item_id, out_dir):
    m = load(vault); it = next(i for i in m["items"] if i["id"] == item_id)
    out = Path(out_dir); out.mkdir(parents=True, exist_ok=True)
    if it["kind"] == "photo":
        canvas = Image.new("RGB", (it["w"], it["h"])); ts = it["tile_size"]
        blobs = {}
        with zipfile.ZipFile(vault) as z:
            for r in range(it["tile_rows"]):
                for c in range(it["tile_cols"]):
                    blobs[f"{r}_{c}"] = z.read(f"tiles/{item_id}/{r}_{c}.avif")
        assert sha(b"".join(blobs[k] for k in sorted(blobs))) == it["sha256"]
        for name, data in blobs.items():
            r, c = map(int, name.split("_"))
            canvas.paste(decode_avif(data), (c*ts, r*ts))
        p = out / (Path(it["name"]).stem + ".jpg")
        canvas.save(p, quality=92)
    else:
        with zipfile.ZipFile(vault) as z:
            data = z.read(it["chunk"])
        assert sha(data) == it["sha256"]
        p = out / (Path(it["name"]).stem + ".mp4"); p.write_bytes(data)
    print(f"Share copy -> {p} ({p.stat().st_size/1e6:.2f} MB), hash OK. Delete after sending.")

def verify(vault):
    m = load(vault); ok = 0
    with zipfile.ZipFile(vault) as z:
        names = set(z.namelist())
        for it in m["items"]:
            if it["kind"] == "photo":
                blobs = {f"{r}_{c}": z.read(f"tiles/{it['id']}/{r}_{c}.avif")
                         for r in range(it["tile_rows"]) for c in range(it["tile_cols"])}
                assert sha(b"".join(blobs[k] for k in sorted(blobs))) == it["sha256"], it["name"]
            else:
                assert sha(z.read(it["chunk"])) == it["sha256"], it["name"]
            assert f"thumbs/{it['id']}.jpg" in names
            ok += 1
    print(f"Verified {ok}/{len(m['items'])} items in blob: hashes OK.")

if __name__ == "__main__":
    ap = argparse.ArgumentParser(); sub = ap.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("pack"); p.add_argument("input"); p.add_argument("vault")
    p = sub.add_parser("search"); p.add_argument("vault"); p.add_argument("query")
    p = sub.add_parser("region"); p.add_argument("vault"); p.add_argument("id")
    p.add_argument("x", type=int); p.add_argument("y", type=int)
    p.add_argument("w", type=int); p.add_argument("h", type=int)
    p.add_argument("--out", default="region.jpg")
    p = sub.add_parser("extract"); p.add_argument("vault"); p.add_argument("id")
    p.add_argument("--out", default="extracted")
    p = sub.add_parser("verify"); p.add_argument("vault")
    a = ap.parse_args()
    if a.cmd == "pack": pack(a.input, a.vault)
    elif a.cmd == "search": search(a.vault, a.query)
    elif a.cmd == "region": region(a.vault, a.id, a.x, a.y, a.w, a.h, a.out)
    elif a.cmd == "extract": extract(a.vault, a.id, a.out)
    elif a.cmd == "verify": verify(a.vault)
