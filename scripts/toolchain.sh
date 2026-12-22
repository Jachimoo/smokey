# Picks Xcode when it is ready to use, otherwise the Command Line Tools.
SWIFT_FLAGS=()
HAS_XCODE=0
for dir in "$(xcode-select -p 2>/dev/null)" /Applications/Xcode*.app/Contents/Developer "$HOME"/Applications/Xcode*.app/Contents/Developer; do
  [[ "$dir" == *.app/Contents/Developer && -d "$dir" ]] || continue
  if DEVELOPER_DIR="$dir" xcodebuild -license check >/dev/null 2>&1; then
    export DEVELOPER_DIR="$dir"
    HAS_XCODE=1
    break
  fi
  echo "The Xcode license has not been accepted. Run: sudo DEVELOPER_DIR=\"$dir\" xcodebuild -license" >&2
done
if [[ $HAS_XCODE == 0 ]]; then
  # CLT 27 lacks the SwiftUI macro plugin that SDK 27 needs, so SDK 26 is used.
  clt=/Library/Developer/CommandLineTools
  export DEVELOPER_DIR=$clt
  if [[ ! -e $clt/usr/lib/swift/host/plugins/libSwiftUIMacros.dylib && -d $clt/SDKs/MacOSX26.sdk ]]; then
    export SDKROOT=$clt/SDKs/MacOSX26.sdk
    SWIFT_FLAGS+=(-Xswiftc -plugin-path -Xswiftc "$clt/usr/lib/swift/host/plugins/testing")
  fi
fi
