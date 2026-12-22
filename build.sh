#!/bin/bash
# Builds dist/smokey.app with a local (ad hoc) signature.
set -euo pipefail
cd "$(dirname "$0")"
source scripts/toolchain.sh

if [[ $HAS_XCODE == 1 ]]; then
  echo "Building with xcodebuild…"
  xcodebuild -scheme smokey -configuration Release -destination 'platform=macOS,arch=arm64' \
    -derivedDataPath build/DerivedData -skipMacroValidation -quiet CODE_SIGN_IDENTITY=- SWIFT_EMIT_LOC_STRINGS=YES build
  swift scripts/check-strings.swift build/DerivedData/Build/Intermediates.noindex Support
  products=build/DerivedData/Build/Products/Release
else
  echo "Xcode is not ready, building with swift build…"
  swift build -c release --product smokey ${SWIFT_FLAGS[@]+"${SWIFT_FLAGS[@]}"}
  products=$(swift build -c release --show-bin-path ${SWIFT_FLAGS[@]+"${SWIFT_FLAGS[@]}"})
fi

app=dist/smokey.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" build/AppIcon.iconset
cp "$products/smokey" "$app/Contents/MacOS/smokey"
cp Support/Info.plist "$app/Contents/Info.plist"
cp -R Support/*.lproj "$app/Contents/Resources/"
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
echo "Done: $PWD/$app"
