# CHROMAVORE P1 — native Metal hybrid

Web UI (v78) as control surface + native Metal renderer + native camera + MP4 export.

## Build (Mac or Codemagic)
- Codemagic: connect repo, run workflow `ios-metal-unsigned`.
- Mac: `brew install xcodegen`, place v78 HTML at `Resources/www/index.html`,
  `swift tools/makeicon.swift Resources/Assets.xcassets/AppIcon.appiconset/icon1024.png`,
  `xcodegen generate`,
  `xcodebuild -project ChromavoreMetal.xcodeproj -scheme ChromavoreMetal -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build`,
  then zip `Payload/ChromavoreMetal.app` into an unsigned IPA.

Note: error-diffusion engines remain CPU (sequential); Metal accelerates ordered/pattern/halftone/blue-noise/warp.
