#!/usr/bin/env bash
# E-1: the layer rule. Nothing below the app (Earl) may import SwiftUI or
# AppKit, or reach for settings and global state: Prefs, UserDefaults,
# Sandbox, AppState or a `.shared` singleton (the system's URLSession.shared
# is fine). Those modules take what they
# need as values, so they can be tested and swapped. Prints file:line for
# each hit and exits 1.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LOWER=(EarlCore EarlAudio EarlStages EarlWhisper EarlFluid EarlLLM EarlTestKit EarlLab)
dirs=()
for m in "${LOWER[@]}"; do [[ -d "$ROOT/Sources/$m" ]] && dirs+=("$ROOT/Sources/$m"); done
[[ ${#dirs[@]} -gt 0 ]] || exit 0
hits="$(grep -rnE '^[[:space:]]*import (SwiftUI|AppKit)\b|\bPrefs\.|\bUserDefaults\b|\bSandbox\.|\bAppState\b|\.shared\b' \
    --include='*.swift' "${dirs[@]}" | grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' \
    | grep -vE 'URLSession\.shared' || true)"
if [[ -n "$hits" ]]; then
    echo "Layer rule broken: modules below Earl take settings as values, never from Prefs or the UI." >&2
    echo "${hits//$ROOT\//}" >&2
    exit 1
fi
