#!/usr/bin/env bash
# E-1: the bench. Runs one step (asr, speakers, echo) with one or more engines
# on the same meetings and prints a table, the app's engine first. Results
# also go to ~/Library/Application Support/Earl/lab/<date>-<step>.json.
#
#   tools/lab.sh asr whisper,ultra --presets realistic,mixed
#   tools/lab.sh asr ultra --param mic-gate=vad+level --set golden --meetings <folder>:<folder>
#   tools/lab.sh speakers pyannote --presets clean,realistic --seeds 1,2 --param threshold=0.6
#   tools/lab.sh echo echo --seeds 1,2,3
#
# Options: --set synthetic|golden, --param key=value (repeatable), --presets,
# --seeds, --minutes (5), --models DIR (Earl's models folder, read only),
# --whisper-cli PATH (vendor/bin's when built), --meetings a:b (golden set,
# copied into $TMPDIR; default $EARL_GOLDEN_MEETINGS).
# Heavy: run one at a time.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
source tools/use-xcode.sh
swift build --product earl-lab >&2
args=("$@")
if [[ " $* " != *" --whisper-cli "* && -x "$ROOT/vendor/bin/whisper-cli" ]]; then
    args+=(--whisper-cli "$ROOT/vendor/bin/whisper-cli")
fi
exec "$(swift build --show-bin-path)/earl-lab" "${args[@]}"
