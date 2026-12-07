#!/usr/bin/env bash
# E-1: golden transcripts. Copies each meeting named in EARL_GOLDEN_MEETINGS
# (colon-separated folder names under EARL_GOLDEN_ROOT, default ~/Meetings)
# into $TMPDIR, transcribes it three ways (Whisper, Parakeet Ultra, Whisper
# without speaker separation) and gathers the turns as <meeting>-<run>.json in
# <out-dir>. Nothing is written to the meetings themselves.
#
#   tools/golden-transcripts.sh <out-dir> [--compare <baseline-dir>]
#
# --compare exits 1 when a result differs from <baseline-dir>/<file> and from
# <baseline-dir>/accepted/<file> (a second accepted version, for Whisper's
# run-to-run variance on the GPU).
set -euo pipefail

usage() { echo "usage: $0 <out-dir> [--compare <baseline-dir>]" >&2; exit 2; }
[[ $# -ge 1 ]] || usage
OUT="$1"; shift
BASE=""
if [[ $# -gt 0 ]]; then
    [[ "$1" == "--compare" && $# -eq 2 ]] || usage
    BASE="$2"
fi
[[ -n "${EARL_GOLDEN_MEETINGS:-}" ]] || { echo "Set EARL_GOLDEN_MEETINGS=<folder>[:<folder>…]" >&2; exit 2; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${EARL_GOLDEN_ROOT:-$HOME/Meetings}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/earl-golden.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$OUT"
export EARL_REPROCESS_WHISPER_CLI="${EARL_REPROCESS_WHISPER_CLI:-$ROOT/vendor/bin/whisper-cli}"
export EARL_REPROCESS_TRANSCRIPT_ONLY=1

# Build once, so each run only pays for the transcription.
"$ROOT/test.sh" --filter ReprocessTool >/dev/null

run() { # <meeting> <run-name> <env…>
    local m="$1" name="$2"; shift 2
    local copy="$WORK/$m-$name"
    rm -rf "$copy"; mkdir -p "$copy"
    for f in meeting.json mic-16k.wav system-16k.wav; do
        [[ -f "$SRC/$m/$f" ]] && cp "$SRC/$m/$f" "$copy/"
    done
    echo "[golden] $m $name"
    env "$@" EARL_REPROCESS="$copy" "$ROOT/test.sh" --skip-build --filter ReprocessTool 2>&1 | grep '\[reprocess\]' || true
    [[ -f "$copy/transcript-raw.json" ]] || { echo "[golden] $m $name: no transcript" >&2; exit 1; }
    cp "$copy/transcript-raw.json" "$OUT/$m-$name.json"
}

IFS=: read -r -a MEETINGS <<< "$EARL_GOLDEN_MEETINGS"
for m in "${MEETINGS[@]}"; do
    run "$m" whisper EARL_REPROCESS_ENGINE=whisper
    run "$m" ultra EARL_REPROCESS_ENGINE=parakeetUltra
    run "$m" whisper-noseparation EARL_REPROCESS_ENGINE=whisper EARL_REPROCESS_NO_SEPARATION=1
done

[[ -n "$BASE" ]] || exit 0
status=0
for f in "$OUT"/*.json; do
    b="$(basename "$f")"
    if cmp -s "$f" "$BASE/$b"; then continue; fi
    if [[ -f "$BASE/accepted/$b" ]] && cmp -s "$f" "$BASE/accepted/$b"; then continue; fi
    echo "[golden] DIFFERS: $b"
    status=1
done
[[ $status == 0 ]] && echo "[golden] all match"
exit $status
