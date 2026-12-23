# Changelog
## 2026-12-23 (SFace face model + naming + tab bar)
- Face identity now SFace (MobileFaceNet, OpenCV Zoo, Apache-2.0):
  Vision detection+landmarks, 5-point alignment, int8 CoreML
  (~9.4 MB) 128-d embeddings, cosine threshold 0.363. Model fetched
  pinned + SHA-256 verified and converted at build time
  (ios/fetch-model.sh); app ~12 MB. Old Vision feature-print
  embeddings won't match — re-import to re-index faces.
- Find by photo / Find by camera in search-bar + menu: search only,
  not stored (ephemeral embedding, discarded on clear/lock). Saving
  a person only via People row "Add person". Bottom tab "Add photos".
- Wording: "Naveen · 12 photos" / "Naveen and Vinu · 2 photos".
- Tab bar: four equal aligned items, minimal, flush bottom.

- Named people: save Naveen/Vinu… by upload/camera (face embedding + encrypted face-crop), right-side scrollable circular people bar, multi-select + text names = intersection search (me AND Naveen). Rename/replace/remove via long-press.

## 2026-12-23 (person search + "me" enrollment)
- Person search: upload a photo or take one realtime (camera) ->
  Vision face embedding -> index search, combined with text filters
  (person + "birthday"/"temple" both apply). People tab: same
  upload/camera + optional words. Camera hidden where unavailable.
- "Me" enrollment: "photos of me" / "my birthday" with no self face
  enrolled prompts inline "Who is 'me'?" (upload/take + birthday if
  missing). Self embedding stored only in the encrypted manifest;
  change/remove in Storage -> About you. Me/birthday now match the
  enrolled face, not just "has a face".

## 2026-12-23 (exact scratch reveal %)
- Reveal % is now the exact scratched area: strokes rasterized on a
  256-wide grid, covered cells counted (like the prototype mask),
  not decoded-tile count. Gallery badge uses the same number.
- Share revealed region masks to the exact strokes: sharp inside,
  frosted blur outside — no longer the full bounding box.
- Brush is a fixed fraction of image width so mask, %, and share agree.
- CI run #16 never acquired a runner (cancelled, zero steps); retrigger.

## 2026-12-23 (iOS CI green; Codemagic connected)
- GitHub Actions iOS build green: run #15, commit fa1d5d3 (fix:
  SDKROOT/SUPPORTED_PLATFORMS set, SWIFT_VERSION 5.0).
- Codemagic connected for cloud macOS (Catalyst) + iOS builds;
  this commit triggers its first push-to-main build.

## 2026-12-23 (layout: tab bar pinned to bottom)
- Tab bar pinned to the very bottom edge (full-bleed background,
  home-indicator inset as padding, no dead strip below the bar);
  content fills the height, scroll bottom padding tightened.

## 2026-12-23 (session reveals, one-liner, tutorial, less text)
- Reveals persist for the search session: what you scratch stays
  revealed when you go back to the gallery and re-open the photo;
  thumbnails show the revealed part sharp with a "% revealed" badge.
  In memory only, never on disk; cleared on new search, Reset blur,
  or lock.
- Opening page one-liner: "Ask → scratch the blur to reveal → share
  only what you choose." Long explanatory text stripped from gallery,
  preview, People, and Storage (short labels/numbers/buttons only).
- First-launch tutorial: 3 cards (Ask → Scratch → Share), Skip,
  shown once.

## 2026-12-23 (CI green: fonts fetched by build phase)
- CI was failing at xcodebuild (exit 70): the workflow does not run
  `ios/fetch-fonts.sh` and the OFL font binaries are not in git, so
  Copy Bundle Resources had missing inputs. Fix inside the project:
  a Run Script build phase before Copy Bundle Resources fetches the
  three pinned fonts with SHA-256 verification (declared inputs/
  outputs, user-script sandboxing off), mirrored in `ios/project.yml`.
  `fetch-fonts.sh` now verifies existing files and downloads
  atomically. Build-time network only; runtime still zero network.
- `scripts/build-macos.sh` hardened: preflight (macOS 14+, Xcode 15+,
  disk space, fonts), `set -euo pipefail`, clear success/failure
  message — install cannot fail silently.

## 2026-12-23 (semantic search, light palette, build audit)
- Semantic search with existing Apple frameworks only (no bundled
  model, app stays <15 MB): at import, VNClassifyImageRequest labels
  + VNRecognizeTextRequest OCR are stored in the encrypted manifest
  index (optional fields, old vaults decode). Leftover query words
  match labels/OCR with synonym expansion (temple→building/structure,
  coffee→cafe/cup, beach→sea/ocean, birthday→cake/party…), ranked by
  Vision confidence, shown as "meaning:" chips. Examples now include
  "golden temple" and "coffee". Honest limit: label-based, not CLIP;
  MobileCLIP (~50 MB) is the future upgrade, against size budget.
- Light minimalist palette: warm bone ground #F7F3EC, ink-navy text,
  soft sage accent #4F7355, sea-glass/rose whispers; strong gold
  removed — pale butter yellow #F2D98C only on initial pages (orb,
  lock button, search chips). Light color scheme, readable contrast.
- Build-error audit (macOS Catalyst + iOS, static — no Swift compiler
  here): scheme now carries BlueprintIdentifier; Info.plist gained
  the bundle keys GENERATE_INFOPLIST_FILE=NO requires; data-protection
  entitlement scoped to iOS SDKs so Catalyst signing cannot trip on
  it; complete-file-protection writes guarded off Catalyst; retroactive
  URL:Identifiable replaced with a ShareItem wrapper; build scripts
  check for Xcode with a clear error. No Actions tool in the GitHub
  connector, so CI run status could not be read from here.

## 2026-12-23 (macOS build support)
- Same SwiftUI codebase now builds for macOS via Mac Catalyst
  (macOS 14+): `SUPPORTS_MACCATALYST` in the Xcode project and
  `ios/project.yml`, Touch ID label on Mac, no code forks.
- One-command builds: `scripts/build-macos.sh` (builds
  `build/PhotoVault.app` ad-hoc signed and opens it) and
  `scripts/build-ios.sh` (simulator compile-check).
- `docs/MACOS.md`: exact build/run steps, how to publish a GitHub
  Releases download, and the CI artifact YAML to paste (workflow
  files cannot be edited by repo automation). README gained a
  Download/build section; docs/IOS.md cross-links macOS.
- Honest: no prebuilt signed `.app` download yet (Apple signing),
  and not yet compiled on a real Mac.

## 2026-12-23 (blur → draw-reveal → decide; app-size budget)
- Decoding is now explicit and visible. Results gallery thumbnails are
  frosted/blurred ("Blurred previews · nothing decoded yet — tap a
  photo, then draw to reveal"), and a photograph opens fully blurred
  (thumbnail only). Drawing a zigzag with a finger decrypts/decodes
  ONLY the 640px tiles intersecting the brush stroke, revealing sharp
  pixels through a brush mask over the blur, with a live meter
  ("% revealed · KB decoded of total") and a gold brush trail.
  Pinch-zoom region viewing removed — zooming is not choosing.
- Decide step: "Share revealed region" (stitches only the decoded
  tiles, cropped to the drawn bounds, temp JPEG deleted after share),
  "Decode fully & share", or "Reset blur" (decoded tiles dropped).
- App-size budget documented (< 15 MB target): existing Apple
  frameworks/models only (Vision/Speech/AVFoundation/CryptoKit), no
  bundled ML models, no third-party code; fonts (~1.9 MB) are the only
  bundled assets. See docs/DESIGN.md and SECURITY.md.

## 2026-12-23 (design, search-first)
- Home is no longer a gallery: "what are you looking for?" with a large
  search field, example queries ("show all images on my birthday",
  "photos of me", "videos", "screenshots", "everything from this
  year"), and text facets (People / Time / Type / Places). Queries are
  parsed on-device against the index (birthday, people/faces, type,
  year/month/today, place/name text) and shown as filter chips before
  any photograph appears. Birthday month/day is asked once and stored
  locally (Storage → About you); import now captures the asset's real
  creation date and screenshot subtype for filtering.
- Arches removed everywhere: results are a clean three-column
  rectangular grid (3pt gaps, 6pt corners, natural aspect) grouped
  under month headers; preview/storyboard rectangular too.
- Tab bar is now Search · People · Add (gold) · Storage · Lock;
  palette, Italiana/Cormorant, orb, storage hero, and labeled buttons
  unchanged. Zero third-party code, no network, security unchanged.

## 2026-12-23 (design, product-grade)
- Redesign: big-company structure faithful to the surreal minimalism.
  Bottom tab bar (Vault · People · Add · Storage · Lock) with SF Symbol
  icons + labels and gold Add button; storage hero card (original →
  vault, % saved, slim gold meter, "one blob · sealed · on this
  iPhone"); People and Storage tabs with section headers/counts and
  Archive/Security stat cards; labeled icon buttons everywhere (gold
  primary "Enter with Face ID" / "Choose a photo" / "Share", secondary
  "Verify" / "Delete original" / "Lock vault"); arch masonry with
  offset columns and alternating heights; 8pt spacing, 44pt+ targets,
  press feedback, text still shrink-safe. Palette, Italiana/Cormorant,
  orb, and color fields unchanged. Presentation only; functionality
  and security unchanged. See docs/DESIGN.md.

## 2026-12-23 (README brief + diagrams)
- README now opens with a short Brief, a feature/how/why table, and
  Mermaid diagrams (architecture, blob format, flow, app screens) that
  render on GitHub. Stale "planned iOS app" wording corrected.

## 2026-12-23 (design, text safety + palette)
- Text can no longer overflow or overlap: DisplayTitle shrinks instead
  of spilling (minimumScaleFactor + lineLimit + fixedSize), labels and
  word actions are single-line shrink-safe, footer navigation sits in
  reserved space below the scrolling grid; checked at 375pt width and
  large Dynamic Type.
- Refined artistic surreal-minimalist palette: bone/cream, ink navy,
  muted gold, dusty rose #B77A72, sage #8B9D84, ochre #C79342, dusk
  violet — soft desaturated pigments as feathered fields only, text
  contrast untouched. See docs/DESIGN.md.

## 2026-12-23 (design, extreme minimal)
- Pushed the iOS design much further: chrome stripped to near-zero —
  no tab bar, icons, cards, or pills. One enormous lowercase word per
  screen, one gold hairline, one floating orb, arch-window photographs
  with museum captions ("N° 01 — 2026"), word-only navigation/actions
  (add · people · lock), slow orb drift respecting Reduce Motion.
- Unique wow typography: bundled Italiana (display) + Cormorant
  Garamond Light/Italic (body), SIL OFL 1.1 with licenses included in
  ios/PhotoVault/Resources/Fonts/; graceful serif fallback if missing;
  ios/fetch-fonts.sh fetches them checksum-verified for clones lacking
  the binary assets. Zero third-party code and no network code remain.
  Presentation only; functionality and security unchanged.

## 2026-12-23 (design)
- Surreal minimal redesign of the iOS app: Rothko color-field backgrounds,
  Magritte orb + arch-masked thumbnails, Dalí soft-blob motif, ink/bone/
  gold palette, serif display type, pill actions, minimal chrome.
  Presentation only; functionality and security unchanged.
  See docs/DESIGN.md.

## 2026-12-23 (iOS app)
- Native SwiftUI iOS app in ios/: Face ID/passcode lock with auto-lock and
  privacy shield, AES-256-GCM per-chunk encryption, master key in Keychain
  (biometric-gated, device-only), complete file protection, backup-excluded
  vault, zero third-party dependencies, no network code.
- HEIC tile archive with region viewing, Vision face search, HEVC video +
  proxy/storyboard preview, verified delete-originals flow.
- SECURITY.md threat model, docs/IOS.md exact install instructions,
  unsigned simulator CI workflow.

## 2026-12-23
- Initial public release: AVIF tile archive, HEVC video with proxy +
  storyboard preview, YuNet/SFace face search inside the blob,
  selected-region tile decode, share extract, verify, demo generator.
- Measured on 12 sample photos: 14.04 MB -> 2.71 MB (80.7% saved).
