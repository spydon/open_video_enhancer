#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "error: $*" >&2
  exit 1
}

[[ $# -eq 1 ]] || fail "usage: tool/verify_tools.sh <path to .app, to a Linux or Windows bundle, or to vendor/>"

exe=
case "$(uname -s)" in
  Darwin)
    platform=macos
    [[ "$(uname -m)" == arm64 || "$(uname -m)" == x86_64 ]] || fail "the bundled macOS tools do not run on $(uname -m)"
    ;;
  Linux)
    platform=linux
    [[ "$(uname -m)" == x86_64 ]] || fail "the bundled Linux tools only run on x86_64, this machine is $(uname -m)"
    ;;
  MINGW* | MSYS* | CYGWIN*)
    platform=windows
    exe=.exe
    ;;
  *) fail "unsupported operating system $(uname -s)" ;;
esac

native_path() {
  if [[ "$platform" == windows ]]; then
    cygpath -m "$1"
  else
    echo "$1"
  fi
}

target=$(cd "$1" && pwd -P)
if [[ -d "$target/Contents" ]]; then
  helpers="$target/Contents/Helpers"
  resources="$target/Contents/Resources"
elif [[ -d "$target/Helpers" ]]; then
  helpers="$target/Helpers"
  resources="$target/Resources"
else
  helpers="$target/helpers"
  resources="$target/resources"
fi
if [[ "$platform" == windows ]]; then
  vspipe="$resources/python/Lib/site-packages/vapoursynth/vspipe.exe"
else
  vspipe="$resources/vapoursynth/vspipe"
fi
ffmpeg="$helpers/ffmpeg$exe"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
native_work=$(native_path "$work")

if [[ "$platform" == macos ]]; then
  echo "::group::Architectures"
  echo "Running on $(uname -m)"
  site_packages=$(echo "$resources"/python/lib/python3.*/site-packages)
  for file in "$helpers"/{ffmpeg,ffprobe,realesrgan-ncnn-vulkan} "$resources"/python/bin/python3.*[0-9] \
    "$resources"/python/lib/libpython3.*.dylib "$site_packages"/vapoursynth/{vspipe,libvsscript.dylib} \
    "$site_packages"/vapoursynth/plugins/*.dylib; do
    slices=$(lipo -archs "$file")
    echo "$(basename "$file"): $slices"
    for wanted in arm64 x86_64; do
      tr ' ' '\n' <<<"$slices" | grep -qx "$wanted" || fail "$file has no $wanted slice"
    done
  done
  echo "::endgroup::"
fi

echo "::group::ffmpeg"
"$ffmpeg" -hide_banner -version
"$ffmpeg" -hide_banner -filters >"$work/filters.txt"
grep -q ' vidstabtransform ' "$work/filters.txt" || fail "ffmpeg has no vidstabtransform filter"
grep -q ' vidstabdetect ' "$work/filters.txt" || fail "ffmpeg has no vidstabdetect filter"
grep -q ' zscale ' "$work/filters.txt" || fail "ffmpeg has no zscale filter"
grep -q ' tonemap ' "$work/filters.txt" || fail "ffmpeg has no tonemap filter"
echo "::endgroup::"

echo "::group::ffprobe"
"$helpers/ffprobe$exe" -hide_banner -version
echo "::endgroup::"

echo "::group::realesrgan-ncnn-vulkan"
realesrgan="$helpers/realesrgan-ncnn-vulkan$exe"
[[ -f "$realesrgan" ]] || fail "missing $realesrgan"
if [[ "$platform" == windows && ! -f /c/Windows/System32/vulkan-1.dll ]]; then
  echo "::warning::This machine has no Vulkan loader, so realesrgan-ncnn-vulkan is not started."
else
  status=0
  "$realesrgan" -h >"$work/realesrgan.txt" 2>&1 || status=$?
  cat "$work/realesrgan.txt"
  echo "Exit status of -h: $status"
  grep -q 'Usage: realesrgan-ncnn-vulkan' "$work/realesrgan.txt" || fail "realesrgan-ncnn-vulkan did not print its usage"
fi
for model in realesr-animevideov3-x2 realesr-animevideov3-x3 realesr-animevideov3-x4 realesrgan-x4plus \
  realesrgan-x4plus-anime RealESRGAN_General_x4_v3 RealESRGAN_General_WDN_x4_v3; do
  for extension in param bin; do
    [[ -s "$resources/realesrgan/models/$model.$extension" ]] || fail "missing model file $model.$extension"
  done
done
echo "::endgroup::"

echo "::group::speech model"
speech_model="$resources/rnnoise/beguiling-drafter.rnnn"
[[ -s "$speech_model" ]] || fail "missing $speech_model"
cp "$speech_model" "$work/speech.rnnn"
(cd "$work" && "$ffmpeg" -hide_banner -loglevel error -f lavfi -i sine=duration=1 -af arnndn=m=speech.rnnn:mix=0.9 -f null -)
echo "::endgroup::"

echo "::group::vspipe"
"$ffmpeg" -hide_banner -loglevel error -f lavfi -i testsrc2=size=160x120:rate=25:duration=1 \
  -c:v libx264 -pix_fmt yuv420p "$native_work/source.mp4"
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
"$vspipe" --info --arg "source=$native_work/source.mp4" "$native_work/script.vpy"
"$vspipe" --container y4m --arg "source=$native_work/source.mp4" "$native_work/script.vpy" - |
  "$ffmpeg" -hide_banner -loglevel error -i - -f framemd5 "$native_work/frames.txt"
frames=$(grep -vc '^#' "$work/frames.txt")
[[ "$frames" == 5 ]] || fail "expected 5 frames from vspipe, got $frames"
echo "vspipe delivered $frames frames through ffmpeg"
echo "::endgroup::"

if [[ -d "$target/Contents" ]]; then
  codesign --verify --deep --strict --verbose=2 "$target"
fi
echo "All bundled tools run from $target"
