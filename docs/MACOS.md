# Photo Vault for macOS — build, run & download guide

The macOS app is the **same SwiftUI codebase as iOS**, built as a
**Mac Catalyst** app (native Mac window, same vault format, same
AES-256-GCM encryption, Touch ID / Mac password instead of Face ID).
Requires **macOS 14+ and Xcode 15+**. No Apple Developer account is
needed to build and run it on your own Mac.

> **Honest note:** there is no prebuilt downloadable `.app` in this
> repo yet — Apple requires apps to be code-signed, and a signed
> binary cannot be produced from Linux/CI without a developer
> certificate. The one command below builds it on your Mac in a
> couple of minutes; the sections after it show how to turn that
> into a GitHub **Download** button (Releases) once you have the app.

## Route A — One command: build + open (recommended)

```bash
git clone https://github.com/PavanTummala/photo-vault.git
cd photo-vault
sh scripts/build-macos.sh
```

That fetches the bundled fonts (checksum-verified), builds Release
for Mac Catalyst with ad-hoc signing, copies the result to
`build/PhotoVault.app`, and opens it. First launch: macOS may ask
for Photos permission when you import, and Touch ID / your Mac
password to unlock the vault. To keep it, drag `build/PhotoVault.app`
into `/Applications`.

Prefer Xcode? Open `ios/PhotoVault.xcodeproj`, choose the
**My Mac (Mac Catalyst)** destination at the top, press **Cmd + R**.

## Route B — A Download button on GitHub (Releases)

After Route A, publish the built app so anyone can download it from
the repo's **Releases** page (the closest thing to a download button
GitHub offers):

```bash
cd photo-vault
ditto -c -k --keepParent build/PhotoVault.app PhotoVault-macOS.zip
gh release create v1.0.0 PhotoVault-macOS.zip \
  --title "Photo Vault for macOS" \
  --notes "Mac Catalyst build. Unzip, move to Applications, right-click > Open on first launch."
```

(`gh` = GitHub CLI, `brew install gh && gh auth login` once.)
Downloaders unzip, move the app to Applications, and
**right-click → Open** the first time, because the app is ad-hoc
signed, not notarized. Removing that warning needs the Apple
Developer Program ($99/yr) + notarization — see docs/IOS.md Route C
for the account side; the same certificate notarizes the Mac app.

## Route C — CI builds it for you (GitHub Actions artifact)

The existing workflow only compile-checks iOS. To also produce a
downloadable macOS artifact on every push, add this job to
`.github/workflows/ios.yml` (paste it yourself in the GitHub web
editor — the automation that maintains this repo does not have
permission to edit workflow files):

```yaml
  macos:
    runs-on: macos-latest
    permissions:
      contents: read
    steps:
      - uses: actions/checkout@v4
      - name: Fetch fonts
        run: sh ios/fetch-fonts.sh
      - name: Build macOS (Mac Catalyst, ad-hoc signed)
        run: sh scripts/build-macos.sh
      - name: Zip app
        run: ditto -c -k --keepParent build/PhotoVault.app PhotoVault-macOS.zip
      - uses: actions/upload-artifact@v4
        with:
          name: PhotoVault-macOS
          path: PhotoVault-macOS.zip
```

Then: repo → **Actions** tab → latest run → **Artifacts** →
`PhotoVault-macOS` download. (Artifacts expire after 90 days and
need a GitHub login; Releases in Route B are the permanent public
download.)

## iOS, same idea

```bash
sh scripts/build-ios.sh   # simulator compile-check, no signing
```

Installing on your iPhone still needs Xcode + your Apple ID
(free Personal Team): exact steps in [docs/IOS.md](IOS.md) Route A.
There is no direct-download `.ipa` route outside TestFlight/App
Store — Apple does not allow sideloading unsigned apps.

## macOS notes & honest gaps

- Unlock uses Touch ID if your Mac has it, otherwise your Mac
  password (`deviceOwnerAuthentication`, same Keychain design).
- Import uses the Photos picker (your Mac Photos library). Deleting
  originals works through PhotoKit the same as iOS.
- File protection (`NSFileProtectionComplete`) is an iOS concept;
  on macOS the vault relies on the same AES-256-GCM encryption plus
  FileVault — keep FileVault on.
- The vault file lives in the app's Application Support folder and
  is **separate from the iPhone vault**; moving a vault between
  devices is not built yet (the blob format is portable by design).
- iOS Simulator compile is proven by GitHub Actions (run #15,
  commit fa1d5d3, success). The Mac Catalyst build is not yet
  compile-proven — use Codemagic below or Route A.

## Route D — Codemagic cloud Mac builders (iOS + macOS proof)

`codemagic.yaml` in the repo root builds **both** targets on a
cloud Mac: iOS Simulator (unsigned) and Mac Catalyst (Release),
fonts fetched first, `PhotoVault-macOS.zip` + both `.app` bundles
published as artifacts. Free tier: 500 macOS minutes/month.

Exact connect steps (one-time, ~2 minutes):

1. Go to https://codemagic.io and **Sign up with GitHub**.
2. **Add application** -> choose `PavanTummala/photo-vault`.
3. When asked for the build configuration, pick **codemagic.yaml**
   (not the workflow editor).
4. **Start new build** -> workflow **Photo Vault (iOS + macOS)**,
   branch `main`.
5. When it finishes green, download `PhotoVault-macOS.zip` from
   the build's **Artifacts** — unzip, move to Applications,
   right-click -> Open on first launch (unsigned/ad-hoc).

After that, every push to `main` triggers a Codemagic build
automatically, so both iOS and macOS stay compile-proven.
