#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: tool/smoke_test_cli.sh <ffmpeg> <command> [arguments of the command...]

Enhances a short test movie, made with <ffmpeg>, with the command line of the
built application, such as build/linux/x64/release/bundle/open_video_enhancer,
and checks that it writes progress line by line, says what it wrote, exits
with 0 and leaves a movie behind. Also checks --help and the exit code of a
wrong option.
USAGE
}

fail() {
  echo "error: $*" >&2
  exit 1
}

if [[ $# -lt 2 ]]; then
  usage >&2
  exit 1
fi
ffmpeg="$1"
shift

# macOS has no timeout command, there the job's own time limit applies.
if ! command -v timeout >/dev/null; then
  timeout() { shift; "$@"; }
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
native() {
  if command -v cygpath >/dev/null; then cygpath -w "$1"; else echo "$1"; fi
}
movie="$(native "$work/tape.mov")"
output="$(native "$work/clean.mp4")"

"$ffmpeg" -hide_banner -loglevel error -y \
  -f lavfi -i testsrc=size=640x480:rate=25 \
  -f lavfi -i sine=frequency=440 \
  -t 3 -c:v mpeg4 -c:a aac "$movie"

echo "== $* --help"
timeout 300 "$@" --help > "$work/help.txt" 2>&1 || fail "--help failed: $(cat "$work/help.txt")"
grep -q -- '--template' "$work/help.txt" || fail "--help does not list the options: $(cat "$work/help.txt")"

echo "== $* --strength unknown"
status=0
timeout 300 "$@" --strength unknown "$movie" > "$work/wrong.txt" 2>&1 || status=$?
[[ $status == 64 ]] || fail "a wrong option exited with $status instead of 64: $(cat "$work/wrong.txt")"

echo "== $* -t vhs -o clean.mp4 tape.mov"
status=0
timeout 600 "$@" -t vhs -o "$output" "$movie" > "$work/run.txt" 2>&1 || status=$?
cat "$work/run.txt"
[[ $status == 0 ]] || fail "enhancing exited with $status"
grep -q '^Analyzing tape.mov' "$work/run.txt" || fail "no line about the analysis"
[[ "$(grep -c '^Enhancing: [0-9.]* %' "$work/run.txt")" -ge 2 ]] || fail "no progress lines"
grep -q '^Enhancing: 100.0 %' "$work/run.txt" || fail "the progress did not reach 100 %"
grep -q '^Wrote ' "$work/run.txt" || fail "no line about the written movie"
[[ -s "$work/clean.mp4" ]] || fail "no movie was written"
echo "The command line works."
