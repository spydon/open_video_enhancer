#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: tool/fetch_tools.sh [--platform macos|linux|windows] [--sources <directory>]

Downloads the external tools that are bundled with Open Video Enhancer for one
platform, the one this script runs on by default, verifies their checksums and
assembles them under vendor/ at the root of the repository. For macOS the
Apple silicon and Intel builds are merged into universal binaries with lipo
(or llvm-lipo, set LIPO to choose another one):

  vendor/Helpers/      ffmpeg, ffprobe and realesrgan-ncnn-vulkan
  vendor/Resources/    python, vapoursynth/vspipe, realesrgan/models, rnnoise,
                       licenses

With --sources, downloads the source archives that are published next to each
release into the given directory instead, for every platform at once.

Environment:
  OPEN_VIDEO_ENHANCER_TOOLS_CACHE   download cache (default: .tools-cache/)
  OPEN_VIDEO_ENHANCER_VENDOR        output directory (default: vendor/)
  OPEN_VIDEO_ENHANCER_TOOLS_MIRROR  base URL that is tried with the cache file
                                    name of an artifact when its URL fails
EOF
}

manifest() {
  cat <<'EOF'
macos-arm64  tool    ffmpeg                ffmpeg-N-129895-g2e35c08f41-macos-arm64.zip                     15a432b28852067691481a9a91ecac3fba741c19cc00eff99fcf8a8135a85d20  GPL-3.0-or-later          https://ffmpeg.martin-riedl.de/download/macos/arm64/1797088830_N-129895-g2e35c08f41/ffmpeg.zip
macos-arm64  tool    ffprobe               ffprobe-N-129895-g2e35c08f41-macos-arm64.zip                    fc0a454f648baf4b8e2c1aa299307c29bb2713eb97afe73d383824d77121c563  GPL-3.0-or-later          https://ffmpeg.martin-riedl.de/download/macos/arm64/1797088830_N-129895-g2e35c08f41/ffprobe.zip
macos-arm64  tool    ffmpeg-versions       ffmpeg-N-129895-g2e35c08f41-macos-arm64-versions.txt            4ae43a461f347ec3ee5647e6de5766c76ba54f426a8e69258bb352b48d814756  GPL-3.0-or-later          https://ffmpeg.martin-riedl.de/download/macos/arm64/1797088830_N-129895-g2e35c08f41/versions.txt
macos        tool    realesrgan            realesrgan-ncnn-vulkan-20220424-macos.zip                       e0ad05580abfeb25f8d8fb55aaf7bedf552c375b5b4d9bd3c8d59764d2cc333a  MIT,BSD-3-Clause          https://github.com/xinntao/Real-ESRGAN/releases/download/v0.2.5.0/realesrgan-ncnn-vulkan-20220424-macos.zip
macos-arm64  tool    python                cpython-3.13.18+20261215-aarch64-apple-darwin-install_only_stripped.tar.gz  d48c41b0e03bb060c3a87e18b00e4b1947671fb0286fa6c9066e1637f40c82c8  PSF-2.0         https://github.com/astral-sh/python-build-standalone/releases/download/20261215/cpython-3.13.18%2B20261215-aarch64-apple-darwin-install_only_stripped.tar.gz
macos-arm64  tool    wheel                 vapoursynth-83-cp312-abi3-macosx_13_0_arm64.whl                 2468a871a78a21a8c23bb580f87275ba2f72bca8e9d541351a3a5d9705a3c4d9  LGPL-2.1-or-later         https://files.pythonhosted.org/packages/e2/55/cbc04ed8f87b8d3beb9e3dd64ec9fe827be15c613609229a97a36e1e1699/vapoursynth-83-cp312-abi3-macosx_13_0_arm64.whl
macos-arm64  tool    wheel                 vapoursynth_mvtools-29-py3-none-macosx_15_0_arm64.whl           c081fb4b367ebd44f2b56cf38e43ff146dd5f31ec31dacbf6cd8bf6560aa2478  GPL-2.0-or-later          https://files.pythonhosted.org/packages/78/4a/96b5d75b693c0129535246b1626888695e3d335804d8a00e21e285e8ff18/vapoursynth_mvtools-29-py3-none-macosx_15_0_arm64.whl
macos-arm64  tool    wheel                 vapoursynth_bestsource-23-py3-none-macosx_15_0_arm64.whl        61cb508b523e0da1fe7798c8a0b3dae0dd801739cef1ba2062233d34ae12c102  MIT,GPL-3.0-or-later      https://files.pythonhosted.org/packages/97/69/5c721e1324927e07d241e98721df2e4a8a12f29b13f86c4a6b0b8a6ab152/vapoursynth_bestsource-23-py3-none-macosx_15_0_arm64.whl
macos-x86_64 tool    ffmpeg                ffmpeg-9.1-macos-x86_64-evermeet.zip                            9962f7b3c01af9ac89673c91df9ef998343a280ac0857c295e2d2a301820598a  GPL-3.0-or-later          https://evermeet.cx/ffmpeg/ffmpeg-9.1.zip
macos-x86_64 tool    ffprobe               ffprobe-9.1-macos-x86_64-evermeet.zip                           fe81b028c213d6387a5c6b315692b3ceddcd31eb6dae55bbcae257a862573918  GPL-3.0-or-later          https://evermeet.cx/ffmpeg/ffprobe-9.1.zip
macos-x86_64 tool    python                cpython-3.13.18+20261215-x86_64-apple-darwin-install_only_stripped.tar.gz  f42a1c210e73a27dcbecb5bafc0ef6733b5d9f2606c73fc714ecef3e3428cfc0  PSF-2.0         https://github.com/astral-sh/python-build-standalone/releases/download/20261215/cpython-3.13.18%2B20261215-x86_64-apple-darwin-install_only_stripped.tar.gz
macos-x86_64 tool    wheel                 vapoursynth-83-cp312-abi3-macosx_13_0_x86_64.whl                1af3e7b83f76fbd68dc315556eba98bcdc03b866d09695bc55e9cf640dfa5b01  LGPL-2.1-or-later         https://files.pythonhosted.org/packages/d6/49/2c3f9360b38db68fdc5b1ad2a26533ad05840afb72ba7ce4dcc23c9ccb61/vapoursynth-83-cp312-abi3-macosx_13_0_x86_64.whl
macos-x86_64 tool    wheel                 vapoursynth_mvtools-29-py3-none-macosx_15_0_x86_64.whl          31556aaa6ba5e86e286ef7977e0359b547db9ea327143dc587dfc787fd1b9135  GPL-2.0-or-later          https://files.pythonhosted.org/packages/b0/dd/50d1d1e6d831fe92f48fcc2d10794c57252408ace91077ee84d8d7ae4de9/vapoursynth_mvtools-29-py3-none-macosx_15_0_x86_64.whl
macos-x86_64 tool    wheel                 vapoursynth_bestsource-23-py3-none-macosx_15_0_x86_64.whl       648b3aeadde08e233facdacf34e566196c13d9a5b0ab1e4b0a8554c6eab90fdb  MIT,GPL-3.0-or-later      https://files.pythonhosted.org/packages/e3/fe/174e4dc7e5f1bc84eb0575bc7866c41462d8f159eecac0d8fa7e9da91cda/vapoursynth_bestsource-23-py3-none-macosx_15_0_x86_64.whl
linux        tool    ffmpeg                ffmpeg-N-129895-g2e35c08f41-linux-amd64.zip                     ff04a920d9e71d335c41f87c72ff40c9b059ea01648f1fd4c56479d63ec78a00  GPL-3.0-or-later          https://ffmpeg.martin-riedl.de/download/linux/amd64/1797087799_N-129895-g2e35c08f41/ffmpeg.zip
linux        tool    ffprobe               ffprobe-N-129895-g2e35c08f41-linux-amd64.zip                    e600a8ce0649abeff6350d71f1d44556276f9280b1150e6178d5cb594c13f4a2  GPL-3.0-or-later          https://ffmpeg.martin-riedl.de/download/linux/amd64/1797087799_N-129895-g2e35c08f41/ffprobe.zip
linux        tool    ffmpeg-versions       ffmpeg-N-129895-g2e35c08f41-linux-amd64-versions.txt            2cfcac20f5fd3193f1ab60035f815a75841f3958757bbbce5dc909097ca41508  GPL-3.0-or-later          https://ffmpeg.martin-riedl.de/download/linux/amd64/1797087799_N-129895-g2e35c08f41/versions.txt
linux        tool    realesrgan            realesrgan-ncnn-vulkan-20220424-ubuntu.zip                      e5aa6eb131234b87c0c51f82b89390f5e3e642b7b70f2b9bbe95b6a285a40c96  MIT,BSD-3-Clause          https://github.com/xinntao/Real-ESRGAN/releases/download/v0.2.5.0/realesrgan-ncnn-vulkan-20220424-ubuntu.zip
linux        tool    python                cpython-3.13.18+20261215-x86_64-unknown-linux-gnu-install_only_stripped.tar.gz  ff74eb4cbfedf13968cb04545b4626bbcd1c05bf976f7dbaa625cb5143ef44b7  PSF-2.0     https://github.com/astral-sh/python-build-standalone/releases/download/20261215/cpython-3.13.18%2B20261215-x86_64-unknown-linux-gnu-install_only_stripped.tar.gz
linux        tool    wheel                 vapoursynth-83-cp312-abi3-manylinux_2_27_x86_64.manylinux_2_28_x86_64.whl  e3ec2ab4dbd6cec0829623a777ea4342111ca91ee8bdaf51db3b954a8263479f  LGPL-2.1-or-later  https://files.pythonhosted.org/packages/7b/b2/a17916c5d79381e548746f04b4893a42d9d3d444e42aa4ea843a6672f161/vapoursynth-83-cp312-abi3-manylinux_2_27_x86_64.manylinux_2_28_x86_64.whl
linux        tool    wheel                 vapoursynth_mvtools-29-py3-none-manylinux_2_27_x86_64.manylinux_2_28_x86_64.whl  ceee185fe4a6fd4058612823bfb93c4c64e981d661248108de99a6560553bc2a  GPL-2.0-or-later  https://files.pythonhosted.org/packages/a1/7b/fe16b0dd4d032387e39f951e642baf2da4d37086fba4acaf87283a0a257a/vapoursynth_mvtools-29-py3-none-manylinux_2_27_x86_64.manylinux_2_28_x86_64.whl
linux        tool    wheel                 vapoursynth_bestsource-23-py3-none-manylinux_2_28_x86_64.whl    d0ba517360a1ebc2135de18a31e3be52c04d29b139c0a7a3d2e4eb89d790b0ad  MIT,GPL-3.0-or-later      https://files.pythonhosted.org/packages/71/db/e16bae42bb209354ba2c76c654ecbc394c630687124d659cd30554e121a0/vapoursynth_bestsource-23-py3-none-manylinux_2_28_x86_64.whl
windows      tool    ffmpeg                ffmpeg-9.1-full_build.zip                                       f9a83be8f97b8989a223a15e4af234accd0842bacf7c126af5a3aae759785e48  GPL-3.0-or-later          https://github.com/GyanD/codexffmpeg/releases/download/9.1/ffmpeg-9.1-full_build.zip
windows      tool    realesrgan            realesrgan-ncnn-vulkan-20220424-windows.zip                     abc02804e17982a3be33675e4d471e91ea374e65b70167abc09e31acb412802d  MIT,BSD-3-Clause          https://github.com/xinntao/Real-ESRGAN/releases/download/v0.2.5.0/realesrgan-ncnn-vulkan-20220424-windows.zip
windows      tool    python                cpython-3.13.18+20261215-x86_64-pc-windows-msvc-install_only_stripped.tar.gz  8eeb270d51cc9cd544cb6c314719f170b251859b61016ec7915494d016ef5932  PSF-2.0      https://github.com/astral-sh/python-build-standalone/releases/download/20261215/cpython-3.13.18%2B20261215-x86_64-pc-windows-msvc-install_only_stripped.tar.gz
windows      tool    wheel                 vapoursynth-83-cp312-abi3-win_amd64.whl                         3993521487a7eb370b876f275348ad568afaffbb6797d7e1625678f872bcbc84  LGPL-2.1-or-later         https://files.pythonhosted.org/packages/96/51/f113e292432fb0185844634e7f835e1c764866d6788fc1de9d74af77ba10/vapoursynth-83-cp312-abi3-win_amd64.whl
windows      tool    wheel                 vapoursynth_mvtools-29-py3-none-win_amd64.whl                   d64d6525d88ce52572f93e04598083c7cff2a92bf6bc269168130fd7a5227746  GPL-2.0-or-later          https://files.pythonhosted.org/packages/28/f5/1697a4c7238f442a24982a3e5b7b4cbc54d411b40bf3f83b955ab0ed3cc2/vapoursynth_mvtools-29-py3-none-win_amd64.whl
windows      tool    wheel                 vapoursynth_bestsource-23-py3-none-win_amd64.whl                b9fe5a88aa0e6501e45320049f9cf8d2d6978e77d8e75ee84ea6090e9ecca2fa  MIT,GPL-3.0-or-later      https://files.pythonhosted.org/packages/dd/c1/878c1b873c25b1ca6da2ff66fc0968a0fb795f0778446142b4bc0b3ef0bb/vapoursynth_bestsource-23-py3-none-win_amd64.whl
any          tool    model                 RealESRGAN_General_x4_v3.bin                                    85ee266b632a765a725425ba6a5620c088c8aa2939a03063b2d83b3462724cc1  BSD-3-Clause              https://raw.githubusercontent.com/upscayl/custom-models/4b6d2cfa59c7442af115dfc6e50fd8d7d40b96ef/models/RealESRGAN_General_x4_v3.bin
any          tool    model                 RealESRGAN_General_x4_v3.param                                  22174924330297357434ad21ed0af7f4b820008d2a502b492754d130d4142714  BSD-3-Clause              https://raw.githubusercontent.com/upscayl/custom-models/4b6d2cfa59c7442af115dfc6e50fd8d7d40b96ef/models/RealESRGAN_General_x4_v3.param
any          tool    model                 RealESRGAN_General_WDN_x4_v3.bin                                74eae91a6230cbe5b931be6c49141faaff0034976933d4da9accb77c329c8a78  BSD-3-Clause              https://raw.githubusercontent.com/upscayl/custom-models/4b6d2cfa59c7442af115dfc6e50fd8d7d40b96ef/models/RealESRGAN_General_WDN_x4_v3.bin
any          tool    model                 RealESRGAN_General_WDN_x4_v3.param                              22174924330297357434ad21ed0af7f4b820008d2a502b492754d130d4142714  BSD-3-Clause              https://raw.githubusercontent.com/upscayl/custom-models/4b6d2cfa59c7442af115dfc6e50fd8d7d40b96ef/models/RealESRGAN_General_WDN_x4_v3.param
any          tool    speech-model          beguiling-drafter-2018-08-30.rnnn                               ae3f7411e1e6a884f839a4a145c394408398f09854dbc1216ee02faafc98a17b  LicenseRef-no-copyright   https://raw.githubusercontent.com/GregorR/rnnoise-models/3eee541a283fd3b8f81b85b1748e3b9ccbefa04d/beguiling-drafter-2018-08-30/bd.rnnn
any          source  ffmpeg-source         ffmpeg-2e35c08f411878138201cb9be3094819fba3e990.tar.gz          9e8f7f9de48aac4bcb48f19a5b663245d40fcfa71c6e01dfdcfc28d61408b95c  GPL-3.0-or-later          https://github.com/FFmpeg/FFmpeg/archive/2e35c08f411878138201cb9be3094819fba3e990.tar.gz
any          source  ffmpeg-9.1-source ffmpeg-n9.1.tar.gz                                              0ac7c9b9806b58eda00a528dcba316a2f33d291d949438900efa811d04b051bd  GPL-3.0-or-later          https://github.com/FFmpeg/FFmpeg/archive/refs/tags/n9.1.tar.gz
any          source  bestsource-ffmpeg     ffmpeg-28fda48e0bf6d9b47d450250f769a58998f0491f.tar.gz          8639e4aa8b41fa5af786ba8a8ff438c59fb35c186a86b8bcd677b3c230118856  GPL-3.0-or-later          https://github.com/FFmpeg/FFmpeg/archive/28fda48e0bf6d9b47d450250f769a58998f0491f.tar.gz
any          source  vapoursynth-source    vapoursynth-83.tar.gz                                           f3aa83bb4497893f3183b69393edb2ebd2fa904696e11f0f2341ba3b9d87f365  LGPL-2.1-or-later         https://files.pythonhosted.org/packages/e4/9d/b6cd6efdcb337aacd3a18726a9f9dd2b82c58434caf50826378de81960da/vapoursynth-83.tar.gz
any          source  mvtools-source        vapoursynth_mvtools-29.tar.gz                                   e174ee9f07bcc4058c572559572de5c44e3a847b08dd658520a9130a272c587e  GPL-2.0-or-later          https://files.pythonhosted.org/packages/d0/e1/9a83c0b7fe2fa764bd9f309dba5f08e8849ffb87c09cf6cbefd410725fc1/vapoursynth_mvtools-29.tar.gz
any          source  bestsource-source     vapoursynth_bestsource-23.tar.gz                                af19148ed250cc3a5533e391f60508b76c0a8db65243af28c263ec3522734d6e  MIT                       https://files.pythonhosted.org/packages/6e/cb/cb022175c376cc8eca4392791cd493844def6bc6684d57ecbc61937b4e38/vapoursynth_bestsource-23.tar.gz
any          source  fftw-source           fftw-3.3.11.tar.gz                                              5630c24cdeb33b131612f7eb4b1a9934234754f9f388ff8617458d0be6f239a1  GPL-2.0-or-later          https://www.fftw.org/fftw-3.3.11.tar.gz
EOF
}

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
cache=${OPEN_VIDEO_ENHANCER_TOOLS_CACHE:-$root/.tools-cache}
vendor=${OPEN_VIDEO_ENHANCER_VENDOR:-$root/vendor}
mirror=${OPEN_VIDEO_ENHANCER_TOOLS_MIRROR:-}

fail() {
  echo "error: $*" >&2
  exit 1
}

host_platform() {
  case "$(uname -s)" in
    Darwin) echo macos ;;
    Linux) echo linux ;;
    MINGW* | MSYS* | CYGWIN*) echo windows ;;
    *) fail "unsupported operating system $(uname -s)" ;;
  esac
}

sha256_of() {
  if command -v sha256sum >/dev/null; then
    sha256sum "$1" | cut -d ' ' -f 1
  else
    shasum -a 256 "$1" | cut -d ' ' -f 1
  fi
}

download() {
  local file=$1 expected=$2 url=$3
  local target="$cache/$file"
  if [[ -f "$target" ]]; then
    if [[ "$(sha256_of "$target")" == "$expected" ]]; then
      echo "Cached and verified: $file"
      return
    fi
    echo "Cached copy of $file does not match its checksum, downloading it again." >&2
    rm -f "$target"
  fi
  local candidates=("$url")
  if [[ -n "$mirror" ]]; then
    candidates+=("${mirror%/}/$file")
  fi
  local candidate actual
  for candidate in "${candidates[@]}"; do
    echo "Downloading $file from $candidate"
    if ! curl --fail --location --silent --show-error --retry 3 --connect-timeout 30 \
      --output "$target.part" "$candidate"; then
      echo "warning: could not download $file from $candidate" >&2
      continue
    fi
    actual=$(sha256_of "$target.part")
    if [[ "$actual" != "$expected" ]]; then
      rm -f "$target.part"
      fail "checksum mismatch for $file from $candidate: expected $expected, got $actual"
    fi
    mv "$target.part" "$target"
    return
  done
  fail "could not download $file from any source"
}

# An artifact is for every platform (any), for every architecture of the
# platform (macos), or for one architecture of it (macos-arm64), which only
# matches while the tree of that architecture is assembled.
matches_platform() {
  [[ "$1" == any || "$1" == "$platform" || "$1" == "$platform-$arch" ]]
}

fetches_for_platform() {
  [[ "$1" == any || "$1" == "$platform" || "$1" == "$platform"-* ]]
}

fetch_tools() {
  local for_platform kind name file sha256 url
  while read -r for_platform kind name file sha256 _ url; do
    if [[ "$kind" == tool ]] && fetches_for_platform "$for_platform"; then
      download "$file" "$sha256" "$url"
    fi
  done < <(manifest)
}

files_named() {
  local wanted=$1 for_platform kind name file rest
  while read -r for_platform kind name file rest; do
    if [[ "$name" == "$wanted" ]] && matches_platform "$for_platform"; then
      echo "$cache/$file"
    fi
  done < <(manifest)
}

file_named() {
  local files
  files=$(files_named "$1")
  [[ -n "$files" && "$files" != *$'\n'* ]] || fail "expected exactly one artifact named $1 for $platform ${arch:-}"
  echo "$files"
}

require_native() {
  local file=$1
  case "$platform" in
    macos)
      local slices wanted
      slices=$("$lipo" -archs "$file")
      for wanted in "${macos_architectures[@]}"; do
        tr ' ' '\n' <<<"$slices" | grep -qx "$wanted" || fail "$file has no $wanted slice, only $slices"
      done
      ;;
    linux) [[ "$(head -c 4 "$file" | tail -c 3)" == ELF ]] || fail "$file is not a Linux executable" ;;
    windows) [[ "$(head -c 2 "$file")" == MZ ]] || fail "$file is not a Windows executable" ;;
  esac
}

native_path() {
  if command -v cygpath >/dev/null; then
    cygpath -w "$1"
  else
    echo "$1"
  fi
}

extract() {
  local archive=$1 directory=$2
  mkdir -p "$directory"
  if command -v unzip >/dev/null; then
    unzip -q -o "$archive" -d "$directory"
  elif command -v 7z >/dev/null; then
    7z x -y -bso0 -bsp0 "$(native_path "$archive")" -o"$(native_path "$directory")"
  else
    fail "unzip or 7z is needed to extract $archive"
  fi
}

can_run_here() {
  [[ "$platform" == "$(host_platform)" ]] || return 1
  case "$platform" in
    macos) [[ "$(uname -m)" == arm64 || "$(uname -m)" == x86_64 ]] ;;
    linux) [[ "$(uname -m)" == x86_64 ]] ;;
    windows) true ;;
  esac
}

# Fills $1 with the tools of $platform, and for macOS of the architecture
# $arch alone.
assemble_tree() {
  local staging=$1
  local unpack="$cache/unpack-${arch:-$platform}"
  local exe=
  [[ "$platform" == windows ]] && exe=.exe
  rm -rf "$staging" "$unpack"
  mkdir -p "$staging/Helpers" "$staging/Resources/realesrgan" "$staging/Resources/vapoursynth" \
    "$staging/Resources/licenses" "$unpack"

  local tool
  if [[ "$platform" == windows ]]; then
    extract "$(file_named ffmpeg)" "$unpack/ffmpeg"
    local build
    build=$(echo "$unpack"/ffmpeg/ffmpeg-*)
    [[ -d "$build/bin" ]] || fail "unexpected layout of the FFmpeg archive"
    for tool in ffmpeg ffprobe; do
      install -m 755 "$build/bin/$tool.exe" "$staging/Helpers/$tool.exe"
    done
    cp "$build/README.txt" "$staging/Resources/licenses/ffmpeg-build-versions.txt"
  else
    for tool in ffmpeg ffprobe; do
      extract "$(file_named "$tool")" "$unpack"
      install -m 755 "$unpack/$tool" "$staging/Helpers/$tool"
    done
    # The Intel build for macOS publishes its versions on a page that
    # changes with every release, so they are kept in the repository.
    local versions
    versions=$(files_named ffmpeg-versions)
    [[ -n "$versions" ]] || versions="$root/tool/ffmpeg-build-versions-$platform-$arch.txt"
    [[ -f "$versions" ]] || fail "no FFmpeg build versions for $platform ${arch:-}"
    cp "$versions" "$staging/Resources/licenses/ffmpeg-build-versions${arch:+-$arch}.txt"
  fi

  extract "$(file_named realesrgan)" "$unpack/realesrgan"
  install -m 755 "$unpack/realesrgan/realesrgan-ncnn-vulkan$exe" "$staging/Helpers/realesrgan-ncnn-vulkan$exe"
  if [[ "$platform" == windows ]]; then
    cp "$unpack/realesrgan/vcomp140.dll" "$staging/Helpers/"
  fi
  cp -R "$unpack/realesrgan/models" "$staging/Resources/realesrgan/models"
  local model
  while read -r model; do
    cp "$model" "$staging/Resources/realesrgan/models/"
  done < <(files_named model)
  mkdir -p "$staging/Resources/rnnoise"
  cp "$(file_named speech-model)" "$staging/Resources/rnnoise/beguiling-drafter.rnnn"

  tar -xzf "$(file_named python)" -C "$staging/Resources"
  python_paths "$staging"
  local wheel
  while read -r wheel; do
    extract "$wheel" "$site_packages"
  done < <(files_named wheel)
  if [[ "$platform" != windows ]]; then
    install -m 755 "$root/tool/vspipe.sh" "$staging/Resources/vapoursynth/vspipe"
  fi
  rm -rf "$unpack"
}

# Sets python, python_lib and site_packages for the tools in $1.
python_paths() {
  local python_home="$1/Resources/python"
  if [[ "$platform" == windows ]]; then
    python_lib="$python_home/Lib"
    site_packages="$python_lib/site-packages"
    python="$python_home/python.exe"
  else
    python_lib="$python_home/lib"
    site_packages=$(echo "$python_lib"/python3.*/site-packages)
    python=$(echo "$python_home"/bin/python3.*[0-9])
  fi
  [[ -d "$site_packages" ]] || fail "unexpected layout of the standalone Python archive"
}

# Whether $1 is a Mach-O program or library, thin or universal.
is_mach_o() {
  case "$(head -c 4 "$1" | od -An -tx1 | tr -d ' \n')" in
    cffaedfe | feedfacf | cefaedfe | feedface | cafebabe) return 0 ;;
    *) return 1 ;;
  esac
}

# Merges the Apple silicon tree $1 and the Intel tree $2 into $3. Programs
# and libraries that are in both become universal binaries. Files that are
# only in one tree are copied, such as the AVX2 filters of VapourSynth that
# only the Intel build has, and they are only loaded on that architecture.
# Other files that differ only matter when building against Python, such as
# its Makefile and pyconfig.h, and are taken from the Apple silicon tree.
merge_universal() {
  local arm=$1 intel=$2 out=$3
  rm -rf "$out"
  cp -R -p "$arm" "$out"
  local relative merged=0 copied=0 kept=()
  while IFS= read -r -d '' relative; do
    local target="$out/$relative" source="$intel/$relative"
    if [[ ! -e "$target" && ! -L "$target" ]]; then
      mkdir -p "$(dirname "$target")"
      cp -R -p "$source" "$target"
      copied=$((copied + 1))
    elif [[ -L "$source" || -L "$target" ]] || cmp -s "$source" "$target"; then
      continue
    elif is_mach_o "$target" && is_mach_o "$source"; then
      if "$lipo" -archs "$target" | tr ' ' '\n' | grep -qx x86_64; then
        continue
      fi
      "$lipo" -create "$target" "$source" -output "$target.universal"
      cp "$target.universal" "$target"
      rm "$target.universal"
      merged=$((merged + 1))
    else
      kept+=("$relative")
    fi
  done < <(cd "$intel" && find . \( -type f -o -type l \) -print0)
  echo "Merged $merged Mach-O files into universal binaries and copied $copied files that only the Intel build has"
  if [[ ${#kept[@]} -gt 0 ]]; then
    echo "Kept the Apple silicon version of ${#kept[@]} other files that differ:"
    printf '  %s\n' "${kept[@]}"
  fi
}

assemble() {
  local staging="$vendor.partial"
  local exe=
  [[ "$platform" == windows ]] && exe=.exe
  rm -rf "$staging"
  if [[ "$platform" == macos ]]; then
    for arch in "${macos_architectures[@]}"; do
      assemble_tree "$cache/assembled-$arch"
    done
    arch=
    merge_universal "$cache/assembled-arm64" "$cache/assembled-x86_64" "$staging"
    rm -rf "$cache/assembled-arm64" "$cache/assembled-x86_64"
  else
    assemble_tree "$staging"
  fi
  python_paths "$staging"

  if can_run_here; then
    PYTHONDONTWRITEBYTECODE=1 "$python" -I -m compileall -q -j 0 \
      --invalidation-mode unchecked-hash "$python_lib" >/dev/null ||
      echo "warning: some Python modules could not be compiled ahead of time" >&2
  fi

  cp "$root"/licenses/* "$staging/Resources/licenses/"
  cp "$root/THIRD_PARTY_NOTICES.md" "$staging/Resources/licenses/"

  local tool
  for tool in ffmpeg ffprobe realesrgan-ncnn-vulkan; do
    require_native "$staging/Helpers/$tool$exe"
  done
  require_native "$site_packages/vapoursynth/vspipe$exe"
  if [[ "$platform" == macos ]]; then
    require_native "$python"
    local library
    for library in "$python_lib"/libpython3.*.dylib "$site_packages"/vapoursynth/libvapoursynth.*.dylib \
      "$site_packages"/vapoursynth/{libvapoursynthfilters.dylib,libvsscript.dylib,vapoursynth.abi3.so} \
      "$site_packages"/vapoursynth/plugins/*.dylib; do
      require_native "$library"
    done
  fi

  rm -rf "$vendor"
  mv "$staging" "$vendor"
  echo "Assembled $vendor for $platform ($(du -sh "$vendor" | cut -f 1))"
}

fetch_sources() {
  local directory=$1 for_platform kind name file sha256 url
  mkdir -p "$directory"
  while read -r for_platform kind name file sha256 _ url; do
    if [[ "$kind" == source ]]; then
      download "$file" "$sha256" "$url"
      cp "$cache/$file" "$directory/$file"
    elif [[ "$name" == ffmpeg-versions ]]; then
      download "$file" "$sha256" "$url"
      cp "$cache/$file" "$directory/ffmpeg-build-versions-$for_platform.txt"
    fi
  done < <(manifest)
  cp "$root/tool/ffmpeg-build-versions-macos-x86_64.txt" "$directory/"
}

platform=
sources=
while [[ $# -gt 0 ]]; do
  case "$1" in
    --platform)
      [[ $# -ge 2 ]] || fail "--platform needs macos, linux or windows"
      platform=$2
      shift 2
      ;;
    --sources)
      [[ $# -ge 2 ]] || fail "--sources needs a directory"
      sources=$2
      shift 2
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    *)
      usage >&2
      exit 64
      ;;
  esac
done
platform=${platform:-$(host_platform)}
case "$platform" in
  macos | linux | windows) ;;
  *) fail "unknown platform $platform, expected macos, linux or windows" ;;
esac

arch=
macos_architectures=(arm64 x86_64)
lipo=
if [[ "$platform" == macos && -z "$sources" ]]; then
  for candidate in ${LIPO:-} lipo llvm-lipo; do
    if command -v "$candidate" >/dev/null; then
      lipo=$candidate
      break
    fi
  done
  [[ -n "$lipo" ]] || fail "lipo or llvm-lipo is needed to assemble the universal macOS tools"
fi

mkdir -p "$cache"
if [[ -n "$sources" ]]; then
  fetch_sources "$sources"
  exit 0
fi

fetch_tools
assemble
