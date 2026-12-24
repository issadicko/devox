#!/bin/bash
# Construit dist/Devox.app.
# SIGN_IDENTITY="Developer ID Application: …" signe avec un certificat. Sans lui, la signature est locale (ad hoc).
set -euo pipefail
cd "$(dirname "$0")/.."

# UNIVERSAL=1 produit une app pour Mac Apple et Mac Intel.
flags=(-c release)
if [ "${UNIVERSAL:-0}" = 1 ]; then flags+=(--arch arm64 --arch x86_64); fi
swift build "${flags[@]}" --product Devox
binary="$(swift build "${flags[@]}" --show-bin-path)/Devox"
app="dist/Devox.app"

if [ ! -f Resources/AppIcon.icns ]; then
  iconset="$(mktemp -d)/AppIcon.iconset"
  swift Scripts/make-icon.swift "$iconset"
  iconutil -c icns "$iconset" -o Resources/AppIcon.icns
fi

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binary" "$app/Contents/MacOS/Devox"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
# La couleur d'accent s'applique quand Réglages Système > Apparence est sur « Multicolore ».
xcrun actool Resources/Assets.xcassets --compile "$app/Contents/Resources" --platform macosx --minimum-deployment-target 14.0 \
  --accent-color AccentColor --output-partial-info-plist "$(mktemp)" > /dev/null
codesign --force --options runtime --sign "${SIGN_IDENTITY:--}" "$app"
codesign --verify --strict "$app"
echo "Prêt : $app"
