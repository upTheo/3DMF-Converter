#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/.."
root="$PWD"
app="$root/build/3DMF Converter.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
export CLANG_MODULE_CACHE_PATH="$root/build/ModuleCache"
xcrun swiftc -disable-sandbox -module-cache-path "$root/build/ModuleCache" -O -target "$(uname -m)-apple-macosx14.0" -framework SwiftUI -framework AppKit \
  main.swift FBX.swift Preview.swift Gallery.swift Text3DMF.swift -o "$app/Contents/MacOS/3DMFConverter"
cp Resources/3DMFConverter.icns "$app/Contents/Resources/"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>3DMFConverter</string>
<key>CFBundleIdentifier</key><string>local.3dmf.converter</string>
<key>CFBundleName</key><string>3DMF Converter</string>
<key>CFBundleDisplayName</key><string>3DMF Converter</string>
<key>CFBundleIconFile</key><string>3DMFConverter</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.11</string>
<key>CFBundleVersion</key><string>11</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
echo "$app"
