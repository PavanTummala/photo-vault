# Design — a quiet gallery at dusk

Photo Vault is minimal, artistic, and surreal. The interface borrows from
painting, not from other apps: restraint over decoration, generous negative
space, and **one surreal motif per screen**. The photographs are the art;
the chrome is the gallery wall.

## Inspirations

| Painter | Borrowed | Where |
|---|---|---|
| **Rothko** | Soft-edged fields of color | Blurred gradient fields behind every screen |
| **Magritte** | Floating objects, arch doorways, horizon lines | Pale orb on the lock/vault screens, arch-masked thumbnails, horizon hairline |
| **Dalí** | Soft melting forms | `SoftBlobShape` — lock screen, empty state, privacy shield |
| **Hokusai** | Deep ink blues | Ink-navy ground `#0B1026` |
| **Klimt** | Muted gold accents | Hairlines, labels, the single filled action |

## Palette

| Token | Hex | Use |
|---|---|---|
| `ink` | `#0B1026` | Ground |
| `inkDeep` | `#070A19` | Ground gradient floor |
| `bone` | `#EDE6DA` | Primary text, orb |
| `boneDim` | bone @ 62% | Secondary text |
| `gold` | `#C9A227` | Accents, hairlines, primary pill |
| `teal` | `#2E6B70` | Dusty teal color field |
| `dusk` | `#3E325F` | Violet color field, placeholders |

Dark only, gallery-like. No pure black, no pure white, no saturated UI blue.

## Typography

- **Display:** system serif (New York), light weight — titles like wall text.
- **Body:** system sans, light, generous line spacing.
- **Labels:** 11pt medium, uppercase, tracking 3 — gallery captions
  ("AN ENCRYPTED GALLERY", "FACE ID · AES-256 · NO NETWORK").

## Motifs & components (`ios/PhotoVault/Views/Theme.swift`)

- `SurrealBackground` — Rothko fields + one floating orb + horizon hairline.
  Deliberately still; animation never competes with photographs.
- `ArchShape` / `archFramed()` — Magritte arch mask + gold hairline frame
  on thumbnails and storyboard frames; portrait 0.78 aspect in the grid.
- `SoftBlobShape` — Dalí form for lock, empty state, privacy shield.
- `PillButtonStyle` — the only button chrome: letterspaced uppercase pill,
  gold-filled for the one primary action, hairline outline otherwise.
- `GalleryLabel`, `Hairline` — captions and the sole divider.
- Minimal chrome: transparent navigation bars, thin gold toolbar icons,
  floating pill import progress, generous padding (24pt grid margins).

## Do / Don't

- **Do** keep one motif per screen; let negative space do the work.
- **Do** let the photo be the brightest thing on screen.
- **Don't** add cards, shadows, badges, gradients on buttons, or emoji.
- **Don't** animate the background or orb.
- **Don't** introduce new colors; extend the palette table first.
- **Don't** trade legibility for mood: bone on ink stays high-contrast,
  touch targets stay ≥44pt, Dynamic Type is respected for body text.

## Screens

- **Lock:** arch doorway outline, soft blob inside it, serif title,
  gold Unlock pill. The vault as a sealed room in a painting.
- **Vault:** arch-framed grid over color fields, orb top-right, storage
  caption in letterspaced label type.
- **Photograph / Film:** near-empty stage, pill actions, arch storyboard
  frames; preview first, decode on share.
