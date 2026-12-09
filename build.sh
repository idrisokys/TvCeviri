#!/bin/bash
set -e
cd "$(dirname "$0")"
APP="WebDAV Oynatici.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
for ARCH in arm64 x86_64; do
  swiftc -parse-as-library -O -target $ARCH-apple-macos13.0 App.swift -o bin-$ARCH
done
lipo -create bin-arm64 bin-x86_64 -output "$APP/Contents/MacOS/WebDAVOynatici"
rm bin-arm64 bin-x86_64
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>WebDAVOynatici</string>
<key>CFBundleIdentifier</key><string>local.webdavoynatici</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleName</key><string>WebDAV Oynatici</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsArbitraryLoads</key><true/></dict>
</dict></plist>
PLIST
codesign --force -s - "$APP"
echo "Hazır: $APP"
[ -n "$CI" ] || open "$APP"
