#!/bin/bash
# Bygger ClipTyper.app i samme mappe. Krever: xcode-select --install
set -e
cd "$(dirname "$0")"

# Bygges og signeres utenfor iCloud Drive – File Provider legger på xattr som stopper codesign
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
APP="$WORK/ClipTyper.app"
mkdir -p "$APP/Contents/MacOS"

swiftc -O Sources/*.swift -o "$APP/Contents/MacOS/ClipTyper" -framework Cocoa -framework Carbon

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

# Fast signatur gjør at Nøkkelring- og Tilgjengelighet-tillatelser overlever ny bygging.
# Lag den én gang i Nøkkelring: Sertifikatassistent → Opprett et sertifikat →
# navn "ClipTyper Dev", identitetstype "Selvsignert rot", sertifikattype "Kodesignering".
IDENTITY="ClipTyper Dev"
if security find-identity -p codesigning | grep -q "\"$IDENTITY\""; then
    codesign --force --deep -s "$IDENTITY" "$APP"
else
    echo "Fant ikke sertifikatet \"$IDENTITY\" – signerer ad-hoc (tillatelser må gis på nytt etter hver bygging)."
    codesign --force --deep -s - "$APP"
fi
rm -rf ClipTyper.app
mv "$APP" ClipTyper.app
echo "Ferdig: $(pwd)/ClipTyper.app"
