# CHROMAVORE — build, sideload, and App Store submission

## What this app is
A native iOS shell (`WKWebView` + loopback secure-context server + native share sheet)
around the complete CHROMAVORE web studio, bundled **verbatim** at `Resources/www/index.html`
(v72 FLOW+ from `vaccina-lab/Chromavore-ipadm1`). All rendering — 40 dither engines, global
motion, layers, 42 FX, grading, ASCII/CRT/halftone modes, audio-reactive, sequencer, recorder —
runs in the web layer. The legacy Metal overlay is retired (sources kept in-tree, unused).

## 1. Build an unsigned IPA (for testing)
HTML is committed; no download step.

- **GitHub Actions:** push to `main`. `.github/workflows/build.yml` builds on `macos-latest`
  and attaches `ChromavoreMetal-unsigned.ipa` to the `p1` release.
- **Codemagic:** run workflow `ios-metal-unsigned`.
- **Mac:**
  ```sh
  brew install xcodegen
  swift tools/makeicon.swift Resources/Assets.xcassets/AppIcon.appiconset/icon1024.png
  xcodegen generate
  xcodebuild -project ChromavoreMetal.xcodeproj -scheme ChromavoreMetal \
    -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' \
    CODE_SIGNING_ALLOWED=NO build
  APP=$(find ~/Library/Developer/Xcode/DerivedData -name 'ChromavoreMetal.app' -path '*Release-iphoneos*' | head -1)
  mkdir Payload && cp -R "$APP" Payload/ && zip -qr ChromavoreMetal-unsigned.ipa Payload
  ```

## 2. Sideload on your iPad (no paid account needed)
Use **AltStore** or **Sideloadly** with your free Apple ID to re-sign and install the unsigned
IPA. Free provisioning expires after 7 days (AltStore refreshes over Wi-Fi). This is for
testing only — not App Store distribution.

## 3. App Store submission (requires paid Apple Developer account, $99/yr)
An unsigned IPA **cannot** be submitted. You need:

1. **Apple Developer Program** membership.
2. **Signing assets** — either:
   - a **Distribution certificate + App Store provisioning profile**, or
   - an **App Store Connect API key** (recommended for CI; Codemagic can fetch signing
     automatically via `app_store_connect` integration).
3. **App Store Connect app record** — bundle ID `com.vaccinalab.chromavoremetal`, name,
   subtitle, category (Photo & Video or Graphics & Design), age rating, privacy policy URL.
4. **Signed build.** Codemagic example (add to `codemagic.yaml`):
   ```yaml
   environment:
     ios_signing:
       distribution_type: app_store
       bundle_identifier: com.vaccinalab.chromavoremetal
     vars:
       APP_STORE_CONNECT_ISSUER_ID: <issuer>
       APP_STORE_CONNECT_KEY_IDENTIFIER: <key id>
       APP_STORE_CONNECT_PRIVATE_KEY: <Encrypted .p8>
   scripts:
     - name: Fetch signing
       script: app-store-connect fetch-signing-files "$BUNDLE_IDENTIFIER" --type IOS_APP_STORE --create
     - name: Build signed
       script: |
         xcodebuild -project ChromavoreMetal.xcodeproj -scheme ChromavoreMetal \
           -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' \
           CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="Apple Distribution" \
           PROVISIONING_PROFILE_SPECIFIER="..." build
     # then package Payload/ and upload with:
     - name: Upload
       script: app-store-connect publish --path ChromavoreMetal.ipa
   ```
   (GitHub Actions equivalent: import the cert/profile from secrets, or use
   `apple-actions/import-codesign-certs` + `xcodebuild` with manual signing.)
5. **Screenshots** — 6.7" iPhone and 12.9"/13" iPad sets required.
6. **Metadata** — description, keywords, support URL, privacy policy URL (see `PRIVACY.md`,
   host it on GitHub Pages), review notes.

## Compliance already handled in this repo
- ATS restricted to **local networking only** (`NSAllowsLocalNetworking`); app loads only
  bundled content from `127.0.0.1`. No `NSAllowsArbitraryLoads`.
- `ITSAppUsesNonExemptEncryption = false` (no proprietary crypto; standard WebKit only).
- **Privacy manifest** (`PrivacyInfo.xcprivacy`): no tracking, no data collection; required-reason
  APIs declared (FileTimestamp `C617.1`, UserDefaults `CA92.1`, SystemBootTime `35F9.1`).
- **iPad multitasking** enabled (no `UIRequiresFullScreen`); all orientations; device family 1,2.
- Camera / microphone / photo-library-add usage strings present.
- 1024 universal app icon (generated at build time, full-bleed, no transparency).

## Review notes (Guideline 4.2 — minimum functionality)
To pre-empt "repackaged website" concerns, emphasize the native integration in review notes:
native iOS share sheet / Save to Photos, native camera & microphone capture permissions,
fully offline bundled operation (no network required), and a native loopback secure-context
host. The app is a self-contained creative instrument, not a web shortcut.

Native media services (Option 2, `Sources/NativeMedia.swift`) go beyond a web wrapper:
- **PHPickerViewController** import of photos/videos/GIFs straight into the studio (base or layer).
- **AVCaptureSession** camera with torch, zoom and front/back switching; frames feed the web
  renderer over the loopback host.
- **AVAudioEngine** FFT drives the audio-reactive engine, with **CoreHaptics** beat feedback.
- **AVAssetWriter** H.264/MP4 export with muxed microphone audio, saved to Photos, used when
  WKWebView's MediaRecorder is unavailable; native share sheet for all saves.

## Bundled dependency (no remote code)
`gifuct-js` 2.1.2 is bundled locally (`Resources/www/gifuct-js.min.js`); the HTML loads it from
the loopback server, so animated GIF import works fully offline. The app fetches **no remote
code**; the only optional network use is the user-initiated "load image from URL" feature.