#!/bin/zsh
# Builds AdderBar.app next to this script. Needs only Apple's Command Line Tools.
# "./build.sh install" also puts it in Applications, replacing the one there.
# "./build.sh zip" makes the download instead: one app for Apple silicon and Intel, zipped.
set -e
cd "${0:h}"
FLAGS=(-c release --product AdderBar)
if [[ "$1" == zip ]]; then
  BINS=()
  for arch in arm64 x86_64; do
    ARCH_FLAGS=($FLAGS --triple $arch-apple-macosx14.0 --scratch-path .build/release-$arch)
    swift build $ARCH_FLAGS
    BINS+=("$(swift build $ARCH_FLAGS --show-bin-path)/AdderBar")
  done
  BIN=.build/AdderBar-universal
  lipo -create $BINS -output $BIN
else
  swift build $FLAGS --scratch-path .build/release-app
  BIN="$(swift build $FLAGS --scratch-path .build/release-app --show-bin-path)/AdderBar"
fi
[[ -f Packaging/AppIcon.icns ]] || {
  swift Packaging/icon.swift .build/AppIcon.iconset
  iconutil -c icns .build/AppIcon.iconset -o Packaging/AppIcon.icns
}
rm -rf AdderBar.app
mkdir -p AdderBar.app/Contents/{MacOS,Resources}
cp "$BIN" AdderBar.app/Contents/MacOS/AdderBar
strip -x AdderBar.app/Contents/MacOS/AdderBar 2>/dev/null
cp Packaging/Info.plist AdderBar.app/Contents/Info.plist
cp Packaging/AppIcon.icns AdderBar.app/Contents/Resources/
codesign --force --sign - AdderBar.app
codesign --verify --strict AdderBar.app
if [[ "$1" == zip ]]; then
  ZIP="AdderBar-$(plutil -extract CFBundleShortVersionString raw Packaging/Info.plist).zip"
  rm -f "$ZIP"
  ditto -c -k --norsrc --keepParent AdderBar.app "$ZIP"
  rm -rf AdderBar.app
  echo "Made $ZIP"
  exit 0
fi
if [[ "$1" == install ]]; then
  pkill -x AdderBar && sleep 1 || true
  rm -rf /Applications/AdderBar.app
  mv AdderBar.app /Applications/
  open /Applications/AdderBar.app
  echo "Installed in Applications"
  exit 0
fi
echo "Built AdderBar.app ($(du -sh AdderBar.app | cut -f1 | tr -d ' '))"
