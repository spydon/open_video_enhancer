# Third party notices

Open Video Enhancer itself is MIT licensed (see `LICENSE`). The macOS, Linux
and Windows downloads also contain the third party programs listed below. They
are separate programs that Open Video Enhancer starts as child processes, and
each one keeps its own license. The full license texts are in the `licenses/`
directory of the repository, in `Contents/Resources/licenses/` inside the macOS
application and in `resources/licenses/` next to the Linux and Windows
executables.

The tables below describe the macOS application, whose programs are universal
binaries that run on Apple silicon (arm64) and Intel (x86_64) Macs.
`realesrgan-ncnn-vulkan` is published as a universal binary. FFmpeg, CPython
and the VapourSynth wheels are published separately for each processor, and
`tool/fetch_tools.sh` merges the two builds into universal binaries with
`lipo`. A few libraries only exist in the Intel builds and stay Intel only:
`libvapoursynthfilters_avx2.dylib` and `libvapoursynthfilters_zn4.dylib` of
VapourSynth and the `liblzma.5.dylib` of the BestSource wheel. The Linux and
Windows builds are described [further down](#linux-and-windows).

## Bundled components

| Component                      | Version                                                                                                                                  | License                                                                        | Obtained from                                                                                                                                                                                        | Source                                                                                                                                                                                             | Location in the application                                           |
| ------------------------------ | ---------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------ | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------- |
| FFmpeg (`ffmpeg`, `ffprobe`)   | Apple silicon: git snapshot N-129481-gfd77d02270, static build by Martin Riedl. Intel: FFmpeg 9.1, static build by Helmut K. C. Tessarek | GPL 3.0 or later (configured with `--enable-gpl --enable-version3`)            | Apple silicon: https://ffmpeg.martin-riedl.de/download/macos/arm64/1796396154_N-129481-gfd77d02270/; Intel: https://evermeet.cx/ffmpeg/ffmpeg-9.1.zip and https://evermeet.cx/ffmpeg/ffprobe-9.1.zip | Apple silicon: FFmpeg commit `fd77d0227048e6da85c8879be93917460d19d8b4`; Intel: FFmpeg tag `n9.1`; both attached to each release; build scripts at https://git.martin-riedl.de/ffmpeg/build-script | `Contents/Helpers/ffmpeg`, `Contents/Helpers/ffprobe`                 |
| Real-ESRGAN ncnn Vulkan        | 20220424 (Real-ESRGAN release v0.2.5.0)                                                                                                  | MIT (`licenses/Real-ESRGAN-ncnn-vulkan.txt`)                                   | https://github.com/xinntao/Real-ESRGAN/releases/tag/v0.2.5.0                                                                                                                                         | https://github.com/xinntao/Real-ESRGAN-ncnn-vulkan                                                                                                                                                 | `Contents/Helpers/realesrgan-ncnn-vulkan`                             |
| Real-ESRGAN models             | `realesr-animevideov3` x2, x3 and x4, `realesrgan-x4plus`, `realesrgan-x4plus-anime`                                                     | BSD 3-Clause (`licenses/Real-ESRGAN.txt`)                                      | Same archive as the executable                                                                                                                                                                       | https://github.com/xinntao/Real-ESRGAN                                                                                                                                                             | `Contents/Resources/realesrgan/models/`                               |
| Real-ESRGAN general v3 models  | `RealESRGAN_General_x4_v3`, `RealESRGAN_General_WDN_x4_v3`                                                                               | BSD 3-Clause, as conversions of the Real-ESRGAN `realesr-general-x4v3` models  | https://github.com/upscayl/custom-models at commit `4b6d2cfa59c7442af115dfc6e50fd8d7d40b96ef`                                                                                                        | https://github.com/xinntao/Real-ESRGAN (original weights)                                                                                                                                          | `Contents/Resources/realesrgan/models/`                               |
| RNNoise model                  | `beguiling-drafter-2018-08-30` by Gregor Richards                                                                                        | None needed, its author states that it is not subject to copyright             | https://github.com/GregorR/rnnoise-models at commit `3eee541a283fd3b8f81b85b1748e3b9ccbefa04d`                                                                                                       |
| CPython                        | 3.13.18, python-build-standalone release 20261208, `aarch64-apple-darwin` and `x86_64-apple-darwin` builds                               | Python Software Foundation License 2.0 (`licenses/Python.txt`)                 | https://github.com/astral-sh/python-build-standalone/releases/tag/20261208                                                                                                                           | https://github.com/python/cpython/tree/v3.13.18 and https://github.com/astral-sh/python-build-standalone                                                                                           | `Contents/Resources/python/`                                          |
| VapourSynth (with `vspipe`)    | R82                                                                                                                                      | LGPL 2.1 or later (`licenses/LGPL-2.1.txt`)                                    | PyPI wheels `vapoursynth-82-cp312-abi3-macosx_13_0_arm64.whl` and `vapoursynth-82-cp312-abi3-macosx_13_0_x86_64.whl`                                                                                 | `vapoursynth-82.tar.gz`, attached to each release; https://github.com/vapoursynth/vapoursynth/tree/R82                                                                                             | `Contents/Resources/python/lib/python3.13/site-packages/vapoursynth/` |
| MVTools for VapourSynth        | v29                                                                                                                                      | GPL 2.0 or later (`licenses/GPL-2.0.txt`)                                      | PyPI wheels `vapoursynth_mvtools-29-py3-none-macosx_15_0_arm64.whl` and `vapoursynth_mvtools-29-py3-none-macosx_15_0_x86_64.whl`                                                                     | `vapoursynth_mvtools-29.tar.gz`, attached to each release; https://github.com/dubhatervapoursynth/vapoursynth-mvtools/tree/v29                                                                     | `.../site-packages/vapoursynth/plugins/mvtools.dylib`                 |
| FFTW (single precision)        | 3.3.11                                                                                                                                   | GPL 2.0 or later (`licenses/GPL-2.0.txt`)                                      | Inside the MVTools wheel                                                                                                                                                                             | `fftw-3.3.11.tar.gz`, attached to each release; https://www.fftw.org/                                                                                                                              | `.../site-packages/vapoursynth_mvtools.dylibs/`                       |
| BestSource                     | R23                                                                                                                                      | MIT (`licenses/BestSource.txt`); the binary links FFmpeg statically, see below | PyPI wheels `vapoursynth_bestsource-23-py3-none-macosx_15_0_arm64.whl` and `vapoursynth_bestsource-23-py3-none-macosx_15_0_x86_64.whl`                                                               | `vapoursynth_bestsource-23.tar.gz`, attached to each release; https://github.com/vapoursynth/bestsource/tree/R23                                                                                   | `.../site-packages/vapoursynth/plugins/libbestsource.dylib`           |
| FFmpeg libraries in BestSource | git commit `28fda48e0bf6d9b47d450250f769a58998f0491f`                                                                                    | GPL 3.0 or later (configured with `--enable-gpl --enable-version3`)            | Statically linked into `libbestsource.dylib`                                                                                                                                                         | FFmpeg commit `28fda48e0bf6d9b47d450250f769a58998f0491f`, attached to each release; build steps in `.github/workflows/build.yml` of the BestSource source archive                                  | `.../site-packages/vapoursynth/plugins/libbestsource.dylib`           |

`.../site-packages/` stands for
`Contents/Resources/python/lib/python3.13/site-packages/`.

Because FFmpeg is built with GPL 3.0 components, the `ffmpeg` and `ffprobe`
programs as distributed are covered by the GNU General Public License version 3
(`licenses/GPL-3.0.txt`, with the FFmpeg specific notes in `licenses/FFmpeg.md`).
The same applies to `libbestsource.dylib`.

## Linux and Windows

The Linux (x86_64) and Windows (x64) downloads contain the same components at
the same versions, built for those platforms, except for FFmpeg on Windows.
`Contents/Helpers/` and `Contents/Resources/` of the macOS application become
`helpers/` and `resources/` next to the executable, and on Windows the
`site-packages` directory is `resources/python/Lib/site-packages/`.

| Component                    | Linux                                                                                                                                         | Windows                                                                                                                                                                                |
| ---------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| FFmpeg (`ffmpeg`, `ffprobe`) | The same git snapshot, static build by Martin Riedl from https://ffmpeg.martin-riedl.de/download/linux/amd64/1796396920_N-129481-gfd77d02270/ | FFmpeg 9.1, the static "full" build by Gyan Doshi from https://github.com/GyanD/codexffmpeg/releases/tag/9.1, GPL 3.0 or later. Source: `ffmpeg-n9.1.tar.gz`, attached to each release |
| Real-ESRGAN ncnn Vulkan      | `realesrgan-ncnn-vulkan-20220424-ubuntu.zip` of release v0.2.5.0                                                                              | `realesrgan-ncnn-vulkan-20220424-windows.zip` of release v0.2.5.0, with the Microsoft OpenMP runtime `vcomp140.dll` it ships with                                                      |
| CPython                      | `x86_64-unknown-linux-gnu` build of the same python-build-standalone release                                                                  | `x86_64-pc-windows-msvc` build of the same python-build-standalone release, with the Microsoft C runtime it ships with                                                                 |
| VapourSynth and plugins      | The `manylinux_2_28_x86_64` wheels of the same versions                                                                                       | The `win_amd64` wheels of the same versions                                                                                                                                            |

The library versions inside each FFmpeg build ship as
`resources/licenses/ffmpeg-build-versions.txt`. For Linux this is the
`versions.txt` of the build, for Windows the `README.txt` of the build, which
also lists its configuration.

## Libraries inside the components

### Statically linked into `ffmpeg` and `ffprobe`

The versions below are those of the Apple silicon build. They come from the
`versions.txt` file of the build, which ships as
`Contents/Resources/licenses/ffmpeg-build-versions-arm64.txt` and is attached to
each release. The configuration and library versions of the Intel build ship as
`Contents/Resources/licenses/ffmpeg-build-versions-x86_64.txt`. It links most of
the same libraries, at other versions, plus the
[ones listed after this table](#only-in-the-intel-ffmpeg-and-ffprobe). Both
builds also use Apple system libraries and frameworks, which are not
distributed with the application.

| Library    | Version | License                                                           | Upstream                                             |
| ---------- | ------- | ----------------------------------------------------------------- | ---------------------------------------------------- |
| aom        | 3.15.3  | BSD 2-Clause and the Alliance for Open Media patent license       | https://aomedia.googlesource.com/aom                 |
| dav1d      | 1.5.5   | BSD 2-Clause                                                      | https://code.videolan.org/videolan/dav1d             |
| fontconfig | 2.17.1  | MIT style (fontconfig license)                                    | https://gitlab.freedesktop.org/fontconfig/fontconfig |
| FreeType   | 2.13.0  | FreeType License (chosen from FreeType License or GPL 2.0)        | https://freetype.org                                 |
| FriBidi    | 1.0.18  | LGPL 2.1 or later                                                 | https://github.com/fribidi/fribidi                   |
| HarfBuzz   | 14.4.0  | MIT style (HarfBuzz license)                                      | https://github.com/harfbuzz/harfbuzz                 |
| LAME       | 4.0     | LGPL 2.0 or later                                                 | https://lame.sourceforge.io                          |
| libass     | 0.17.5  | ISC                                                               | https://github.com/libass/libass                     |
| libbluray  | 1.5.0   | LGPL 2.1 or later                                                 | https://code.videolan.org/videolan/libbluray         |
| libklvanc  | 1.7.0   | LGPL 2.1 or later                                                 | https://github.com/stoth68000/libklvanc              |
| libtheora  | 1.2.0   | BSD 3-Clause                                                      | https://www.theora.org                               |
| libvmaf    | 3.2.1   | BSD 2-Clause Plus Patent                                          | https://github.com/Netflix/vmaf                      |
| libvorbis  | 1.3.7   | BSD 3-Clause                                                      | https://xiph.org/vorbis                              |
| libvpx     | 1.17.0  | BSD 3-Clause                                                      | https://chromium.googlesource.com/webm/libvpx        |
| libwebp    | 1.6.0   | BSD 3-Clause                                                      | https://chromium.googlesource.com/webm/libwebp       |
| libxml2    | 2.15.4  | MIT                                                               | https://gitlab.gnome.org/GNOME/libxml2               |
| OpenH264   | 2.7.0   | BSD 2-Clause                                                      | https://github.com/cisco/openh264                    |
| OpenJPEG   | 2.5.4   | BSD 2-Clause                                                      | https://github.com/uclouvain/openjpeg                |
| OpenSSL    | 3.6.5   | Apache 2.0 (`licenses/Apache-2.0.txt`)                            | https://www.openssl.org                              |
| Opus       | 1.6.1   | BSD 3-Clause                                                      | https://opus-codec.org                               |
| rav1e      | 0.8.1   | BSD 2-Clause and the Alliance for Open Media patent license       | https://github.com/xiph/rav1e                        |
| Snappy     | 1.3.1   | BSD 3-Clause                                                      | https://github.com/google/snappy                     |
| SRT        | 1.5.7   | Mozilla Public License 2.0                                        | https://github.com/Haivision/srt                     |
| SVT-AV1    | 4.2.0   | BSD 3-Clause Clear and the Alliance for Open Media patent license | https://gitlab.com/AOMediaCodec/SVT-AV1              |
| vid.stab   | 1.1.2   | GPL 2.0 or later                                                  | https://github.com/georgmartius/vid.stab             |
| VVenC      | 1.14.0  | BSD 3-Clause Clear                                                | https://github.com/fraunhoferhhi/vvenc               |
| x264       | 0.165   | GPL 2.0 or later                                                  | https://code.videolan.org/videolan/x264              |
| x265       | 4.2     | GPL 2.0 or later                                                  | https://bitbucket.org/multicoreware/x265_git         |
| zimg       | 3.0.6   | WTFPL                                                             | https://github.com/sekrit-twc/zimg                   |
| zlib       | 1.3.2   | zlib License                                                      | https://zlib.net                                     |
| ZVBI       | 0.2.35  | LGPL 2.0 or later, with parts under GPL 2.0 or later and BSD      | https://github.com/zapping-vbi/zvbi                  |

### Only in the Intel `ffmpeg` and `ffprobe`

| Library       | Version | License                                | Upstream                                      |
| ------------- | ------- | -------------------------------------- | --------------------------------------------- |
| bzip2         | 1.0.8   | bzip2 license (BSD style)              | https://sourceware.org/bzip2                  |
| Expat         | 2.10.0  | MIT                                    | https://github.com/libexpat/libexpat          |
| FLAC          | 1.5.0   | BSD 3-Clause                           | https://xiph.org/flac                         |
| GSM           | 1.0.24  | GSM license (permissive)               | https://www.quut.com/gsm/                     |
| libiconv      | 1.19    | LGPL 2.1 or later                      | https://www.gnu.org/software/libiconv         |
| libmodplug    | 0.8.8.5 | Public domain                          | https://github.com/Konstanty/libmodplug       |
| libmysofa     | 1.2.1   | BSD 3-Clause                           | https://github.com/hoene/libmysofa            |
| libogg        | 1.3.6   | BSD 3-Clause                           | https://xiph.org/ogg                          |
| OpenAL Soft   | 1.25.2  | LGPL 2.0 or later                      | https://github.com/kcat/openal-soft           |
| opencore-amr  | 0.1.5   | Apache 2.0 (`licenses/Apache-2.0.txt`) | https://sourceforge.net/projects/opencore-amr |
| ORC           | 0.4.44  | BSD 2-Clause                           | https://gitlab.freedesktop.org/gstreamer/orc  |
| Rubber Band   | 4.0.0   | GPL 2.0 or later                       | https://breakfastquay.com/rubberband          |
| shine         | 3.1.1   | LGPL 2.0                               | https://github.com/toots/shine                |
| SoX Resampler | 0.1.3   | LGPL 2.1 or later                      | https://sourceforge.net/projects/soxr         |
| Speex         | 1.2.1   | BSD 3-Clause                           | https://speex.org                             |
| TwoLAME       | 0.4.0   | LGPL 2.1 or later                      | https://www.twolame.org                       |
| OSSP uuid     | 1.6.2   | MIT style                              | http://www.ossp.org/pkg/lib/uuid              |
| vo-amrwbenc   | 0.1.3   | Apache 2.0 (`licenses/Apache-2.0.txt`) | https://sourceforge.net/projects/opencore-amr |
| xavs          | r55     | GPL 2.0 or later                       | https://xavs.sourceforge.net                  |
| Xvid          | 1.3.7   | GPL 2.0 or later                       | https://www.xvid.com                          |
| ZeroMQ        | 4.3.5   | Mozilla Public License 2.0             | https://github.com/zeromq/libzmq              |

The build page of the Intel build also lists FAAC, FAAD2 and VisualOn AAC,
which its configuration does not enable. `--enable-avisynth` only loads an
AviSynth+ that the user installed, at run time, none is distributed.

### Inside `realesrgan-ncnn-vulkan`

| Library                               | License                                    | Upstream                                       |
| ------------------------------------- | ------------------------------------------ | ---------------------------------------------- |
| ncnn                                  | BSD 3-Clause (`licenses/ncnn.txt`)         | https://github.com/Tencent/ncnn                |
| libwebp                               | BSD 3-Clause (`licenses/libwebp.txt`)      | https://chromium.googlesource.com/webm/libwebp |
| MoltenVK, SPIRV-Cross and SPIRV-Tools | Apache 2.0 (`licenses/Apache-2.0.txt`)     | https://github.com/KhronosGroup/MoltenVK       |
| glslang                               | BSD 3-Clause and other permissive licenses | https://github.com/KhronosGroup/glslang        |

### Inside the BestSource wheel

| Library    | License                    | Upstream                                 |
| ---------- | -------------------------- | ---------------------------------------- |
| dav1d      | BSD 2-Clause               | https://code.videolan.org/videolan/dav1d |
| libjxl     | BSD 3-Clause               | https://github.com/libjxl/libjxl         |
| Brotli     | MIT                        | https://github.com/google/brotli         |
| Little CMS | MIT                        | https://github.com/mm2/Little-CMS        |
| Highway    | Apache 2.0 or BSD 3-Clause | https://github.com/google/highway        |
| xxHash     | BSD 2-Clause               | https://github.com/Cyan4973/xxHash       |
| Opus       | BSD 3-Clause               | https://opus-codec.org                   |

### Inside the standalone Python

CPython links a number of libraries statically, for example OpenSSL, SQLite,
libffi, XZ Utils, zlib, bzip2, mpdecimal, Tcl and Tk. The python-build-standalone
project documents them at
https://gregoryszorc.com/docs/python-build-standalone/main/running.html#licensing,
and its full (not `install_only`) archives of the same release contain their
license texts.

VapourSynth also contains the zimg library (WTFPL) and the Terminus font (SIL
Open Font License 1.1), see the VapourSynth source archive.

## Corresponding source

For the components under the GPL or the LGPL, the release workflow attaches
these files to every GitHub release of Open Video Enhancer, next to the
downloads:

| File                                                     | Contents                                                                |
| -------------------------------------------------------- | ----------------------------------------------------------------------- |
| `ffmpeg-fd77d0227048e6da85c8879be93917460d19d8b4.tar.gz` | FFmpeg source of `ffmpeg` and `ffprobe` on Apple silicon Macs and Linux |
| `ffmpeg-n9.1.tar.gz`                                     | FFmpeg source of `ffmpeg` and `ffprobe` on Intel Macs and Windows       |
| `ffmpeg-28fda48e0bf6d9b47d450250f769a58998f0491f.tar.gz` | FFmpeg source of the libraries inside BestSource                        |
| `vapoursynth-82.tar.gz`                                  | VapourSynth source                                                      |
| `vapoursynth_mvtools-29.tar.gz`                          | MVTools source                                                          |
| `vapoursynth_bestsource-23.tar.gz`                       | BestSource source                                                       |
| `fftw-3.3.11.tar.gz`                                     | FFTW source                                                             |
| `ffmpeg-build-versions-macos-arm64.txt`                  | Configuration and library versions of the Apple silicon FFmpeg build    |
| `ffmpeg-build-versions-macos-x86_64.txt`                 | Configuration and library versions of the Intel FFmpeg build            |
| `ffmpeg-build-versions-linux.txt`                        | Configuration and library versions of the Linux FFmpeg build            |
| `THIRD_PARTY_NOTICES.md`                                 | This file                                                               |

The sources of the libraries that are statically linked into the FFmpeg build
are not attached. They are available from the upstream projects linked above,
at the versions listed. The scripts that build them are published by Martin
Riedl at https://git.martin-riedl.de/ffmpeg/build-script, and for the Windows
build by Gyan Doshi at https://www.gyan.dev/ffmpeg/builds/. The Intel macOS
build is described by Helmut K. C. Tessarek at https://evermeet.cx/ffmpeg/. Open Video Enhancer
does not modify any of the bundled components.

The exact download addresses and SHA-256 checksums of every bundled file are
listed in `tool/fetch_tools.sh` in the repository.

## License texts

| File                                   | Source                                                                                                                           |
| -------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------- |
| `licenses/GPL-3.0.txt`                 | https://www.gnu.org/licenses/gpl-3.0.txt                                                                                         |
| `licenses/GPL-2.0.txt`                 | https://www.gnu.org/licenses/old-licenses/gpl-2.0.txt                                                                            |
| `licenses/LGPL-2.1.txt`                | `COPYING.LGPLv2.1` of FFmpeg commit `fd77d0227048e6da85c8879be93917460d19d8b4`, identical to `COPYING.LESSER` of VapourSynth R82 |
| `licenses/Apache-2.0.txt`              | https://www.apache.org/licenses/LICENSE-2.0.txt                                                                                  |
| `licenses/FFmpeg.md`                   | `LICENSE.md` of FFmpeg commit `fd77d0227048e6da85c8879be93917460d19d8b4`                                                         |
| `licenses/Real-ESRGAN-ncnn-vulkan.txt` | `LICENSE` of xinntao/Real-ESRGAN-ncnn-vulkan commit `37026f49824c5cf84062e7c6a5dd71445dcf610f`                                   |
| `licenses/Real-ESRGAN.txt`             | `LICENSE` of xinntao/Real-ESRGAN tag `v0.2.5.0`                                                                                  |
| `licenses/ncnn.txt`                    | `LICENSE.txt` of Tencent/ncnn commit `6125c9f47cd14b589de0521350668cf9d3d37e3c`, the revision used by Real-ESRGAN-ncnn-vulkan    |
| `licenses/libwebp.txt`                 | `COPYING` of webmproject/libwebp commit `8ea81561d2fdd382da60f57958741a7c23a18eb6`, the revision used by Real-ESRGAN-ncnn-vulkan |
| `licenses/Python.txt`                  | `LICENSE` of python/cpython tag `v3.13.18`, identical to the copy inside the bundled Python                                      |
| `licenses/BestSource.txt`              | `LICENSE` of vapoursynth/bestsource tag `R23`, identical to the copy inside the wheel                                            |

The wheels also keep their own license files under
`.../site-packages/*.dist-info/licenses/`.
