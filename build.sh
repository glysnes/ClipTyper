#!/bin/bash
# Bygger ClipTyper.app i samme mappe. Krever: xcode-select --install
set -e
cd "$(dirname "$0")"

# Bygges og signeres utenfor iCloud Drive – File Provider legger på xattr som stopper codesign
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
APP="$WORK/ClipTyper.app"
mkdir -p "$APP/Contents/MacOS"

VERSION="$(tr -d '[:space:]' < VERSION)"
BIN="$APP/Contents/MacOS/ClipTyper"
# Bare Apple Silicon – Intel-Macer støttes ikke
swiftc -O -target arm64-apple-macos13.0 Sources/*.swift -o "$BIN" -framework Cocoa -framework Carbon

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>ClipTyper</string>
    <key>CFBundleIdentifier</key><string>no.geir.cliptyper</string>
    <key>CFBundleName</key><string>ClipTyper</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$VERSION</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSUIElement</key><true/>
</dict>
</plist>
EOF

# Fast signatur gjør at Nøkkelring- og Tilgjengelighet-tillatelser overlever ny bygging.
# Sertifikatet er selvsignert (gyldig til 2046) og ligger i Nøkkelring. Installerte kopier godtar bare
# oppdateringer signert med akkurat dette sertifikatet – ta vare på en sikkerhetskopi av det.
IDENTITY="ClipTyper Signing"
if security find-identity -p codesigning | grep -q "\"$IDENTITY\""; then
    codesign --force --deep -s "$IDENTITY" "$APP"
elif [ "$REQUIRE_IDENTITY" = 1 ]; then
    echo "Fant ikke sertifikatet \"$IDENTITY\" – utgivelser må signeres med det, ellers avviser appen oppdateringen." >&2
    exit 1
else
    echo "Fant ikke sertifikatet \"$IDENTITY\" – signerer ad-hoc (tillatelser må gis på nytt etter hver bygging)."
    codesign --force --deep -s - "$APP"
fi
# BUILD_DEST brukes av release.sh: der havner appen utenfor iCloud Drive, uten File Provider-xattr
DEST="${BUILD_DEST:-$(pwd)}"
rm -rf "$DEST/ClipTyper.app"
mv "$APP" "$DEST/ClipTyper.app"
echo "Ferdig: $DEST/ClipTyper.app (versjon $VERSION)"
