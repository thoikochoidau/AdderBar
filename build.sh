#!/bin/zsh
# Builds the app next to this script. Needs only Apple's Command Line Tools.
# "./build.sh install" also puts it in Applications, replacing the one there.
# "./build.sh zip" makes the download instead: one app for Apple silicon and Intel, zipped.
set -e
cd "${0:h}"
NAME="macOS Razer DeathAdder Revival"
APP="$NAME.app"
EXE=DeathAdderRevival
FLAGS=(-c release --product $EXE)
if [[ "$1" == zip ]]; then
  BINS=()
  for arch in arm64 x86_64; do
    ARCH_FLAGS=($FLAGS --triple $arch-apple-macosx14.0 --scratch-path .build/release-$arch)
    swift build $ARCH_FLAGS
    BINS+=("$(swift build $ARCH_FLAGS --show-bin-path)/$EXE")
  done
  BIN=.build/$EXE-universal
  lipo -create $BINS -output $BIN
else
  swift build $FLAGS --scratch-path .build/release-app
  BIN="$(swift build $FLAGS --scratch-path .build/release-app --show-bin-path)/$EXE"
fi
[[ -f Packaging/AppIcon.icns ]] || {
  swift Packaging/icon.swift .build/AppIcon.iconset
  iconutil -c icns .build/AppIcon.iconset -o Packaging/AppIcon.icns
}
rm -rf "$APP"
mkdir -p "$APP"/Contents/{MacOS,Resources}
cp "$BIN" "$APP/Contents/MacOS/$EXE"
strip -x "$APP/Contents/MacOS/$EXE" 2>/dev/null
cp Packaging/Info.plist "$APP/Contents/Info.plist"
cp Packaging/AppIcon.icns "$APP/Contents/Resources/"
codesign --force --sign - "$APP"
codesign --verify --strict "$APP"
if [[ "$1" == zip ]]; then
  ZIP="${NAME// /-}-$(plutil -extract CFBundleShortVersionString raw Packaging/Info.plist).zip"
  rm -f "$ZIP"
  ditto -c -k --norsrc --keepParent "$APP" "$ZIP"
  rm -rf "$APP"
  echo "Made $ZIP"
  exit 0
fi
if [[ "$1" == install ]]; then
  # Up to version 1.2 the app was called AdderBar. Both names are the same app, so only one may stay.
  for old in "$NAME" AdderBar; do
    pkill -f "^/Applications/$old.app/Contents/MacOS/" && sleep 1 || true
    rm -rf "/Applications/$old.app"
  done
  mv "$APP" /Applications/
  open "/Applications/$APP"
  echo "Installed in Applications"
  exit 0
fi
echo "Built $APP ($(du -sh "$APP" | cut -f1 | tr -d ' '))"
