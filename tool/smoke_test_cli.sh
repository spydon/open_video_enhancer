#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: tool/smoke_test_cli.sh <ffmpeg> <command> [arguments of the command...]

Enhances a short test movie, made with <ffmpeg>, with the command line of the
built application, such as build/linux/x64/release/bundle/open_video_enhancer,
and checks that it leaves progress out of a file, says what it wrote, keeps the
computer awake meanwhile, exits with 0 and leaves a movie behind. Also checks
--help, the exit code of a wrong option, --status and --mcp, and that --queue
opens the window and exports a movie in its queue, which needs a screen and no
open window. On macOS no window is opened, because that takes down the machines
of GitHub, and the movie is enhanced 20 more times, because the application can
quit too early in only some of the runs.
USAGE
}

fail() {
  echo "error: $*" >&2
  if [[ -n ${GITHUB_ACTIONS:-} ]]; then
    local message="$*"
    echo "::error::${message//$'\n'/%0A}"
  fi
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

status_of_queue() { timeout 60 "$@" --status; }
echo "== $* --status"
status_of_queue "$@" | grep -q '"windowOpen": false' || fail "a window is open already, close it first"
if [[ "$(uname)" != Darwin ]]; then
  echo "== $* --queue tape.mov"
  close_window() {
    local window
    window="$(status_of_queue "$@" 2>/dev/null | sed -n 's/.*"processId": \([0-9]*\).*/\1/p' || true)"
    [[ -n $window ]] || return 0
    case "$(uname)" in
      Linux) kill "$window" 2>/dev/null || true ;;
      *) MSYS_NO_PATHCONV=1 taskkill /F /PID "$window" >/dev/null || true ;;
    esac
  }
  trap 'close_window "$@"; rm -rf "$work"' EXIT
  status=0
  timeout 300 "$@" --queue -t vhs --suffix _queued "$movie" > "$work/queue.txt" 2>&1 || status=$?
  cat "$work/queue.txt"
  [[ $status == 0 ]] || fail "--queue exited with $status: $(cat "$work/queue.txt")"
  grep -q '"processId": [0-9]' "$work/queue.txt" || fail "--queue does not tell the process of the window"
  for _ in $(seq 120); do
    status_of_queue "$@" > "$work/status.txt"
    if grep -qE '"status": "(done|failed)"|"windowOpen": false' "$work/status.txt"; then break; fi
    sleep 1
  done
  cat "$work/status.txt"
  grep -q '"windowOpen": true' "$work/status.txt" || fail "the window did not stay open"
  grep -q '"status": "done"' "$work/status.txt" || fail "the window did not export the queued movie"
  [[ -s "$work/tape_queued.mp4" ]] || fail "the queued movie was not written"
fi

echo "== $* --mcp"
printf '%s\n' \
  '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"smoke test","version":"1"}}}' \
  '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"queue_status","arguments":{}}}' |
  timeout 60 "$@" --mcp > "$work/mcp.txt" || fail "--mcp exited with an error"
[[ $(grep -c '^{"jsonrpc":"2.0"' "$work/mcp.txt") == 2 ]] || fail "--mcp did not answer: $(cat "$work/mcp.txt")"
if [[ "$(uname)" != Darwin ]]; then
  grep -q 'tape_queued.mp4' "$work/mcp.txt" || fail "--mcp does not show the queue: $(cat "$work/mcp.txt")"
  close_window "$@"
  trap 'rm -rf "$work"' EXIT
fi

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
