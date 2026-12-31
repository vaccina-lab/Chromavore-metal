# CHROMAVORE — native iPad shell + bundled web studio

The complete CHROMAVORE dither studio (v72 FLOW+, bundled **verbatim** from
`vaccina-lab/Chromavore-ipadm1`) runs in a full-screen `WKWebView`, hosted from a
loopback-only HTTP server so WebKit treats it as a secure context (required for
camera/microphone `getUserMedia`). A small native bridge maps the web app's
`navigator.share()` to the iOS share sheet (Save to Photos, Files, AirDrop, …).

The web app is the renderer: all 36 dither engines, global motion, layers, 41 FX,
color grading, ASCII/CRT/halftone output modes, audio-reactive, sequencer, recorder.
The earlier "Tier-2" Metal overlay was a lossy subset that hid the web canvas and made
most controls appear dead; it is **retired**. Its sources (`MetalRenderer.swift`,
`Exporter.swift`, `CameraController.swift`, `Shaders/Kernels.metal`) are retained in-tree
for a future verified GPU path but no longer drive the display.

## Layout
- `Resources/www/index.html` — the web studio from ipadm1 (v72), verbatim except the local
  gifuct `<script>` tag.
- `Resources/www/gifuct-js.min.js` — gifuct-js 2.1.2 rebuilt as a local UMD global.
- `Sources/` — SwiftUI app, loopback server, web↔native share bridge.
- `Shaders/`, `Sources/MetalRenderer.swift`, `Sources/Exporter.swift`,
  `Sources/CameraController.swift` — retired Metal/native-renderer experiment (unused).
- `Resources/PrivacyInfo.xcprivacy` — privacy manifest (no tracking, no data collection).
- `tools/makeicon.swift` — renders the 1024 app icon at build time (AppKit, macOS only).

## Build (Mac or CI)
The HTML is committed, so no download step is needed.

- **GitHub Actions:** push to `main` → `.github/workflows/build.yml` builds an unsigned
  IPA on `macos-latest` and attaches it to the `p1` release.
- **Codemagic:** workflow `ios-metal-unsigned` (mac_mini_m2).
- **Mac:**
  ```sh
  brew install xcodegen
  swift tools/makeicon.swift Resources/Assets.xcassets/AppIcon.appiconset/icon1024.png
  xcodegen generate
  xcodebuild -project ChromavoreMetal.xcodeproj -scheme ChromavoreMetal \
    -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' \
    CODE_SIGNING_ALLOWED=NO build
  # zip Payload/ChromavoreMetal.app into an unsigned IPA
  ```

## App Store notes
- ATS is restricted to local networking (`NSAllowsLocalNetworking`); the app loads only
  bundled content from `127.0.0.1`. `ITSAppUsesNonExemptEncryption=false`.
- iPad multitasking enabled (no `UIRequiresFullScreen`); all orientations supported.
- Camera/microphone/photo-library-add usage strings present; data is processed on-device
  and never transmitted, so the privacy manifest declares no collected data.
- **Signing:** an unsigned IPA cannot be submitted. App Store distribution requires a paid
  Apple Developer account, a distribution certificate + provisioning profile (or App Store
  Connect API key in Codemagic), and an App Store Connect app record. See `SUBMISSION.md`.

## Bundled dependency (no remote code)
`gifuct-js` 2.1.2 is bundled locally at `Resources/www/gifuct-js.min.js` (rebuilt as a UMD
global from the npm package, since the upstream CDN `dist` file 404s). The HTML `<script>` tag
points at the local copy — the only intentional deviation from upstream v72 — so animated GIF
import works fully offline with no remote code.