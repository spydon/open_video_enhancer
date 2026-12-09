#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "error: $*" >&2
  exit 1
}

[[ $# -eq 1 ]] || fail "usage: tool/verify_tools.sh <path to .app or to vendor/>"
[[ "$(uname -m)" == arm64 ]] || fail "the bundled ffmpeg, ffprobe and VapourSynth only run on Apple Silicon, this machine is $(uname -m)"

target=$(cd "$1" && pwd -P)
contents=$target
if [[ -d "$target/Contents" ]]; then
  contents="$target/Contents"
fi
helpers="$contents/Helpers"
resources="$contents/Resources"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

echo "::group::ffmpeg"
"$helpers/ffmpeg" -hide_banner -version
"$helpers/ffmpeg" -hide_banner -filters >"$work/filters.txt"
grep -q ' vidstabtransform ' "$work/filters.txt" || fail "ffmpeg has no vidstabtransform filter"
grep -q ' vidstabdetect ' "$work/filters.txt" || fail "ffmpeg has no vidstabdetect filter"
echo "::endgroup::"

echo "::group::ffprobe"
"$helpers/ffprobe" -hide_banner -version
echo "::endgroup::"

echo "::group::realesrgan-ncnn-vulkan"
status=0
"$helpers/realesrgan-ncnn-vulkan" -h >"$work/realesrgan.txt" 2>&1 || status=$?
cat "$work/realesrgan.txt"
echo "Exit status of -h: $status"
grep -q 'Usage: realesrgan-ncnn-vulkan' "$work/realesrgan.txt" || fail "realesrgan-ncnn-vulkan did not print its usage"
for model in realesr-animevideov3-x2 realesr-animevideov3-x3 realesr-animevideov3-x4 realesrgan-x4plus \
  realesrgan-x4plus-anime RealESRGAN_General_x4_v3 RealESRGAN_General_WDN_x4_v3; do
  for extension in param bin; do
    [[ -s "$resources/realesrgan/models/$model.$extension" ]] || fail "missing model file $model.$extension"
  done
done
echo "::endgroup::"

echo "::group::vspipe"
"$helpers/ffmpeg" -hide_banner -loglevel error -f lavfi -i testsrc2=size=160x120:rate=25:duration=1 \
  -c:v libx264 -pix_fmt yuv420p "$work/source.mp4"
cat >"$work/script.vpy" <<'EOF'
import vapoursynth as vs
from vapoursynth import core

source_path = globals()["source"]
if isinstance(source_path, bytes):
    source_path = source_path.decode()
source = core.bs.VideoSource(source=source_path, cachemode=0)
assert source.num_frames == 25, source.num_frames
blank = core.std.BlankClip(source, length=5)
superclip = core.mv.Super(blank)
vectors = core.mv.Analyse(superclip, isb=False)
core.mv.Compensate(blank, superclip, vectors).set_output()
EOF
"$resources/vapoursynth/vspipe" --info --arg "source=$work/source.mp4" "$work/script.vpy"
"$resources/vapoursynth/vspipe" --container y4m --arg "source=$work/source.mp4" "$work/script.vpy" - |
  "$helpers/ffmpeg" -hide_banner -loglevel error -i - -f framemd5 "$work/frames.txt"
frames=$(grep -vc '^#' "$work/frames.txt")
[[ "$frames" == 5 ]] || fail "expected 5 frames from vspipe, got $frames"
echo "vspipe delivered $frames frames through ffmpeg"
echo "::endgroup::"

if [[ "$contents" != "$target" ]]; then
  codesign --verify --deep --strict --verbose=2 "$target"
fi
echo "All bundled tools run from $target"
