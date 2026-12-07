# Sourced by the scripts that run `swift build` or `swift test`.
# The Command Line Tools can lack the SwiftUI macro plugin (`@State`: "plugin for
# module 'SwiftUIMacros' not found"), so with them selected and Xcode installed,
# use Xcode. A DEVELOPER_DIR already set wins.
_dev="$(xcode-select -p 2>/dev/null || true)"
_xcode=/Applications/Xcode.app/Contents/Developer
if [[ "$_dev" == *CommandLineTools* && -z "${DEVELOPER_DIR:-}" && -d "$_xcode" ]]; then
    export DEVELOPER_DIR="$_xcode"
fi
unset _dev _xcode
