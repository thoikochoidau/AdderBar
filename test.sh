#!/bin/zsh
# Runs the unit tests. Works with Command Line Tools alone; full Xcode isn't needed.
cd "${0:h}"
F=/Library/Developer/CommandLineTools/Library/Developer
if [[ "$(xcode-select -p)" == *CommandLineTools* ]]; then
  exec swift test -Xswiftc -F$F/Frameworks -Xswiftc -Xfrontend -Xswiftc -disable-cross-import-overlays -Xlinker -F$F/Frameworks -Xlinker -rpath -Xlinker $F/Frameworks -Xlinker -rpath -Xlinker $F/usr/lib "$@"
fi
exec swift test "$@"
