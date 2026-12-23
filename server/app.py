#!/usr/bin/env python3
"""Photo Vault face API — YuNet detect + SFace embed + SQLite index.
Run: FACE_API_TOKEN=secret python3 app.py   (binds 0.0.0.0:8765)
Photos are never stored; only face embeddings + bbox are indexed.

POST /embed  raw image bytes (?photo_id=X or X-Photo-Id header)
             OR JSON {"image_base64": "...", "photo_id": "X"}
  -> {"photo_id": X|null, "faces":[{face_id, person_id, bbox, landmarks,
      score, quality, embedding[128]}]}   (stored+clustered iff photo_id)
GET  /people -> {"people":[{id, name, face_count, photo_count, photo_ids}]}
POST /people/{id}/name {"name": "Naveen"} -> person
POST /search {"embedding":[128]} OR {"person_id": 3} (alias cluster_id)
             optional {"threshold": 0.363, "limit": 100}
  -> {"results":[{photo_id, score, face_id, person_id}]} ranked desc
DELETE /photos/{photo_id} -> {"deleted": photo_id, "faces": n}
GET  /health -> {"ok":true,"model":"yunet+sface","dim":128,"indexed_faces":n}
Auth: Authorization: Bearer $FACE_API_TOKEN (required if env set, except /health).
DB: $FACE_DB or ./faces.db beside this file. Cosine >= 0.363 = same person.
"""
import base64, hmac, json, os, sqlite3, threading, time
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
_rec = cv2.FaceRecognizerSF.create(f"{HERE}/models/sface.onnx", "")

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
    CREATE INDEX IF NOT EXISTS faces_person ON faces(person_id);""")

def embed(img):
    h, w = img.shape[:2]
    scale = min(1.0, 1280 / max(h, w))
    if scale < 1: img = cv2.resize(img, (int(w*scale), int(h*scale)))
    with _lock:  # cv2 detectors are not thread-safe
        _det.setInputSize((img.shape[1], img.shape[0]))
        _, faces = _det.detect(img)
        out = []
        for f in (faces if faces is not None else []):
            aligned = _rec.alignCrop(img, f)
            e = _rec.feature(aligned).flatten().astype(np.float64)
            e /= np.linalg.norm(e) or 1
            out.append({
                "bbox": [round(float(v)/scale, 1) for v in f[:4]],
                "landmarks": [[round(float(f[4+2*i])/scale, 1),
                               round(float(f[5+2*i])/scale, 1)] for i in range(5)],
                "score": round(float(f[14]), 4),
                "quality": round(float(f[14]) * min(1.0, float(f[2]*f[3]) / 6400), 4),
                "embedding": [round(float(v), 6) for v in e]})
    return out

def _vec(blob): return np.frombuffer(blob, dtype=np.float32).astype(np.float64)

def assign(c, e):
    """Best existing person by nearest member, if sim >= ASSIGN; else new."""
    best, best_sim = None, ASSIGN
    for r in c.execute("SELECT person_id, embedding FROM faces "
                       "WHERE person_id IS NOT NULL"):
        s = float(e @ _vec(r["embedding"]))
        if s >= best_sim: best, best_sim = r["person_id"], s
    if best is None:
        best = c.execute("INSERT INTO people(name) VALUES(NULL)").lastrowid
    return best

def store(photo_id, faces):
    with _lock, db() as c:
        c.execute("INSERT OR REPLACE INTO photos VALUES(?,?)",
                  (photo_id, time.time()))
        c.execute("DELETE FROM faces WHERE photo_id=?", (photo_id,))
        for f in faces:
            e = np.array(f["embedding"], dtype=np.float64)
            f["person_id"] = assign(c, e)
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
    thr = float(body.get("threshold", 0.363))
    limit = int(body.get("limit", 100))
    with db() as c:
        if body.get("embedding"):
            q = np.array(body["embedding"], dtype=np.float64)
            if q.shape != (128,): raise ValueError("embedding must be 128-d")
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

class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def _send(self, code, obj):
        b = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Access-Control-Allow-Origin", os.environ.get("CORS_ORIGIN","*"))
        self.send_header("Access-Control-Allow-Headers",
                         "Authorization, Content-Type, X-Photo-Id")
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
        if n>3_000_000: raise ValueError("image too large (3MB cap)")
        return self.rfile.read(n)
    def do_OPTIONS(self): self._send(204, {})
    def do_GET(self):
        path = urlparse(self.path).path
        if path == "/health":
            with db() as c:
                n = c.execute("SELECT COUNT(*) FROM faces").fetchone()[0]
            return self._send(200, {"ok": True, "model": "yunet+sface",
                                    "dim": 128, "indexed_faces": n})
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
            if path == "/embed": return self._embed()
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
        img = cv2.imdecode(np.frombuffer(body, np.uint8), cv2.IMREAD_COLOR)
        if img is None: return self._send(400, {"error": "undecodable image"})
        faces = embed(img)
        if photo_id: faces = store(str(photo_id), faces)
        self._send(200, {"photo_id": photo_id, "faces": faces})

if __name__ == "__main__":
    print(f"face api on 0.0.0.0:{PORT} auth={'on' if TOKEN else 'OFF'} db={DB}")
    ThreadingHTTPServer(("0.0.0.0", PORT), H).serve_forever()
