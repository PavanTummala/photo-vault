# Photo Vault for iOS — build & install guide

SwiftUI app, iOS 17+, **zero third-party dependencies** (Apple frameworks
only). See [../SECURITY.md](../SECURITY.md) for the security design.
Building for **macOS** instead? Same codebase via Mac Catalyst —
one command in [MACOS.md](MACOS.md).

> **Honest note:** an installable, signed iPhone build cannot be produced
> from Linux or from this repo's CI — Apple requires code signing with
> *your* Apple ID / developer certificate on a Mac. The steps below are
> the exact routes. Route A is free and takes ~15 minutes.

## Route A — Free: install on your own iPhone with Xcode

You need: a Mac, your iPhone, a USB cable, and any Apple ID (free).

1. **Install Xcode** from the Mac App Store (free, ~12 GB). Open it once
   and let it install additional components if asked.
2. **Clone the repo** in Terminal:
   ```bash
   git clone https://github.com/PavanTummala/photo-vault.git
   sh photo-vault/ios/fetch-fonts.sh   # bundled OFL fonts, checksum-verified (no-op if already present)
   cd photo-vault
   ```
3. **Open the project:** double-click `ios/PhotoVault.xcodeproj`
   (or `open ios/PhotoVault.xcodeproj` in Terminal).
4. **Sign in with your Apple ID:** Xcode menu → **Settings…** →
   **Accounts** tab → **+** (bottom-left) → **Apple ID** → sign in.
5. **Select your team:** click the **PhotoVault** project in the left
   sidebar → **PhotoVault** target → **Signing & Capabilities** tab →
   check **Automatically manage signing** → **Team:** choose
   **Your Name (Personal Team)**.
6. **Connect your iPhone** to the Mac with the cable. Unlock the iPhone.
   If it asks **"Trust This Computer?"**, tap **Trust** and enter your
   passcode.
7. **Enable Developer Mode on the iPhone** (iOS 16+): **Settings** →
   **Privacy & Security** → scroll to **Developer Mode** → turn it **On**
   → tap **Restart** → after restart, unlock and tap **Turn On** →
   enter passcode. (If Developer Mode doesn't appear, first try step 9 —
   it appears after Xcode sees the device.)
8. **Pick your iPhone as the destination:** in Xcode's top toolbar, click
   the device/simulator selector and choose your iPhone by name.
9. **Build & run:** press **Cmd + R**. Xcode compiles, signs with your
   free Personal Team certificate, and installs the app.
10. **Trust the developer certificate on the iPhone** (first run only):
    the app may refuse to open with "Untrusted Developer". Go to
    **Settings** → **General** → **VPN & Device Management** → tap your
    Apple ID under **Developer App** → **Trust "your@email"** → **Trust**.
    Then open **Photo Vault** from the Home Screen.
11. **First launch:** tap **Unlock with Face ID**, allow Face ID and
    Photos access when asked, tap **+** and import a few photos.

### Free-route limits

- The app **expires after 7 days** (free provisioning). Just reconnect
  and press **Cmd + R** again to renew — your vault data stays.
- Max 3 sideloaded apps per free Apple ID.
- No TestFlight/App Store distribution (that's Route B/C).

## Route B — TestFlight (share with testers, 90-day builds)

Requires the **Apple Developer Program** (US$99/year):
developer.apple.com → **Account** → enroll.

1. In Xcode: **Settings → Accounts** → sign in with the enrolled Apple ID.
2. Target **Signing & Capabilities** → select your paid **Team**.
3. Go to **appstoreconnect.apple.com** → **My Apps** → **+** →
   **New App** → platform iOS, name "Photo Vault", bundle ID
   `com.pavantummala.photovault`, any SKU → **Create**.
4. In Xcode, set the run destination to **Any iOS Device (arm64)**.
5. **Product** menu → **Archive**. When done, the Organizer opens.
6. Select the archive → **Distribute App** → **App Store Connect** →
   **Upload** → keep defaults → **Upload**.
7. Wait ~10–30 min for processing email. In App Store Connect →
   your app → **TestFlight** tab → answer the export-compliance question
   (the app uses standard encryption only: AES via CryptoKit — declare
   accordingly) → add **Internal Testers** (yourself/team) or create an
   external group with a public link.
8. Testers install the **TestFlight** app from the App Store and accept
   the invite. Builds last **90 days**.

## Route C — App Store release checklist

- [ ] Apple Developer Program membership active
- [ ] App icon 1024×1024 added to `Assets.xcassets/AppIcon` (placeholder
      slots are in the project; drop in real artwork)
- [ ] Screenshots (6.7" and 6.1" iPhone) in App Store Connect
- [ ] Privacy nutrition label: **Data Not Collected** (matches
      `PrivacyInfo.xcprivacy`)
- [ ] Export compliance: uses standard encryption (CryptoKit AES) —
      typically qualifies for the mass-market exemption; declare in
      App Store Connect and add `ITSAppUsesNonExemptEncryption = NO`
      to Info.plist if your declaration allows
- [ ] Review notes explaining Face ID lock + on-device-only processing,
      with demo steps (import → search → region view → share)
- [ ] Archive + upload (Route B steps 4–6), submit for review

## Troubleshooting

- **"Signing for PhotoVault requires a development team"** → step 5:
  pick your Personal Team.
- **Bundle ID already taken / provisioning error** → change
  `PRODUCT_BUNDLE_IDENTIFIER` in target build settings (and
  `ios/project.yml`) to e.g. `com.yourname.photovault`, then retry.
- **iPhone doesn't appear in Xcode** → unlock it, tap **Trust**, try a
  different cable/port, check **Window → Devices and Simulators**.
- **"Developer Mode" missing in Settings** → connect to Xcode and try
  running once; the menu appears afterwards. Restart the iPhone.
- **App expires / won't open after a week** → free provisioning expired;
  reconnect and **Cmd + R** again (Route A), or use TestFlight (Route B).
- **Face ID prompt never appears** → ensure Face ID is set up in iPhone
  Settings and the app has permission under **Settings → Photo Vault**.
- **Project won't open / file references broken** → regenerate with
  XcodeGen: `brew install xcodegen && cd ios && xcodegen generate`.

## CI

`.github/workflows/ios.yml` builds the app unsigned for the iOS Simulator
on a macOS runner whenever `ios/**` changes — a compile check only; it
cannot produce an installable signed build (see note at top). The
workflow uses only `actions/checkout` plus `xcodebuild` — no third-party
actions.
