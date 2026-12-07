#!/usr/bin/env bash
# Runs the unit tests, with Xcode when it's installed (tools/use-xcode.sh). With
# only the Command Line Tools, Swift Testing needs its framework and library
# paths passed explicitly.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$ROOT/tools/use-xcode.sh"
DEV="$(xcode-select -p)"
FLAGS=()
if [[ "$DEV" == *CommandLineTools* ]]; then
    F="$DEV/Library/Developer/Frameworks"
    L="$DEV/Library/Developer/usr/lib"
    FLAGS=(-Xswiftc "-F$F" -Xlinker "-F$F" -Xlinker -rpath -Xlinker "$F" -Xlinker -rpath -Xlinker "$L")
fi
# ${FLAGS[@]+...}: macOS's bash 3.2 treats an empty array as unset under `set -u`.
swift test --package-path "$ROOT" ${FLAGS[@]+"${FLAGS[@]}"} "$@"
