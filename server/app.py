#!/usr/bin/env python3
"""Photo Vault face+semantic API — YuNet + EdgeFace-XS + MobileCLIP2-S0 (personal research only).
Run: FACE_API_TOKEN=secret python3 app.py   (binds 0.0.0.0:8765)
Photos are never stored; only face embeddings + bbox are indexed.

POST /embed  raw image bytes (?photo_id=X or X-Photo-Id header)
             OR JSON {"image_base64": "...", "photo_id": "X"}
  -> {"photo_id": X|null, "faces":[{face_id, person_id, bbox, landmarks,
      score, quality, embedding[512]}]}   (stored+clustered iff photo_id)
GET  /people -> {"people":[{id, name, face_count, photo_count, photo_ids}]}
POST /people/{id}/name {"name": "Naveen"} -> person
POST /search {"embedding":[512]} OR {"person_id": 3} (alias cluster_id)
             optional {"threshold": 0.35, "limit": 100}
  -> {"results":[{photo_id, score, face_id, person_id}]} ranked desc
DELETE /photos/{photo_id} -> {"deleted": photo_id, "faces": n}
POST /text-embed {"text":"black jacket"} -> {"embedding":[512],"ms":n} (LRU cached)
POST /semantic-search {"text":"black jacket","person_id":3?,"face_embedding":[512]?}
  -> face intersect (sim>=0.42) ranked 0.8*clip+0.2*face; vectors never added
POST /embed/batch {"images":[{"photo_id":X,"image_base64":...}]} batched CLIP
Zero-shot first; ambiguous band -> prompts[] few-shot questions in results.
POST /avif raw image OR JSON {image_base64,quality?,tile?,speed?} -> AVIF tiles (cached, photo not stored)
POST /feedback {"kind":"face|semantic","photo_id":X,"person_id":3?,
  "query":"black jacket"?,"label":"yes|no"} -> updates prototype/threshold;
  face yes reassigns that photo's nearest face to the person.
/embed also returns clip_embedding[512], tags, subtitle (zero-shot, not generative)
GET  /health -> {"ok":true,"model":"yunet+edgeface-xs+mobileclip2-s0",...}
Auth: Authorization: Bearer $FACE_API_TOKEN (required if env set, except /health).
DB: $FACE_DB or ./faces.db beside this file. EdgeFace cosine >= 0.42 = cluster assign (benchmark-stable 0.30-0.50).
"""
import base64, collections, io, math, functools, hashlib, hmac, json, os, sqlite3, threading, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse, parse_qs, unquote
import cv2, numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
TOKEN = os.environ.get("FACE_API_TOKEN", "")
PORT = int(os.environ.get("PORT", "8765"))
DB = os.environ.get("FACE_DB", f"{HERE}/faces.db")
ASSIGN = float(os.environ.get("FACE_ASSIGN_SIM", "0.42"))  # join cluster;
# stricter than 0.363 match threshold: small group faces false-merge below it
_lock = threading.Lock()
_hits = {}
_det = cv2.FaceDetectorYN.create(f"{HERE}/models/yunet.onnx", "", (640, 640), 0.6, 0.3, 5000)
_edge=None; _edge_lock=threading.Lock()
def edge():
    global _edge
    if _edge is None:
        with _edge_lock:
            if _edge is None:
                import onnxruntime as ort
                so=ort.SessionOptions(); so.intra_op_num_threads=1; so.enable_mem_pattern=False
                _edge=ort.InferenceSession(f"{HERE}/models/edgeface-xs.onnx",so,providers=["CPUExecutionProvider"])
    return _edge
# ArcFace 112x112 template (EdgeFace training alignment)
_TMPL=np.array([[38.2946,51.6963],[73.5318,51.5014],[56.0252,71.7366],[41.5493,92.3655],[70.7299,92.2041]],np.float64)
def align(img,landmarks):
    # proper similarity (Umeyama via OpenCV), not affine projection which skewed crops
    M,_=cv2.estimateAffinePartial2D(np.array(landmarks,np.float32),_TMPL.astype(np.float32),method=cv2.LMEDS)
    if M is None: M=np.array([[1,0,0],[0,1,0]],np.float32)
    return cv2.warpAffine(img,M,(112,112),flags=cv2.INTER_LINEAR,borderMode=cv2.BORDER_REPLICATE)
def _edge_vec(aligned):
    # flip augmentation: average embedding of face + mirror (more stable identity)
    xs=[]
    for a in (aligned,cv2.flip(aligned,1)):
        x=cv2.cvtColor(a,cv2.COLOR_BGR2RGB).astype(np.float32)/127.5-1
        xs.append(x.transpose(2,0,1))
    e=edge().run(None,{"input":np.stack(xs)})[0].astype(np.float64)
    e/=np.linalg.norm(e,axis=1,keepdims=True); e=e.mean(0)
    return e/(np.linalg.norm(e) or 1)

def db():
    c = sqlite3.connect(DB)
    c.row_factory = sqlite3.Row
    c.execute("PRAGMA foreign_keys=ON")
    return c

with db() as c:
    c.executescript("""
    CREATE TABLE IF NOT EXISTS photos(photo_id TEXT PRIMARY KEY, created REAL);
    CREATE TABLE IF NOT EXISTS people(id INTEGER PRIMARY KEY, name TEXT);
    CREATE TABLE IF NOT EXISTS faces(
      id INTEGER PRIMARY KEY, photo_id TEXT REFERENCES photos(photo_id)
        ON DELETE CASCADE,
      person_id INTEGER REFERENCES people(id), bbox TEXT, landmarks TEXT,
      score REAL, quality REAL, embedding BLOB);
    CREATE INDEX IF NOT EXISTS faces_photo ON faces(photo_id);
    CREATE INDEX IF NOT EXISTS faces_person ON faces(person_id);
    CREATE TABLE IF NOT EXISTS feedback(id INTEGER PRIMARY KEY, kind TEXT,
      photo_id TEXT, person_id INTEGER, query TEXT, label TEXT, created REAL);
    CREATE TABLE IF NOT EXISTS prototypes(key TEXT PRIMARY KEY, vec BLOB,
      yes INTEGER DEFAULT 0, no INTEGER DEFAULT 0);""")
    cols={r[1] for r in c.execute("PRAGMA table_info(photos)")}
    if "clip" not in cols: c.execute("ALTER TABLE photos ADD COLUMN clip BLOB")
    if "tags" not in cols: c.execute("ALTER TABLE photos ADD COLUMN tags TEXT")

def embed(img):
    orig=img; h,w=img.shape[:2]
    scale=min(1.0,1600/max(h,w))  # detect hi-res; align from ORIGINAL pixels below
    det=cv2.resize(img,(round(w*scale),round(h*scale))) if scale<1 else img
    with _lock:
        _det.setInputSize((det.shape[1],det.shape[0])); _,faces=_det.detect(det)
        out=[]; raw=list(faces) if faces is not None else []
        areas=[float(f[2])*float(f[3]) for f in raw]; max_area=max(areas) if areas else 1
        for f in raw:
            lm=[[float(f[4+2*i])/scale,float(f[5+2*i])/scale] for i in range(5)]
            e=_edge_vec(align(orig,lm))
            bw,bh=float(f[2])/scale,float(f[3])/scale
            x0,y0=max(0,int(float(f[0])/scale)),max(0,int(float(f[1])/scale))
            crop=orig[y0:int(y0+bh),x0:int(x0+bw)]; sharp=0.0
            if crop.size:
                g=cv2.cvtColor(cv2.resize(crop,(112,112)),cv2.COLOR_BGR2GRAY)
                sharp=float(cv2.Laplacian(g,cv2.CV_64F).var())
            cx,cy=(float(f[0])/scale+bw/2)/w,(float(f[1])/scale+bh/2)/h
            cent=1-min(1.0,((cx-.5)**2+(cy-.5)**2)**.5/.707)
            rel_w=bw/w; area_ratio=(float(f[2])*float(f[3]))/max_area
            # prominence gate: only clear faces cluster; background/small/blurry ignored
            clear=bool((rel_w>=0.055 or (rel_w>=0.04 and sharp>=100 and area_ratio>=0.5)) and float(f[14])>=0.75
                       and sharp>=50 and area_ratio>=0.18 and (cent>=0.30 or rel_w>=0.12))
            prominence=round(min(1,rel_w/0.15)*.4+float(f[14])*.25+min(1,sharp/400)*.2+cent*.15,4)
            out.append({"bbox":[round(float(f[0])/scale,1),round(float(f[1])/scale,1),round(bw,1),round(bh,1)],
                "bbox_rel":[round(float(f[0])/scale/w,5),round(float(f[1])/scale/h,5),round(bw/w,5),round(bh/h,5)],
                "landmarks":[[round(x,1),round(y,1)] for x,y in lm],
                "score":round(float(f[14]),4),
                "quality":round(float(f[14])*min(1.0,(bw*bh)/(0.08*w*0.08*h)),4),
                "rel_w":round(rel_w,4),"sharpness":round(sharp,1),"centrality":round(cent,4),
                "prominence":prominence,"clear":clear,"embedding":[round(float(v),6) for v in e]})
    return out

# --- MobileCLIP2-S0 semantic (Apple AMLR, personal research): fp32 vision 256px, int8 text
_clip=None; _clip_lock=threading.Lock()
_warm={"clip":False,"labels":False,"ms":None}
_cache=collections.OrderedDict(); _cache_lock=threading.Lock()
_stats={"embed_hit":0,"embed_miss":0,"text_hit":0,"search_hit":0}
_search_cache={}; _stored_hash={}
def _cache_get(h):
    with _cache_lock:
        v=_cache.get(h)
        if v is not None: _cache.move_to_end(h)
        return v
def _cache_put(h,v):
    with _cache_lock:
        _cache[h]=v; _cache.move_to_end(h)
        while len(_cache)>64: _cache.popitem(last=False)
def warm():
    t0=time.time()
    try:
        clip(); _warm["clip"]=True
        tags_for(np.zeros(512)); _warm["labels"]=True
        text_vec("warm up")
    except Exception: pass
    _warm["ms"]=round((time.time()-t0)*1000)
LABELS="black jacket,leather jacket,white shirt,striped shirt,sunglasses,portrait,selfie,group photo,family,friends,coffee shop,cafe,restaurant,biryani,food,beach,sea,mountain,temple,golden dome,garden,trees,park,street,city,building,office,home,kitchen,car,motorcycle,bicycle,birthday,cake,wedding,party,night,sunset,rain,dog,cat,bird,book,computer,phone,chair,table,window,door,bridge,river,lake,grass,flowers,sky,clouds,man,woman,child,smile,standing,sitting".split(",")
def clip():
    global _clip
    if _clip is None:
        with _clip_lock:
            if _clip is None:
                import onnxruntime as ort
                from tokenizers import Tokenizer
                so=ort.SessionOptions(); so.intra_op_num_threads=1; so.enable_mem_pattern=False  # Render 512MB
                m=f"{HERE}/models"
                _clip=(ort.InferenceSession(f"{m}/mobileclip2-vision.onnx",so,providers=["CPUExecutionProvider"]),
                       ort.InferenceSession(f"{m}/mobileclip2-text-int8.onnx",so,providers=["CPUExecutionProvider"]),
                       Tokenizer.from_file(f"{m}/mobileclip2-tokenizer.json"))
    return _clip
_MEAN=np.zeros(3,np.float32); _STD=np.ones(3,np.float32)  # MobileCLIP2 export: mean0 std1
def _prep(img):
    im=cv2.cvtColor(img,cv2.COLOR_BGR2RGB); h,w=im.shape[:2]; sc=256/min(h,w)
    im=cv2.resize(im,(round(w*sc),round(h*sc)),interpolation=cv2.INTER_AREA)
    y,x=(im.shape[0]-256)//2,(im.shape[1]-256)//2
    im=im[y:y+256,x:x+256].astype(np.float32)/255
    return ((im-_MEAN)/_STD).transpose(2,0,1)
def clip_images(imgs):
    vis,_,_=clip(); batch=np.stack([_prep(i) for i in imgs])
    v=vis.run(None,{"pixel_values":batch})[0].astype(np.float64)
    return v/np.linalg.norm(v,axis=1,keepdims=True)
@functools.lru_cache(maxsize=512)
def _text_vec(text):
    _,txt,tok=clip(); ids=tok.encode(text).ids[:77]
    feed={"input_ids":np.array([ids+[0]*(77-len(ids))],np.int64)}
    v=txt.run(None,feed)[0][0].astype(np.float64); return tuple(v/(np.linalg.norm(v) or 1))
def text_vec(text):
    t=text.strip().lower()
    if _text_vec.cache_info().hits and t in _seen_text: _stats["text_hit"]+=1
    _seen_text.add(t); return np.array(_text_vec(t))
_seen_text=set()
_label_vecs=None
def tags_for(vec):
    global _label_vecs
    if _label_vecs is None: _label_vecs=np.stack([text_vec(x) for x in LABELS])
    s=_label_vecs@vec; idx=np.argsort(-s)[:3]
    tags=[{"label":LABELS[i],"score":round(float(s[i]),4)} for i in idx]
    return tags, ", ".join(t["label"] for t in tags)
def semantic_search(body):
    text=(body.get("text") or "").strip()
    if not text: raise ValueError("text required")
    q=text_vec(text); limit=int(body.get("limit",100))
    with db() as c:  # few-shot: blend learned prototype for this query
        r=c.execute("SELECT vec FROM prototypes WHERE key=?",
                    ("sem:"+text.lower(),)).fetchone()
        if r: q=q+0.3*_vec(r["vec"]); q/=np.linalg.norm(q) or 1
    face_q=None
    with db() as c:
        if body.get("face_embedding"):
            face_q=[np.array(body["face_embedding"],dtype=np.float64)]
        elif body.get("person_id") is not None:
            face_q=[_vec(r["embedding"]) for r in c.execute(
                "SELECT embedding FROM faces WHERE person_id=?",(body["person_id"],))]
            if not face_q: raise LookupError("person has no faces")
        face_best={}
        if face_q:
            for r in c.execute("SELECT photo_id,embedding FROM faces"):
                s=max(float(x@_vec(r["embedding"])) for x in face_q)
                face_best[r["photo_id"]]=max(s,face_best.get(r["photo_id"],-1))
        out=[]
        for r in c.execute("SELECT photo_id,clip,tags FROM photos WHERE clip IS NOT NULL"):
            cs=float(q@_vec(r["clip"])); fs=face_best.get(r["photo_id"])
            if face_q and (fs is None or fs<0.42): continue  # intersect, not add
            out.append({"photo_id":r["photo_id"],"clip_score":round(cs,4),
                "face_score":round(fs,4) if fs is not None else None,
                "score":round(0.8*cs+0.2*fs,4) if fs is not None else round(cs,4),
                "tags":json.loads(r["tags"] or "[]")})
    out=sorted(out,key=lambda x:-x["score"])[:limit]
    prompts=[]
    for r in out[:5]:  # ambiguous: weak clip, or face near assign threshold
        if r["clip_score"]<0.18:
            prompts.append({"kind":"semantic","photo_id":r["photo_id"],
                "query":text,"score":r["clip_score"],
                "question":f"Is this '{text}'?"})
        if r["face_score"] is not None and r["face_score"]<0.52:
            prompts.append({"kind":"face","photo_id":r["photo_id"],
                "person_id":body.get("person_id"),"score":r["face_score"],
                "question":"Is this the same person?"})
    return {"results":out,"prompts":prompts[:3],
            "confident":bool(out and out[0]["clip_score"]>=0.18)}

def feedback(body):
    _search_cache.clear()
    kind,label=body.get("kind"),body.get("label")
    if kind not in ("face","semantic") or label not in ("yes","no"):
        raise ValueError("kind face|semantic and label yes|no required")
    pid=str(body.get("photo_id") or "")
    with _lock, db() as c:
        c.execute("INSERT INTO feedback(kind,photo_id,person_id,query,label,created)"
                  " VALUES(?,?,?,?,?,?)",(kind,pid,body.get("person_id"),
                  body.get("query"),label,time.time()))
        if kind=="semantic":
            q=(body.get("query") or "").strip().lower()
            row=c.execute("SELECT clip FROM photos WHERE photo_id=?",(pid,)).fetchone()
            if not q or not row or not row["clip"]:
                raise LookupError("query and indexed photo required")
            delta=_vec(row["clip"])*(0.25 if label=="yes" else -0.25)
            key="sem:"+q
            old=c.execute("SELECT vec FROM prototypes WHERE key=?",(key,)).fetchone()
            vec=(_vec(old["vec"])+delta) if old else delta
            vec/=np.linalg.norm(vec) or 1
            c.execute("INSERT INTO prototypes(key,vec,yes,no) VALUES(?,?,?,?) "
                "ON CONFLICT(key) DO UPDATE SET vec=excluded.vec,"
                "yes=yes+excluded.yes,no=no+excluded.no",
                (key,vec.astype(np.float32).tobytes(),
                 1 if label=="yes" else 0,1 if label=="no" else 0))
            return {"ok":True,"kind":kind,"prototype":key}
        person=body.get("person_id")
        faces=c.execute("SELECT id,person_id,embedding FROM faces WHERE photo_id=?",
                        (pid,)).fetchall()
        if person is None or not faces:
            raise LookupError("person_id and indexed face required")
        members=[_vec(r["embedding"]) for r in c.execute(
            "SELECT embedding FROM faces WHERE person_id=?",(person,))]
        if not members: raise LookupError("person has no faces")
        best=max(faces,key=lambda r:max(float(_vec(r["embedding"])@m) for m in members))
        sim=max(float(_vec(best["embedding"])@m) for m in members)
        if label=="yes":  # few-shot enroll: face joins person prototype set
            c.execute("UPDATE faces SET person_id=? WHERE id=?",(person,best["id"]))
        return {"ok":True,"kind":kind,"face_id":best["id"],
                "similarity":round(sim,4),"assigned":label=="yes"}

def _vec(blob): return np.frombuffer(blob, dtype=np.float32).astype(np.float64)

def assign(c, e):
    """Average-linkage assign: avg sim >=0.34 and nearest >=ASSIGN.
    Single-linkage chaining mixed two people into one cluster."""
    by = {}
    for r in c.execute("SELECT person_id, embedding FROM faces "
                       "WHERE person_id IS NOT NULL"):
        by.setdefault(r["person_id"], []).append(float(e @ _vec(r["embedding"])))
    best, best_avg = None, 0.34
    for pid, sims in by.items():
        a = sum(sims) / len(sims)
        if a >= best_avg and max(sims) >= ASSIGN: best, best_avg = pid, a
    if best is None:
        best = c.execute("INSERT INTO people(name) VALUES(NULL)").lastrowid
    return best

def store(photo_id, faces, clip_vec=None, tags=None):
    _search_cache.clear()
    with _lock, db() as c:
        c.execute("INSERT INTO photos(photo_id,created,clip,tags) VALUES(?,?,?,?) "
                  "ON CONFLICT(photo_id) DO UPDATE SET created=excluded.created,"
                  "clip=COALESCE(excluded.clip,photos.clip),tags=COALESCE(excluded.tags,photos.tags)",
                  (photo_id, time.time(),
                   clip_vec.astype(np.float32).tobytes() if clip_vec is not None else None,
                   json.dumps(tags) if tags else None))
        c.execute("DELETE FROM faces WHERE photo_id=?", (photo_id,))
        for f in faces:
            e = np.array(f["embedding"], dtype=np.float64)
            f["person_id"] = assign(c, e) if f.get("clear") else None  # background/non-clear faces never cluster
            f["face_id"] = c.execute(
                "INSERT INTO faces(photo_id,person_id,bbox,landmarks,score,"
                "quality,embedding) VALUES(?,?,?,?,?,?,?)",
                (photo_id, f["person_id"], json.dumps(f["bbox"]),
                 json.dumps(f["landmarks"]), f["score"], f["quality"],
                 e.astype(np.float32).tobytes())).lastrowid
        c.execute("DELETE FROM people WHERE name IS NULL AND id NOT IN "
                  "(SELECT person_id FROM faces WHERE person_id IS NOT NULL)")
    return faces

def people_list(c):
    out = []
    for p in c.execute("SELECT * FROM people ORDER BY id"):
        rows = c.execute("SELECT photo_id FROM faces WHERE person_id=?",
                         (p["id"],)).fetchall()
        out.append({"id": p["id"], "name": p["name"],
                    "face_count": len(rows),
                    "photo_count": len({r["photo_id"] for r in rows}),
                    "photo_ids": sorted({r["photo_id"] for r in rows})})
    return out

def search(body):
    thr = float(body.get("threshold", 0.35))
    limit = int(body.get("limit", 100))
    with db() as c:
        if body.get("embedding"):
            q = np.array(body["embedding"], dtype=np.float64)
            if q.shape != (512,): raise ValueError("embedding must be 512-d (EdgeFace)")
            q /= np.linalg.norm(q) or 1
            queries = [q]
        else:
            pid = body.get("person_id", body.get("cluster_id"))
            if pid is None: raise ValueError("embedding or person_id required")
            queries = [_vec(r["embedding"]) for r in c.execute(
                "SELECT embedding FROM faces WHERE person_id=?", (pid,))]
            if not queries: raise LookupError("person has no faces")
        best = {}
        for r in c.execute("SELECT * FROM faces"):
            s = max(float(q @ _vec(r["embedding"])) for q in queries)
            if s >= thr and s > best.get(r["photo_id"], {}).get("score", -1):
                best[r["photo_id"]] = {"photo_id": r["photo_id"],
                    "score": round(s, 4), "face_id": r["id"],
                    "person_id": r["person_id"]}
    return sorted(best.values(), key=lambda x: -x["score"])[:limit]

_avif_cache=collections.OrderedDict(); _avif_lock=threading.Lock()
_heavy=threading.BoundedSemaphore(1)  # Render 512MB: never AVIF+embed/batch concurrently
def _unload_models():
    # AVIF beside CLIP+EdgeFace arenas OOMs 512MB; drop sessions, reload lazily later
    global _clip,_edge,_label_vecs
    if _clip is None and _edge is None: return
    _clip=None; _edge=None; _label_vecs=None; _text_vec.cache_clear(); _seen_text.clear()
    _warm.update(clip=False,labels=False)
    import gc,ctypes; gc.collect()
    try: ctypes.CDLL("libc.so.6").malloc_trim(0)
    except Exception: pass
def avif_tiles(body,quality=60,tile=640,speed=10,max_px=1600):
    max_px=min(max_px,1600); _unload_models()
    key=hashlib.sha256(body).hexdigest()+f":{quality}:{tile}:{speed}:{max_px}"
    with _avif_lock:
        v=_avif_cache.get(key)
        if v is not None: _avif_cache.move_to_end(key); return v,True
    from PIL import Image, ImageOps
    import pillow_avif  # noqa: registers AVIF encoder (libavif)
    im=ImageOps.exif_transpose(Image.open(io.BytesIO(body))).convert("RGB")
    im.thumbnail((max_px,max_px),Image.LANCZOS)
    jpeg92=len(body)  # payload baseline; avoid extra full encode/memory
    t0=time.time()
    def enc(xy):
        x,y=xy; crop=im.crop((x,y,min(im.width,x+tile),min(im.height,y+tile)))
        b=io.BytesIO(); crop.save(b,"AVIF",quality=quality,speed=speed); data=b.getvalue()
        return {"x":x,"y":y,"w":crop.width,"h":crop.height,"fmt":"image/avif","bytes":len(data),"data_base64":base64.b64encode(data).decode()}
    coords=[(x,y) for y in range(0,im.height,tile) for x in range(0,im.width,tile)]
    tiles=[enc(c) for c in coords]  # sequential: libavif per-tile arena is the OOM source
    total=sum(t["bytes"] for t in tiles)
    out={"tiles":tiles,"w":im.width,"h":im.height,"tile":tile,"quality":quality,
        "avif_bytes":total,"jpeg92_bytes":jpeg92,
        "smaller_pct":round(100*(1-total/max(1,jpeg92)),1),"psnr_db":None,
        "ms":round((time.time()-t0)*1000,1),"cache":"miss"}
    with _avif_lock:
        _avif_cache[key]=out
        while len(_avif_cache)>4: _avif_cache.popitem(last=False)
    return out,False

class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def _send(self, code, obj, cache=None, ms=None):
        b = json.dumps(obj,separators=(",",":")).encode()
        gz="gzip" in self.headers.get("Accept-Encoding","") and len(b)>4096
        if gz:
            import gzip as _gz; b=_gz.compress(b,6)
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        if gz: self.send_header("Content-Encoding","gzip")
        self.send_header("Cache-Control","no-store")
        if cache: self.send_header("X-Cache",cache)
        if ms is not None: self.send_header("Server-Timing",f"app;dur={ms:.1f}")
        self.send_header("Access-Control-Allow-Origin", os.environ.get("CORS_ORIGIN","*"))
        self.send_header("Access-Control-Allow-Headers",
                         "Authorization, Content-Type, X-Photo-Id")
        self.send_header("Access-Control-Expose-Headers","X-Cache, Server-Timing")
        self.send_header("Access-Control-Allow-Methods", "GET, POST, DELETE, OPTIONS")
        self.send_header("Content-Length", str(len(b))); self.end_headers()
        self.wfile.write(b)
    def _auth(self):
        if TOKEN and not hmac.compare_digest(
                self.headers.get("Authorization", ""), f"Bearer {TOKEN}"):
            self._send(401, {"error": "bad token"}); return False
        return True
    def _body(self):
        n=int(self.headers.get("Content-Length",0))
        if n>8_000_000: raise ValueError("body too large (8MB cap)")
        return self.rfile.read(n)
    def do_OPTIONS(self): self._send(204, {})
    def do_GET(self):
        path = urlparse(self.path).path
        if path == "/health":
            with db() as c:
                n = c.execute("SELECT COUNT(*) FROM faces").fetchone()[0]
            return self._send(200, {"ok": True, "model": "yunet+edgeface-xs+mobileclip2-s0",
                "dim": 512, "clip_dim": 512, "indexed_faces": n,
                "avif": True, "semantic": os.path.exists(f"{HERE}/models/mobileclip2-vision.onnx"),
                "warm":_warm,"rss_mb":round(int(open("/proc/self/status").read().split("VmRSS:")[1].split()[0])/1024) if os.path.exists("/proc/self/status") else None,"clip_loaded":_clip is not None,"cache":{"entries":len(_cache),**_stats,
                "text":_text_vec.cache_info()._asdict()}})
        if not self._auth(): return
        if path == "/people":
            with db() as c: return self._send(200, {"people": people_list(c)})
        self._send(404, {"error": "not found"})
    def do_DELETE(self):
        if not self._auth(): return
        path = urlparse(self.path).path
        if not path.startswith("/photos/"):
            return self._send(404, {"error": "not found"})
        pid = unquote(path[len("/photos/"):])
        with _lock, db() as c:
            n = c.execute("SELECT COUNT(*) FROM faces WHERE photo_id=?",
                          (pid,)).fetchone()[0]
            c.execute("DELETE FROM photos WHERE photo_id=?", (pid,))
            c.execute("DELETE FROM people WHERE name IS NULL AND id NOT IN "
                      "(SELECT person_id FROM faces WHERE person_id IS NOT NULL)")
        self._send(200, {"deleted": pid, "faces": n})
    def do_POST(self):
        ip=self.client_address[0]; now=time.time()
        hits=[t for t in _hits.get(ip,[]) if now-t<60]; _hits[ip]=hits+[now]
        if len(hits)>=60: return self._send(429,{"error":"rate limit 60/min"})
        if not self._auth(): return
        path = urlparse(self.path).path
        try:
            if path in ("/avif","/avif/batch","/embed","/embed/batch"):
                if not _heavy.acquire(timeout=120): return self._send(503,{"error":"busy, retry"})
                try:
                    return {"/avif":self._avif,"/avif/batch":self._avif_batch,
                            "/embed":self._embed,"/embed/batch":self._embed_batch}[path]()
                finally: _heavy.release()
            if path == "/text-embed":
                t0=time.time(); txt=json.loads(self._body())["text"]
                was=txt.strip().lower() in _seen_text; v=text_vec(txt)
                ms=(time.time()-t0)*1000
                return self._send(200,{"embedding":[round(float(x),6) for x in v],
                    "dim":512,"ms":round(ms,1),"cache":"hit" if was else "miss"},
                    cache="HIT" if was else "MISS",ms=ms)
            if path == "/semantic-search":
                body=json.loads(self._body()); key=json.dumps(body,sort_keys=True)
                t0=time.time()
                if key in _search_cache:
                    _stats["search_hit"]+=1
                    return self._send(200,_search_cache[key],cache="HIT",ms=(time.time()-t0)*1000)
                res=semantic_search(body); _search_cache[key]=res
                return self._send(200,res,cache="MISS",ms=(time.time()-t0)*1000)
            if path == "/feedback":
                return self._send(200,feedback(json.loads(self._body())))
            if path == "/search":
                return self._send(200, {"results": search(json.loads(self._body()))})
            if path.startswith("/people/") and path.endswith("/name"):
                pid = int(path.split("/")[2])
                name = json.loads(self._body()).get("name", "").strip()
                if not name: return self._send(400, {"error": "name required"})
                with _lock, db() as c:
                    if not c.execute("SELECT 1 FROM people WHERE id=?",
                                     (pid,)).fetchone():
                        return self._send(404, {"error": "no such person"})
                    c.execute("UPDATE people SET name=? WHERE id=?", (name, pid))
                    person = [p for p in people_list(c) if p["id"] == pid][0]
                return self._send(200, {"person": person})
            self._send(404, {"error": "not found"})
        except LookupError as e: self._send(404, {"error": str(e)})
        except (ValueError, KeyError, json.JSONDecodeError) as e:
            self._send(400, {"error": str(e)})
        except Exception as e: self._send(500, {"error": str(e)})
    def _avif(self):
        body=self._body(); q=parse_qs(urlparse(self.path).query)
        quality=int((q.get("quality") or [60])[0]); tile=int((q.get("tile") or [640])[0])
        speed=int((q.get("speed") or [6])[0])
        if self.headers.get("Content-Type","").startswith("application/json"):
            j=json.loads(body); body=base64.b64decode(j["image_base64"])
            quality=int(j.get("quality",quality)); tile=int(j.get("tile",tile)); speed=int(j.get("speed",speed))
        quality=max(1,min(100,quality)); tile=max(128,min(1024,tile)); speed=max(0,min(10,speed))
        t0=time.time(); out,hit=avif_tiles(body,quality,tile,speed)
        out=dict(out); out["cache"]="hit" if hit else "miss"
        if hit: out["ms"]=round((time.time()-t0)*1000,1)
        return self._send(200,out,cache="HIT" if hit else "MISS",ms=out["ms"])
    def _avif_batch(self):
        j=json.loads(self._body()); items=j.get("images",[])[:4]
        quality=max(1,min(100,int(j.get("quality",60)))); tile=max(128,min(1024,int(j.get("tile",640))))
        speed=max(0,min(10,int(j.get("speed",10)))); max_px=max(640,min(1600,int(j.get("max",1600))))
        t0=time.time()
        def one(it):
            try:
                out,hit=avif_tiles(base64.b64decode(it["image_base64"]),quality,tile,speed,max_px)
                return {"photo_id":it.get("photo_id"),**out,"cache":"hit" if hit else "miss"}
            except Exception as e: return {"photo_id":it.get("photo_id"),"error":str(e)}
        results=[one(it) for it in items]  # sequential, memory-safe
        ms=(time.time()-t0)*1000
        return self._send(200,{"results":results,"ms":round(ms,1),
            "ms_per_photo":round(ms/max(1,len(items)),1)},ms=ms)
    def _embed(self):
        body, photo_id = self._body(), None
        q = parse_qs(urlparse(self.path).query)
        photo_id = (q.get("photo_id") or [self.headers.get("X-Photo-Id")])[0]
        if self.headers.get("Content-Type", "").startswith("application/json"):
            try:
                j = json.loads(body)
                body = base64.b64decode(j["image_base64"])
                photo_id = j.get("photo_id", photo_id)
            except Exception: return self._send(400, {"error": "bad base64 json"})
        t_all=time.time(); h=hashlib.sha256(body).hexdigest()
        hit=_cache_get(h)
        if hit is not None:
            _stats["embed_hit"]+=1
            faces=[dict(f) for f in hit["faces"]]; vec=np.array(hit["clip"])
            tags,subtitle=hit["tags"],hit["subtitle"]
            if photo_id and _stored_hash.get(str(photo_id))!=h:
                faces=store(str(photo_id),faces,vec,tags); _stored_hash[str(photo_id)]=h
            ms=(time.time()-t_all)*1000
            return self._send(200,{"photo_id":photo_id,"faces":faces,
                "clip_embedding":hit["clip"],"clip_model":"mobileclip2-s0-clip-v4","tags":tags,"subtitle":subtitle,
                "cache":"hit","hash":h[:16],"model":"mobileclip2-s0+edgeface-xs-v4",
                "ms":{"face":0,"clip":0,"total":round(ms,1)}},cache="HIT",ms=ms)
        _stats["embed_miss"]+=1
        img = cv2.imdecode(np.frombuffer(body, np.uint8), cv2.IMREAD_COLOR)
        if img is None: return self._send(400, {"error": "undecodable image"})
        t0=time.time(); faces = embed(img); face_ms=(time.time()-t0)*1000
        t0=time.time(); vec=clip_images([img])[0]; clip_ms=(time.time()-t0)*1000
        tags,subtitle=tags_for(vec)
        clip_list=[round(float(x),6) for x in vec]
        _cache_put(h,{"faces":[{k:v for k,v in f.items() if k not in ("face_id","person_id")} for f in faces],
                      "clip":clip_list,"tags":tags,"subtitle":subtitle})
        if photo_id: faces = store(str(photo_id), faces, vec, tags); _stored_hash[str(photo_id)]=h
        ms=(time.time()-t_all)*1000
        self._send(200, {"photo_id": photo_id, "faces": faces,
            "clip_embedding":clip_list,"clip_model":"mobileclip2-s0-clip-v4",
            "tags":tags,"subtitle":subtitle,"cache":"miss","hash":h[:16],"model":"mobileclip2-s0+edgeface-xs-v4",
            "ms":{"face":round(face_ms,1),"clip":round(clip_ms,1),"total":round(ms,1)}},
            cache="MISS",ms=ms)
    def _embed_batch(self):
        items=json.loads(self._body()).get("images",[])[:32]
        imgs=[]
        for it in items:
            img=cv2.imdecode(np.frombuffer(base64.b64decode(it["image_base64"]),np.uint8),cv2.IMREAD_COLOR)
            if img is None: return self._send(400,{"error":"undecodable image"})
            imgs.append(img)
        raws=[base64.b64decode(it["image_base64"]) for it in items]
        hashes=[hashlib.sha256(r).hexdigest() for r in raws]
        hits=[_cache_get(h) for h in hashes]
        miss=[i for i,x in enumerate(hits) if x is None]
        _stats["embed_hit"]+=len(items)-len(miss); _stats["embed_miss"]+=len(miss)
        t0=time.time()
        vecs=[None]*len(items)
        if miss:
            for i,v in zip(miss,clip_images([imgs[i] for i in miss])): vecs[i]=v
        clip_ms=(time.time()-t0)*1000
        out=[]
        for it,img,vec,hit,h in zip(items,imgs,vecs,hits,hashes):
            if hit is not None:
                faces=[dict(f) for f in hit["faces"]]; vec=np.array(hit["clip"])
                tags,subtitle=hit["tags"],hit["subtitle"]
            else:
                faces=embed(img); tags,subtitle=tags_for(vec)
                _cache_put(h,{"faces":[{k:v for k,v in f.items() if k not in ("face_id","person_id")} for f in faces],
                    "clip":[round(float(x),6) for x in vec],"tags":tags,"subtitle":subtitle})
            if it.get("photo_id"): faces=store(str(it["photo_id"]),faces,vec,tags)
            out.append({"photo_id":it.get("photo_id"),"faces":faces,
                "clip_embedding":[round(float(x),6) for x in vec],"clip_model":"mobileclip2-s0-clip-v4",
                "tags":tags,"subtitle":subtitle,"cache":"hit" if hit else "miss"})
        self._send(200,{"results":out,"ms":{"clip_batch":round(clip_ms,1),
            "clip_per_photo":round(clip_ms/max(1,len(imgs)),1)}})

if __name__ == "__main__":
    print(f"face api on 0.0.0.0:{PORT} auth={'on' if TOKEN else 'OFF'} db={DB}")
    # NO warm preload: CLIP+EdgeFace arenas OOM Render 512MB beside AVIF; lazy-load on demand
    ThreadingHTTPServer(("0.0.0.0", PORT), H).serve_forever()
