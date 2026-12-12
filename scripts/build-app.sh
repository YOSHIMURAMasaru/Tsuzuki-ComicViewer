#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/compiler-env.sh
swiftc "${TSUZUKI_SWIFT_FLAGS[@]}" -O -parse-as-library -whole-module-optimization -emit-module -emit-object -module-name ReaderCore -I Sources/ArchiveBridge/include Sources/ReaderCore/*.swift -emit-module-path .build/manual/ReaderCore.swiftmodule -o .build/manual/ReaderCore.o
swiftc "${TSUZUKI_SWIFT_FLAGS[@]}" -O -I Sources/ArchiveBridge/include -I .build/manual Sources/Tsuzuki/*.swift .build/manual/ReaderCore.o -larchive -o .build/manual/Tsuzuki
app="$PWD/dist/Tsuzuki.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Assets/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
cp .build/manual/Tsuzuki "$app/Contents/MacOS/Tsuzuki"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Tsuzuki</string>
<key>CFBundleIdentifier</key><string>local.tsuzuki.reader</string>
<key>CFBundleName</key><string>つづき</string>
<key>CFBundleDisplayName</key><string>つづき</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>CFBundleDocumentTypes</key><array><dict>
<key>CFBundleTypeName</key><string>ZIP / PDF Comic</string>
<key>CFBundleTypeRole</key><string>Viewer</string>
<key>LSHandlerRank</key><string>Alternate</string>
<key>LSItemContentTypes</key><array><string>public.zip-archive</string><string>com.adobe.pdf</string></array>
</dict></array>
</dict></plist>
PLIST
codesign --force --sign - "$app"
printf '%s\n' "$app"
