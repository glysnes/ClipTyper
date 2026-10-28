#!/bin/bash
# Bygger ClipTyper.app i samme mappe. Krever: xcode-select --install
set -e
cd "$(dirname "$0")"

APP="ClipTyper.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"

swiftc -O ClipTyper.swift -o "$APP/Contents/MacOS/ClipTyper" -framework Cocoa -framework Carbon

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>ClipTyper</string>
    <key>CFBundleIdentifier</key><string>no.geir.cliptyper</string>
    <key>CFBundleName</key><string>ClipTyper</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSUIElement</key><true/>
</dict>
</plist>
EOF

codesign --force --deep -s - "$APP"
echo "Ferdig: $(pwd)/$APP"
