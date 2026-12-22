# Design — a product-grade app wearing a painting

Photo Vault now looks like a **big-company app** — bottom tab bar,
storage hero card, labeled icon buttons, section headers, 8pt spacing —
while staying faithful to its original **surreal minimalism**: the same
ink/bone/gold palette, Italiana + Cormorant Garamond type, Rothko color
fields, Magritte orb, and arch-window photographs. Structure became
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
| **Magritte** | Floating object, arch doorway, horizon | One pale orb drifting almost imperceptibly; arch-window photographs; one horizon hairline |
| **Dalí** | Soft melting form | `SoftBlobShape` — the empty state |
| **Hokusai** | Deep ink blues | Ink-navy ground `#0B1026` |
| **Klimt** | Muted gold | A single hairline; the one gold word per screen |

## Product structure, surreal skin

1. **Bottom tab bar:** Vault · People · **Add** (gold circle) · Storage ·
   Lock — SF Symbol icons + labels, gold selected state, material
   background, hairline top edge, 48pt+ hit areas.
2. **Storage hero card** on Vault and Storage: "STORAGE SAVED", giant
   Italiana %, "2.1 GB → 512 MB · 1.6 GB back", slim gold meter, and
   "ONE BLOB · SEALED · ON THIS IPHONE". Real numbers only.
3. **One primary action per screen**, gold fill + icon + label, 52pt:
   "Enter with Face ID" (lock), "Choose a photo" (People), "Share"
   (preview). Secondary actions are translucent bone cards with
   hairline strokes ("Verify", "Delete original", "Lock vault").
4. **Section headers with counts** ("Library · 128 items", "Found · 23
   matches", "Archive", "Security") and stat/info rows in cards.
5. **Photographs are arch windows** in a two-column masonry (offset
   column, alternating arch heights), museum captions "N° 01 — 2026",
   play badge on films. Press feedback: gentle 0.97 scale + fade.
6. **One surreal motif per screen.** Lock: the orb. Vault: the orb,
   small, top-right. Empty: the Dalí melting form. Detail: the work.
7. **Motion is a breath.** The orb drifts ±9pt over 7 seconds,
   autoreversing — still under Reduce Motion. Button presses ease in
   0.15s. Nothing bounces.
8. **8pt spacing grid**, 20pt screen margins, 16–24pt gaps, 20pt card
   radius, one card style (`vaultCard`), one primary/secondary button
   style each. No shadows, no badges, no emoji.

## Palette

| Token | Hex | Use |
|---|---|---|
| `ink` | `#0B1026` | Ground |
| `inkDeep` | `#070A19` | Ground gradient floor |
| `bone` | `#EDE6DA` | Primary text, orb |
| `boneDim` | bone @ 55% | Secondary text, wall labels |
| `gold` | `#C9A227` | Hairline, the one gold word |
| `teal` | `#2E6B70` | Dusty teal color field |
| `dusk` | `#3E325F` | Dusk-violet color field, placeholders |
| `rose` | `#B77A72` | Dusty-rose field whisper (≤16% opacity, blurred) |
| `sage` | `#8B9D84` | Sage field whisper (≤12% opacity, blurred) |
| `ochre` | `#C79342` | Ochre — film captions only |

Soft, desaturated, pigment-like — bone/cream, ink navy, muted gold,
dusty rose, sage, ochre, dusk violet. Accent pigments appear only as
feathered fields or tiny captions, never behind body text, so
bone-on-ink contrast stays high on every screen.

Dark only, gallery-like. No pure black, no pure white, no saturated UI blue.

## Screens

- **Lock:** floating orb, "vault" at 88pt, hairline, italic whisper,
  gold "Enter with Face ID" button, trust line. Face ID also unlocks
  automatically.
- **Vault:** "vault" title, storage hero card, "Library" section,
  arch masonry with museum captions, tab bar.
- **People:** "people" title, gold "Choose a photo", "Found" results
  in the same masonry.
- **Storage:** hero card, Archive stats card, Security card, Lock.
- **Photograph / Film:** navigation title, the work on the field,
  Share/Verify/Delete-original labeled buttons; storyboard strip.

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
  the skin surreal (palette, type, orb, arches, color fields).
- **Do** keep one motif and one primary action per screen.
- **Don't** add shadows, badges, emoji, or a second accent color.
- **Don't** introduce new colors or typefaces; extend this document first.
- **Don't** trade legibility for mood: bone on ink stays high-contrast,
  every target ≥44pt, Reduce Motion is respected.
