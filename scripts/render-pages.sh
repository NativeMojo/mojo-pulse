#!/bin/zsh
# Draw pages of the Pulse window to PNG files, using this Mac's live data and a
# copy of the database. Usage: scripts/render-pages.sh <folder> [page …] [dark] [wait=6]
# Pages: see PulsePage. A page can carry a state and a height: processes:inspect:900
set -e
cd "${0:A:h}/.."
OUT="${1:?folder}"; shift
mkdir -p "$OUT"
LOG="$(swift build 2>&1)" || { print -r -- "$LOG" | grep -E "error" | sort -u; exit 1; }
BIN="$(swift build --show-bin-path)"
sqlite3 "$HOME/Library/Application Support/MojoPulse/pulse.sqlite3" ".backup '$OUT/copy.sqlite3'"
DYLD_FRAMEWORK_PATH="$BIN" "$BIN/MojoPulse" --render "$OUT" --db "$OUT/copy.sqlite3" "$@"
