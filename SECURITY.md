# Security

Photo Vault is designed so that **nobody — not a thief, not a hacker, not
the app itself — can get at your photos, and the app cannot harm your
device**. This document states exactly what is and isn't guaranteed, and
how you can verify it yourself.

## App size & supply chain

- **Very small by design (~12 MB):** existing Apple frameworks
  (Vision/Speech/AVFoundation/CryptoKit) plus one tiny bundled ML
  model: SFace face embeddings (~9.4 MB int8 CoreML, OpenCV Zoo,
  Apache-2.0, checksum-pinned fetch + conversion script). No
  third-party code or SDKs. Other bundled assets are the OFL fonts
  (~1.9 MB, checksum-pinned fetch script) and the icon. A smaller
  app is a smaller attack surface: nothing to phone home, nothing to
  hijack, no dependency to compromise.
- **Decoding is explicit:** gallery thumbnails render blurred and a
  photo opens blurred; archive tiles decrypt/decode only where the
  user draws to reveal, or on an explicit full-decode share. Browsing
  never silently materializes plaintext photographs.

## No-malware / no-phone-home guarantees

- **Zero third-party code dependencies.** No Swift Package Manager
  packages, no CocoaPods, no vendored code. Only Apple frameworks
  (SwiftUI, CryptoKit, Vision, PhotoKit, AVFoundation, ImageIO,
  LocalAuthentication). This eliminates the entire software supply-chain
  attack class: there is no third-party code that could be compromised
  upstream. The single non-Apple asset is typography: the Italiana and
  Cormorant Garamond fonts, bundled as data files under the SIL Open
  Font License 1.1 (licenses in `ios/PhotoVault/Resources/Fonts/`).
  The SFace model is data (weights), not executable code; it is
  fetched at build time from a pinned OpenCV Zoo URL, SHA-256
  verified, converted ONNX -> int8 CoreML by `ios/convert_sface.py`,
  and runs only on-device. A face uploaded/taken for search is
  ephemeral — embedding in memory only, discarded on clear/lock;
  only explicit Add person / Save stores name + embedding + face
  crop, inside the encrypted manifest. Fonts are not executable
  code, are parsed only by Apple's text stack,
  and are never fetched at runtime — the app has no network code with
  which to fetch anything. The font binaries are not stored in git; an
  Xcode Run Script build phase (and `ios/fetch-fonts.sh`) downloads them
  **at build time only**, from pinned google/fonts URLs, verifying
  SHA-256 before use and failing the build on any mismatch. That is the
  only network access in the entire build, it happens on the builder's
  machine before the app exists, and the shipped app still contains
  zero networking code.
- **No network code at all.** The app contains no `URLSession`, no sockets,
  no analytics, no ads, no trackers, no remote config, no crash reporting
  SDK. It physically cannot phone home, upload your photos, or receive
  commands. Verify: `grep -rn URLSession ios/` returns nothing, and a
  network monitor (e.g. Little Snitch, Charles, or iOS App Privacy Report)
  will show zero connections.
- **No dynamic code.** No `eval`, no JavaScript bridges, no downloaded
  code, no plug-ins. The only code that runs is the signed app binary.
- **No deep-link command surface.** The app registers no URL schemes and
  accepts no commands from other apps or websites.
- **No private APIs.** Only public, App-Store-approved APIs, so the app
  cannot escape the iOS sandbox or touch other apps' data, your Mac, or
  any other device.
- **Minimal entitlements.** The only entitlement requested is complete
  file protection. No iCloud, no shared containers, no background modes,
  no location, no contacts, no microphone.
- **Open source + privacy manifest.** `PrivacyInfo.xcprivacy` declares no
  tracking and no data collection. Anyone can audit every line.

## Attack surface

| Surface | Exposure | Mitigation |
|---|---|---|
| Network | **None** — no networking code | Cannot be reached or commanded remotely |
| IPC / deep links | **None** — no URL schemes | Other apps cannot drive the vault |
| File parsing | ImageIO, AVFoundation, Vision (Apple's parsers) | Size limits on import, decode failures handled, memory-safe Swift, no force-unwraps on untrusted data |
| Storage at rest | AES-256-GCM per chunk + encrypted manifest | Key in Keychain, biometric-gated, device-only |
| Chunk/manifest tampering | GCM auth tags + SHA-256 per chunk | Tampering is detected; verify before deleting originals |
| Path traversal | Chunk names from manifest | Names validated to stay inside the vault directory |
| Shoulder-surfing / app switcher | Privacy blur shield, auto-lock on background | Key dropped from memory on lock |
| Backup exfiltration | Vault excluded from iCloud/device backup | Encrypted photos don't silently leave the phone |
| Supply chain | Zero code dependencies | Nothing third-party to compromise |

## Encryption design

- **Master key:** 256-bit, generated on-device with CryptoKit's secure
  random source. It never leaves the device and is never stored in
  plaintext.
- **Key storage:** iOS Keychain with
  `kSecAttrAccessibleWhenUnlockedThisDeviceOnly` (not synced to iCloud
  Keychain, not in backups, unavailable while the phone is locked) plus a
  user-presence access control — reading the key requires Face ID, Touch
  ID, or the device passcode.
- **Content encryption:** AES-256-GCM (CryptoKit) with a fresh random
  nonce per chunk. Every tile, thumbnail, video, proxy, storyboard frame,
  and the manifest itself is independently sealed, so search and region
  viewing decrypt only what they need.
- **Integrity:** GCM authentication tags plus a SHA-256 of each ciphertext
  chunk in the manifest, verified before originals can be deleted.
- **File protection:** every vault file uses `NSFileProtectionComplete` —
  unreadable while the device is locked, even with filesystem access.
- **Share temp files:** plaintext exists on disk only during sharing, in a
  random directory with complete file protection, deleted immediately
  after. iOS flash storage makes true secure-erase impossible; prompt
  deletion + hardware encryption is the strongest available guarantee.

## Threat model

Protected against:
- A thief with your locked phone (file protection + Keychain + AES-GCM).
- Someone who gets the vault files (backup extraction, filesystem dump)
  without your unlocked device and biometrics.
- A malicious app or website trying to reach the vault (sandbox, no IPC,
  no network).
- Tampering with vault files (detected via GCM + SHA-256).
- The app itself misbehaving or being compromised upstream (no
  dependencies, no network, no dynamic code, open source).

Not protected against (honest limits — no app can promise these):
- Someone who knows your passcode or can compel your Face ID while the
  vault is unlocked. Auto-lock and the privacy shield reduce the window.
- A fully compromised iOS (jailbreak-level exploits). Platform protections
  — sandbox, code signing, App Store review — are the defense there, and
  this app stays strictly inside them.
- Losing the phone/app: the vault is excluded from backup by default, so
  deleting the app deletes the vault. Export/backup is your choice to make
  explicitly; nothing leaves the device silently.
- Archive quality: vault copies are capped (2560px photos, 1080p video).
  Deleting originals makes the archive copy permanent.

## Verify it yourself

1. Read the source — it's small, commented, and dependency-free.
2. `grep -rn "URLSession\|http" ios/PhotoVault` → no results.
3. Check `ios/PhotoVault/PhotoVault.entitlements` — one entitlement.
4. Run it and watch iOS Settings → Privacy & Security → App Privacy
   Report: zero network activity, zero data collection.
5. Build from source (docs/IOS.md) instead of trusting a binary.

## Responsible disclosure

Found a security issue? Please open a GitHub issue marked `[security]`
without exploit details, or contact the maintainer privately first for
anything sensitive. Fixes will be credited in the changelog.
