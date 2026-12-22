#!/bin/bash
# Buduje dist/Napisy.app z podpisem lokalnym (ad hoc).
set -euo pipefail
cd "$(dirname "$0")"
source scripts/toolchain.sh

if [[ $HAS_XCODE == 1 ]]; then
  echo "Buduję przez xcodebuild…"
  xcodebuild -scheme Napisy -configuration Release -destination 'platform=macOS,arch=arm64' \
    -derivedDataPath build/DerivedData -skipMacroValidation -quiet CODE_SIGN_IDENTITY=- build
  products=build/DerivedData/Build/Products/Release
else
  echo "Brak Xcode, buduję przez swift build…"
  swift build -c release --product Napisy ${SWIFT_FLAGS[@]+"${SWIFT_FLAGS[@]}"}
  products=$(swift build -c release --show-bin-path ${SWIFT_FLAGS[@]+"${SWIFT_FLAGS[@]}"})
fi

app=dist/Napisy.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" build/AppIcon.iconset
cp "$products/Napisy" "$app/Contents/MacOS/Napisy"
cp Support/Info.plist "$app/Contents/Info.plist"
for bundle in "$products"/*.bundle; do
  [[ -d "$bundle" ]] && cp -R "$bundle" "$app/Contents/Resources/"
done
if [[ ! -f build/AppIcon.icns ]]; then
  swift scripts/make-icon.swift build/AppIcon.iconset
  iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"

codesign --force --sign - "$app"
codesign --verify --strict "$app"
echo "Gotowe: $PWD/$app"
