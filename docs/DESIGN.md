# Design — a product-grade app wearing a painting

Photo Vault now looks like a **big-company app** — bottom tab bar,
storage hero card, labeled icon buttons, section headers, 8pt spacing —
while staying faithful to its original **surreal minimalism**: the same
light bone/ink/sage palette (pale butter yellow on initial pages only), Italiana + Cormorant Garamond type, Rothko color
fields, and Magritte orb. The home screen is **search-first, not a
gallery**: a question, example queries, and text facets; photographs
appear only after a filter, in a clean rectangular grid. Structure became
familiar so anyone can use it instantly; the skin stayed a painting.
Realism rule: every control says what it does (icon + label), every
number shown is the real vault statistic, nothing is decorative chrome.

## Typography — the wow

Type carries the whole identity, so it had to be unforgettable:

| Voice | Font | Why |
|---|---|---|
| Display | **Italiana** | Ultra-minimal high-fashion serif: hairline strokes, tall elegant letterforms, almost no ink. Set lowercase at 76–88pt ("vault", "found"), it reads like a gallery name carved in light. Nothing on iOS looks like it. |
| Body | **Cormorant Garamond Light** | A Garamond reborn for screens — delicate, literary, quietly luxurious at large sizes. |
| Whisper | **Cormorant Garamond Light Italic** | Captions and asides ("your photographs, sealed", "nothing here yet. the wall is waiting."). |
| Wall label | System sans, 10pt, tracking 4, uppercase | Deliberately plain museum captions: "N° 01 — 2026". |
| Product UI | SF (system sans), semibold | Buttons, tab bar, section headers, statistics — the familiar big-company voice, so actions are unmistakable. |

Both families are **bundled OFL assets** (`ios/PhotoVault/Resources/Fonts/`,
SIL Open Font License 1.1, license texts included beside the fonts) —
not code dependencies, never fetched at runtime; the app still contains
zero third-party code and zero network code. If a font file is missing,
every type call falls back gracefully to the system serif. Clones that
lack the binary font files can fetch them, checksum-verified, with
`sh ios/fetch-fonts.sh` before building.

## Inspirations

| Painter | Borrowed | Where |
|---|---|---|
| **Rothko** | Vast soft-edged fields of color | The near-empty background of every screen |
| **Magritte** | Floating object, horizon | One pale orb drifting almost imperceptibly; one horizon hairline |
| **Dalí** | Soft melting form | `SoftBlobShape` — the empty state |
| **Hokusai** | Deep ink blues | Ink-navy text `#1E2A33` on warm bone |
| **Klimt** | Pale gold | Pale butter `#F2D98C`, initial pages only (orb, lock button, search chips) |

## Product structure, surreal skin

1. **Bottom tab bar:** Search · People · **Add** (sage circle) · Storage ·
   Lock — SF Symbol icons + labels, sage selected state, material
   background, hairline top edge, 48pt+ hit areas.
2. **Search-first home:** "what are you looking for?", one large search
   field ("show all images on my birthday"), tappable example queries
   (including semantic ones: "golden temple", "coffee"), and text
   facets (People / Time / Type / Meaning). Queries are parsed
   on-device against the index into visible filter chips; leftover
   words run semantic search over Apple Vision labels + OCR text
   stored at import, with synonym expansion, ranked by confidence.
   Only then does the results grid appear. A small storage line sits below; the
   full hero lives in Storage.
3. **Storage hero card** on Storage: "STORAGE SAVED", giant
   Italiana %, "2.1 GB → 512 MB · 1.6 GB back", slim sage meter, and
   "ONE BLOB · SEALED · ON THIS IPHONE". Real numbers only.
4. **One primary action per screen**, sage fill + icon + label, 52pt:
   "Enter with Face ID" (lock), "Choose a photo" (People), "Share"
   (preview). Secondary actions are soft white cards with
   hairline strokes ("Verify", "Delete original", "Lock vault").
5. **Section headers with counts** ("Found · 23 of 128", "Archive",
   "Security") and stat/info rows in cards.
6. **Results are clean, blurred rectangles**: three-column grid, 3pt
   gaps, 6pt corners, natural aspect, grouped under month headers, play
   badge on films — and every thumbnail is **frosted/blurred**, captioned
   "Blurred previews · nothing decoded yet". No arches, no museum
   captions. Press feedback: gentle 0.97 scale + fade.
7. **Decoding is explicit: blur → draw-reveal → decide.** A photograph
   opens fully blurred (thumbnail only; no archive tile touched). The
   user draws a zigzag with a finger; only tiles intersecting the brush
   stroke decrypt/decode, revealed sharp through a brush mask over the
   blur, with a live meter ("% revealed · KB decoded of total"). Then
   they decide: **Share revealed region** (only those tiles, cropped to
   the drawn bounds), **Decode fully & share**, or **Reset blur**
   (decoded tiles dropped from memory). No pinch-zoom region: zooming
   is not choosing; drawing is.
8. **One surreal motif per screen.** Lock: the orb. Search: the orb,
   small, top-right. Empty: the Dalí melting form. Detail: the work.
9. **Motion is a breath.** The orb drifts ±9pt over 7 seconds,
   autoreversing — still under Reduce Motion. Button presses ease in
   0.15s. Nothing bounces.
10. **8pt spacing grid**, 20pt screen margins, 16–24pt gaps, 20pt card
   radius, one card style (`vaultCard`), one primary/secondary button
   style each. No shadows, no badges, no emoji.

## Palette

| Token | Hex | Use |
|---|---|---|
| `paper` | `#F7F3EC` | Warm bone ground |
| `paperDeep` | `#EFE9DE` | Ground gradient floor |
| `textPrimary` | `#1E2A33` | Ink-navy primary text (~13:1 on paper) |
| `textSecondary` | ink @ 62% | Secondary text, wall labels (~6:1) |
| `accent` | `#4F7355` | Soft sage: primary buttons, selected tab, meter (~5:1) |
| `accentSoft`/`sage` | `#8B9D84` | Sage color-field whisper |
| `teal` | `#4F8A8D` | Sea-glass color field |
| `rose` | `#A85D55` | Dusty rose: destructive text, field whisper |
| `butter` | `#F2D98C` | Pale yellow — initial pages only (orb, lock button, search chips); never body text |
| `apricot` | `#E8B48C` | Orb gradient whisper |

Light and minimalist: warm bone ground, ink-navy text, one soft sage
accent, sea-glass/rose field whispers, and pale butter yellow only on
initial pages (lock, search home). No strong gold/yellow dominance.
Contrast stays readable everywhere: ink on bone ~13:1, sage on bone
and bone on sage ~5:1, butter always carries ink text.

Light only. No pure black, no saturated UI blue.

## Screens

- **Lock:** floating orb, "vault" at 88pt, hairline, italic whisper,
  pale-butter "Enter with Face ID" button, trust line. Face ID also unlocks
  automatically.
- **Search:** "what are you looking for?", search field, example
  queries, text facets, small storage line. After a query: filter
  chips, "Found · N of M", rectangular grid under month headers.
  "My birthday" asks for the date once (stored on-device, editable in
  Storage → About you).
- **People:** "people" title, sage "Choose a photo", "Found" results
  in the same rectangular grid.
- **Storage:** hero card, Archive stats card, About you (birthday),
  Security card, Lock.
- **Photograph:** opens fully blurred; draw a zigzag to reveal sharp
  pixels tile by tile (live decoded-bytes meter); Share revealed
  region / Decode fully & share / Reset blur; Verify/Delete-original
  below. **Film:** 360p proxy + storyboard strip, Share/Verify.

## Text safety (non-negotiable)

No text may overflow, truncate awkwardly, or overlap — at the smallest
iPhone width (375pt) or the largest Dynamic Type size:

- Giant Italiana titles use `DisplayTitle`: `lineLimit(1)` +
  `minimumScaleFactor(0.45)` + `fixedSize(horizontal: false, vertical:
  true)` + `layoutPriority(1)` — they shrink, never spill.
- Labels, buttons, tabs, and stat rows: single line,
  `minimumScaleFactor` 0.75–0.8; button labels shrink before they wrap.
- Body/italic text wraps with `fixedSize(horizontal: false, vertical:
  true)`; content scrolls; the tab bar and import banner live in
  reserved space below the scroll view, so they can never collide with
  content.
- Safe areas are always respected; only the background field bleeds.

## Do / Don't

- **Do** keep structure familiar (tabs, cards, labeled buttons) and
  the skin surreal (palette, type, orb, color fields).
- **Do** keep one motif and one primary action per screen.
- **Don't** add shadows, badges, emoji, or a second accent color.
- **Don't** introduce new colors or typefaces; extend this document first.
- **Don't** trade legibility for mood: ink on bone stays high-contrast,
  every target ≥44pt, Reduce Motion is respected.

## App-size budget — very small, on purpose

Target: **~12 MB** installed. The app must never become the storage
problem it solves.

- **Apple frameworks + one tiny model:** SwiftUI, Vision
  (detection/landmarks/OCR/labels — Vision has no public
  face-identity API), Speech, AVFoundation, CryptoKit, PhotoKit,
  plus SFace (MobileFaceNet, Apache-2.0) int8 CoreML ~9.4 MB for
  true 128-d face embeddings. Justified: person search is core and
  Vision feature prints match hair/light/background, not identity.
- **Bundled assets:** SFace model (~9.4 MB), the two OFL font
  families (~1.9 MB total), and the app icon.
- No third-party code, no SDKs, no analytics, no network stack of our
  own. Swift source is a few thousand lines; the binary is mostly
  Apple's frameworks, which are shared system libraries, not app size.
- Any future feature that needs a model must use an Apple framework
  model or justify itself against this budget in this document first.


## Words

Opening page carries the one-liner: "Ask → scratch the blur to
reveal → share only what you choose." Other pages: short labels,
numbers, buttons — no paragraphs. First launch shows a 3-card
tutorial (Ask → Scratch → Share, Skip, once). Session reveals stay
visible in the gallery with a "% revealed" badge until a new search,
Reset blur, or lock; decoded pixels live in memory only.
