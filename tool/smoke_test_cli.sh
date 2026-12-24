#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: tool/smoke_test_cli.sh <ffmpeg> <command> [arguments of the command...]

Enhances a short test movie, made with <ffmpeg>, with the command line of the
built application, such as build/linux/x64/release/bundle/open_video_enhancer,
and checks that it leaves progress out of a file, says what it wrote, keeps the
computer awake meanwhile, exits with 0 and leaves a movie behind. Also checks --help and the exit code of a
wrong option. On macOS the movie is enhanced 20 more times, because the
application can quit too early in only some of the runs.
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
# Whether the application keeps the computer from falling asleep.
keeps_awake() {
  case "$(uname)" in
    Darwin) pmset -g assertions | grep 'caffeinate asserting on behalf of' >/dev/null ;;
    Linux) systemd-inhibit --list | grep 'Open Video Enhancer' >/dev/null ;;
    *) MSYS_NO_PATHCONV=1 powercfg /requests | grep 'Open Video Enhancer: Exporting a movie' >/dev/null ;;
  esac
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
timeout 600 "$@" -t vhs -o "$output" "$movie" > "$work/run.txt" 2>&1 &
run=$!
kept_awake=false
while kill -0 "$run" 2>/dev/null; do
  if keeps_awake; then
    kept_awake=true
    break
  fi
  sleep 0.2
done
wait "$run" || status=$?
cat "$work/run.txt"
[[ $status == 0 ]] || fail "enhancing exited with $status"
grep -q '^Analyzing tape.mov' "$work/run.txt" || fail "no line about the analysis"
# Progress is only for a terminal, the output here goes to a file.
if grep -q ' %' "$work/run.txt"; then
  fail "progress was written to a file"
fi
grep -q '^Wrote ' "$work/run.txt" || fail "no line about the written movie"
[[ -s "$work/clean.mp4" ]] || fail "no movie was written"
[[ $kept_awake == true ]] || fail "the computer could have fallen asleep while enhancing"
! keeps_awake || fail "the computer is still kept awake after enhancing"

if [[ "$(uname)" == Darwin ]]; then
  echo "== 20 more runs, 4 at a time"
  seq 20 | xargs -P 4 -I{} sh -c '
    run="$1"; work="$2"; movie="$3"; shift 3
    "$@" -t vhs -o "$work/clean-$run.mp4" "$movie" > "$work/run-$run.txt" 2>&1 ||
      echo "exited with $?" >> "$work/run-$run.txt"
  ' sh {} "$work" "$movie" "$@"
  failed=0
  for run in $(seq 20); do
    if ! grep -q '^Wrote ' "$work/run-$run.txt" || [[ ! -s "$work/clean-$run.mp4" ]]; then
      echo "Run $run wrote no movie:"
      cat "$work/run-$run.txt"
      failed=$((failed + 1))
    fi
  done
  [[ $failed == 0 ]] || fail "$failed of 20 runs wrote no movie"
fi
echo "The command line works."
