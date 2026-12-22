# Design — an empty gallery, one painting per wall

Photo Vault is **extremely minimal, artistic, and surreal**. The interface
borrows from painting, not from other apps. Chrome is stripped to
near-zero: no tab bar, no icons, no cards, no boxes, no shadows. What
remains is a vast color field, one enormous word, one hairline, one
floating object — and the photographs, hung far apart like works in a
gallery. The emptiness is the design.

## Typography — the wow

Type carries the whole identity, so it had to be unforgettable:

| Voice | Font | Why |
|---|---|---|
| Display | **Italiana** | Ultra-minimal high-fashion serif: hairline strokes, tall elegant letterforms, almost no ink. Set lowercase at 76–88pt ("vault", "found"), it reads like a gallery name carved in light. Nothing on iOS looks like it. |
| Body | **Cormorant Garamond Light** | A Garamond reborn for screens — delicate, literary, quietly luxurious at large sizes. |
| Whisper | **Cormorant Garamond Light Italic** | Captions and asides ("your photographs, sealed", "nothing here yet. the wall is waiting."). |
| Wall label | System sans, 10pt, tracking 4, uppercase | Deliberately plain museum captions: "N° 01 — 2026". The only sans in the app, so the serifs stay the ornament. |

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

## Extreme-minimal rules

1. **One word is the header.** "vault" / "found" in Italiana at 76pt,
   a 56pt gold hairline beneath. No navigation title, ever.
2. **Navigation is words.** `add · people · lock` — letterspaced text at
   the foot of the wall. No tab bar, no SF Symbols, no icons anywhere.
3. **Actions are words.** `enter`, `share`, `verify`, `delete original`.
   No pills, no fills, no borders. Pressed state is a fade, nothing more.
4. **Photographs are arch windows** floating on the field, two per row
   with 34pt gutters and 44pt of air between rows, each captioned like a
   museum label: "N° 01 — 2026" (films: "N° 02 — film, 2026").
5. **One surreal motif per screen.** Lock: the orb. Vault: the orb,
   small, top-right. Empty: the melting form. Detail: nothing — the
   photograph alone on the field.
6. **Motion is a breath.** The orb drifts ±9pt over 7 seconds,
   autoreversing — and is perfectly still under Reduce Motion.
7. **Statistics whisper.** One wall-label line ("12 works · 2.1 GB →
   512 MB"), never a dashboard.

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

- **Lock:** almost empty — floating orb, "vault" at 88pt, hairline,
  italic whisper, the word `enter`. Face ID still unlocks automatically.
- **Vault:** giant "vault", arch windows with museum captions, word
  navigation. Search results retitle the wall "found".
- **Photograph / Film:** the work alone on the field; word actions
  beneath; storyboard frames as plain hairline rectangles.

## Text safety (non-negotiable)

No text may overflow, truncate awkwardly, or overlap — at the smallest
iPhone width (375pt) or the largest Dynamic Type size:

- Giant Italiana titles use `DisplayTitle`: `lineLimit(1)` +
  `minimumScaleFactor(0.45)` + `fixedSize(horizontal: false, vertical:
  true)` + `layoutPriority(1)` — they shrink, never spill.
- Wall labels and word actions: single line, `minimumScaleFactor`
  0.7–0.75, generous horizontal padding (20–40pt).
- Body/italic text wraps with `fixedSize(horizontal: false, vertical:
  true)`; grids scroll; the footer word-row lives in its own reserved
  inset below the scroll view, so navigation words can never collide
  with content; grid bottom padding (64pt) keeps captions clear.
- Safe areas are always respected; only the background field bleeds.

## Do / Don't

- **Do** remove before adding. If a screen feels empty, it is correct.
- **Do** keep one motif per screen; let negative space do the work.
- **Don't** add icons, cards, shadows, badges, pills, or emoji.
- **Don't** introduce new colors or typefaces; extend this document first.
- **Don't** trade legibility for mood: bone on ink stays high-contrast,
  word actions keep ≥44pt touch targets, Reduce Motion is respected.
