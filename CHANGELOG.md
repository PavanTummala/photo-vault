# Changelog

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
