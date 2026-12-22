# Wybiera Xcode, jeśli jest zainstalowany; w przeciwnym razie Command Line Tools.
SWIFT_FLAGS=()
HAS_XCODE=0
if xcodebuild -version >/dev/null 2>&1; then
  HAS_XCODE=1
else
  for app in /Applications/Xcode*.app "$HOME"/Applications/Xcode*.app; do
    if [[ -d "$app/Contents/Developer" ]]; then
      export DEVELOPER_DIR="$app/Contents/Developer"
      HAS_XCODE=1
      break
    fi
  done
fi
if [[ $HAS_XCODE == 0 ]]; then
  # CLT 27 nie zawiera wtyczki makr SwiftUI wymaganej przez SDK 27, więc używamy SDK 26.
  clt=/Library/Developer/CommandLineTools
  if [[ ! -e $clt/usr/lib/swift/host/plugins/libSwiftUIMacros.dylib && -d $clt/SDKs/MacOSX26.sdk ]]; then
    export SDKROOT=$clt/SDKs/MacOSX26.sdk
    SWIFT_FLAGS+=(-Xswiftc -plugin-path -Xswiftc "$clt/usr/lib/swift/host/plugins/testing")
  fi
fi
