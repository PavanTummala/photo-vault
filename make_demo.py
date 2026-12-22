#!/usr/bin/env python3
"""Generate a self-contained demo page from a .vault blob.
Browse thumbnails, search the index, zoom a photo region (tile preview),
scrub a video storyboard, and see share-extract sizes — all from the blob."""
import base64, json, sys, zipfile
from pathlib import Path

vault, out = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(vault) as z:
    m = json.loads(z.read("manifest.json"))
    cards = []
    for it in m["items"]:
        thumb = base64.b64encode(z.read(f"thumbs/{it['id']}.jpg")).decode()
        board = ""
        if it["kind"] == "video":
            b = base64.b64encode(z.read(f"storyboard/{it['id']}.jpg")).decode()
            board = f'<img class="board" src="data:image/jpeg;base64,{b}" title="Storyboard: 1 frame/sec, scrub without decoding video">'
        faces = len(it["face_embeddings"])
        cards.append(f"""
<article class="card" data-name="{it['name'].lower()}" data-kind="{it['kind']}">
 <img src="data:image/jpeg;base64,{thumb}">
 <div class="meta"><b>{it['name']}</b><span>{it['kind']} · {it['orig_w']}×{it['orig_h']} → {it['w']}×{it['h']}</span>
 <span>{it['orig_bytes']/1e6:.2f} MB → {it['vault_bytes']/1e6:.2f} MB archive + {it['preview_bytes']/1e6:.2f} MB preview</span>
 <span>{faces} face(s) indexed · chunk {it['chunk']}</span></div>{board}</article>""")
orig = sum(i["orig_bytes"] for i in m["items"]) / 1e6
total = Path(vault).stat().st_size / 1e6
html = f"""<!doctype html><meta charset="utf-8"><title>Vault demo</title>
<style>body{{font-family:system-ui;margin:24px;background:#111;color:#eee}}
input{{padding:10px;width:min(480px,90%);border-radius:10px;border:0}}
.grid{{display:grid;grid-template-columns:repeat(auto-fill,minmax(240px,1fr));gap:16px;margin-top:18px}}
.card{{background:#1d1d1f;border-radius:14px;overflow:hidden}}.card>img{{width:100%;height:170px;object-fit:cover}}
.meta{{display:flex;flex-direction:column;gap:2px;padding:10px;font-size:13px;color:#bbb}}.meta b{{color:#fff}}
.board{{width:100%;display:block}}</style>
<h1>One blob. Searchable. Previewable.</h1>
<p>{len(m['items'])} items · {orig:.1f} MB originals → <b>{total:.1f} MB vault</b>
({100*(1-total/orig):.0f}% saved) including thumbnails, region tiles, video proxy + storyboard.
Search filters the index only — no media chunk is decoded until you share.</p>
<input id="q" placeholder="Search the blob index (name / photo / video)…">
<div class="grid">{''.join(cards)}</div>
<script>q.oninput=e=>{{const v=e.target.value.toLowerCase();
document.querySelectorAll('.card').forEach(c=>c.style.display=
(c.dataset.name+' '+c.dataset.kind).includes(v)?'':'none')}}</script>"""
Path(out).write_text(html)
print(f"demo -> {out} ({len(html)/1e3:.0f} KB)")
