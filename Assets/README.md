# App icon

- `AppIcon.png`: generated source image, transparent background.
- `AppIcon.icns`: macOS icon containing 16, 32, 128, 256, and 512 point sizes at 1x and 2x. Resized with macOS `sips` and packed as PNG-backed ICNS entries (`icp4`–`icp6`, `ic07`–`ic10`, `ic11`–`ic14`). The local `iconutil` encoder rejected an otherwise valid iconset, so entries were packed directly. Verified by decoding the final ICNS back to an iconset with `iconutil`, including a 1024×1024 RGBA image.
- Generated using the built-in image generation tool. No API/CLI fallback used.
- `scripts/build-app.sh` copies the ICNS into the app's Resources and sets `CFBundleIconFile` before signing.

## Generation prompt

Use case: logo-brand. Asset type: macOS app icon, single square 1024x1024 image with real transparent outer corners. Primary request: a polished friendly icon for a minimal Japanese manga ZIP reader called Tsuzuki. A bold open manga book with ivory pages, dark ink panel borders and a single small speech bubble, presented on a beautiful deep teal rounded square app tile. Subtle dimensional paper layers and softly raised book, tasteful native Mac desktop app feel, clean precise geometry, excellent recognition at 32 pixels. Centered composition with a generous safe inset around book; rounded square tile occupies approximately 82% of canvas with subtle soft shadow. No letters, no words, no text, no characters or faces, no extra objects, no watermark. The image itself is the icon asset, not a screenshot or icon mockup.
