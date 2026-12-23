#!/usr/bin/env python3
"""Photo Vault face API — YuNet detect + SFace embed. Stdlib HTTP, no framework.
Run: FACE_API_TOKEN=secret python3 app.py   (binds 0.0.0.0:8765)
POST /embed  raw image bytes OR JSON {"image_base64": "..."}
  -> {"faces":[{"bbox":[x,y,w,h],"landmarks":[[x,y]x5],"score":f,
                "quality":f,"embedding":[128 floats, L2-normalized]}]}
GET /health -> {"ok":true,"model":"yunet+sface","dim":128}
Auth: Authorization: Bearer $FACE_API_TOKEN (required if env set).
Cosine similarity >= 0.363 = same person (OpenCV SFace threshold).
"""
import base64, hmac, json, os, threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import cv2, numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
TOKEN = os.environ.get("FACE_API_TOKEN", "")
PORT = int(os.environ.get("PORT", "8765"))
_lock = threading.Lock()
_det = cv2.FaceDetectorYN.create(f"{HERE}/models/yunet.onnx", "", (640, 640), 0.6, 0.3, 5000)
_rec = cv2.FaceRecognizerSF.create(f"{HERE}/models/sface.onnx", "")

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

class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def _send(self, code, obj):
        b = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Headers", "Authorization, Content-Type")
        self.send_header("Content-Length", str(len(b))); self.end_headers()
        self.wfile.write(b)
    def do_OPTIONS(self): self._send(204, {})
    def do_GET(self):
        self._send(200, {"ok": True, "model": "yunet+sface", "dim": 128}) \
            if self.path == "/health" else self._send(404, {"error": "not found"})
    def do_POST(self):
        if self.path != "/embed": return self._send(404, {"error": "not found"})
        if TOKEN and not hmac.compare_digest(
                self.headers.get("Authorization", ""), f"Bearer {TOKEN}"):
            return self._send(401, {"error": "bad token"})
        body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        if self.headers.get("Content-Type", "").startswith("application/json"):
            try: body = base64.b64decode(json.loads(body)["image_base64"])
            except Exception: return self._send(400, {"error": "bad base64 json"})
        img = cv2.imdecode(np.frombuffer(body, np.uint8), cv2.IMREAD_COLOR)
        if img is None: return self._send(400, {"error": "undecodable image"})
        try: self._send(200, {"faces": embed(img)})
        except Exception as e: self._send(500, {"error": str(e)})

if __name__ == "__main__":
    print(f"face api on 0.0.0.0:{PORT} auth={'on' if TOKEN else 'OFF'}")
    ThreadingHTTPServer(("0.0.0.0", PORT), H).serve_forever()
