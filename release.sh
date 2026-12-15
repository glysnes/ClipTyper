#!/bin/bash
# Lager en GitHub-utgivelse av versjonen i VERSION. Krever: gh (innlogget) og sertifikatet "ClipTyper Signing".
# Bruk: øk VERSION, commit, og kjør ./release.sh ["Hva som er nytt"]
set -e
cd "$(dirname "$0")"

VERSION="$(tr -d '[:space:]' < VERSION)"
TAG="v$VERSION"

[[ "$VERSION" =~ ^[0-9]+(\.[0-9]+)*$ ]] || { echo "Ugyldig versjon i VERSION: $VERSION" >&2; exit 1; }
[ -z "$(git status --porcelain)" ] || { echo "Arbeidsmappen har ucommitede endringer." >&2; exit 1; }
[ "$(git branch --show-current)" = main ] || { echo "Utgivelser lages fra main." >&2; exit 1; }
if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null || git ls-remote --exit-code --tags origin "$TAG" >/dev/null; then
    echo "$TAG finnes allerede – øk VERSION først." >&2; exit 1
fi

# Bygges utenfor iCloud Drive – File Provider-xattr gjør at streng signaturkontroll feiler
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT
REQUIRE_IDENTITY=1 BUILD_DEST="$OUT" ./build.sh
codesign --verify --deep --strict "$OUT/ClipTyper.app"
[ "$(lipo -archs "$OUT/ClipTyper.app/Contents/MacOS/ClipTyper")" = arm64 ] || { echo "Forventet bare arm64." >&2; exit 1; }
ditto -c -k --norsrc --noextattr --noqtn --keepParent "$OUT/ClipTyper.app" "$OUT/ClipTyper.zip"

# Samme kontroll som appen gjør før den installerer en oppdatering
mkdir "$OUT/check"
ditto -x -k "$OUT/ClipTyper.zip" "$OUT/check"
codesign --verify --deep --strict -R="$(codesign -d -r- "$OUT/ClipTyper.app" 2>&1 | sed -n 's/^designated => //p')" "$OUT/check/ClipTyper.app"

git tag "$TAG"
git push origin main "$TAG"
if [ -n "$1" ]; then
    gh release create "$TAG" "$OUT/ClipTyper.zip" --title "ClipTyper $VERSION" --notes "$1"
else
    gh release create "$TAG" "$OUT/ClipTyper.zip" --title "ClipTyper $VERSION" --generate-notes
fi
echo "Utgitt: ClipTyper $VERSION"
