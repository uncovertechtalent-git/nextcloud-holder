#!/usr/bin/env bash
# Runs the unit tests. With only the Command Line Tools installed (no Xcode), swift-testing lives
# outside the default search paths, so point the compiler and the loader at it.
set -euo pipefail
cd "$(dirname "$0")/.."
dev="$(xcode-select -p)"
if [[ "$dev" == */CommandLineTools ]]; then
  lib="$dev/Library/Developer"
  exec swift test \
    -Xswiftc -F"$lib/Frameworks" -Xlinker -F"$lib/Frameworks" \
    -Xlinker -rpath -Xlinker "$lib/Frameworks" -Xlinker -rpath -Xlinker "$lib/usr/lib" "$@"
fi
exec swift test "$@"
