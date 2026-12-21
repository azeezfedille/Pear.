# Pear. for macOS

A native macOS app built from the same sources as the iOS / iPad app (target `MediaHubMac`, macOS 26 or later).

## Build

```sh
bash p2p-core/scripts/build-xcframework.sh   # now packs iOS and macOS slices into Vendor/P2PCore.xcframework
xcodegen
xcodebuild -project MediaHub.xcodeproj -scheme MediaHubMac -configuration Release -destination 'generic/platform=macOS' build
```

Or run **Build macOS app** from the Actions tab; it uploads `Pear-macOS.zip` (ad-hoc signed: right-click -> Open the first time).

## How it works

- The window always uses the iPad's sidebar layout.
- `MediaHub/Platform/MacCompat.swift` gives the few UIKit names the shared code uses (`UIImage`, `UIColor`, `UIPasteboard`, `UIApplication`, ...) a macOS meaning, and no-ops the iOS-only SwiftUI modifiers.
- `MediaHub/Platform/MacInput.swift` has the Mac versions of the player's click / wheel / keyboard handling, the system volume (Core Audio), the backup file picker and the trailer browser.
- `fullScreenCover` has no macOS equivalent, so the player and setup flow are drawn by `CoverHost` over the whole window.

## Not on the Mac

Update checks (releases carry an .ipa), Wi-Fi network names, the iPad-mode developer toggle's orientation handling, swipe-back.
