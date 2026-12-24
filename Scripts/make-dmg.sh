#!/bin/bash
# Construit dist/Devox-<version>.dmg et son empreinte SHA-256.
#
# Pour une app qui s'ouvre sans alerte chez les autres, il faut un certificat payant d'Apple :
#   SIGN_IDENTITY="Developer ID Application: …" NOTARY_PROFILE=devox ./Scripts/make-dmg.sh
# NOTARY_PROFILE est le nom donné à `xcrun notarytool store-credentials`.
set -euo pipefail
cd "$(dirname "$0")/.."

UNIVERSAL=1 ./Scripts/build-app.sh
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
dmg="dist/Devox-$version.dmg"

staging="$(mktemp -d)"
trap 'rm -rf "$staging"' EXIT
ditto dist/Devox.app "$staging/Devox.app"
ln -s /Applications "$staging/Applications"
rm -f "$dmg"
hdiutil create -volname "Devox $version" -srcfolder "$staging" -format UDZO -quiet "$dmg"

if [ -n "${SIGN_IDENTITY:-}" ]; then codesign --sign "$SIGN_IDENTITY" --timestamp "$dmg"; fi
if [ -n "${NOTARY_PROFILE:-}" ]; then
  xcrun notarytool submit "$dmg" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$dmg"
fi
(cd dist && shasum -a 256 "Devox-$version.dmg" | tee "Devox-$version.dmg.sha256")
# Le site télécharge toujours ce nom : joins aussi ce fichier à chaque version publiée.
cp "$dmg" dist/Devox.dmg
echo "Prêt : $dmg et dist/Devox.dmg"
