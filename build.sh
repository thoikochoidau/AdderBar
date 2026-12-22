#!/bin/zsh
# Builds AdderBar.app next to this script. Needs only Apple's Command Line Tools.
# "./build.sh install" also puts it in Applications, replacing the one there.
set -e
cd "${0:h}"
swift build -c release --product AdderBar --scratch-path .build/release-app
BIN="$(swift build -c release --product AdderBar --scratch-path .build/release-app --show-bin-path)/AdderBar"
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
if [[ "$1" == install ]]; then
  pkill -x AdderBar && sleep 1 || true
  rm -rf /Applications/AdderBar.app
  mv AdderBar.app /Applications/
  open /Applications/AdderBar.app
  echo "Installed in Applications"
  exit 0
fi
echo "Built AdderBar.app ($(du -sh AdderBar.app | cut -f1 | tr -d ' '))"
