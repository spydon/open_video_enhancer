# Open Video Enhancer

A macOS application that cleans up old home movies (8 mm film, VHS and DV
transfers) without removing the look of the medium they were recorded on.

Open or drop a movie, pick what it was recorded on and how strongly to enhance
it, adjust any setting while comparing the original and the enhanced picture
with a draggable divider, then export the enhanced movie. The original file is
never changed.

## Requirements

- macOS with [ffmpeg](https://ffmpeg.org), which does all picture and sound
  processing: `brew install ffmpeg`
- Flutter 3.50 or later and Xcode to build the application

## Running

```sh
flutter run -d macos
```

The same engine is available from the terminal:

```sh
dart run bin/enhance.dart --medium vhs --strength balanced "tape.mov"
dart run bin/enhance.dart --medium film --set trimBottom=5.5 --set grain=10 "reel.mp4"
dart run bin/enhance.dart --medium dv --start 60 --end 90 --compare "clip.mov"
```

`--compare` writes the original and the enhanced picture side by side,
`--print-command` shows the ffmpeg command without running it.

## What it does

Each movie is measured first: black borders around the picture, interlacing and
repeated frames (a 25 frames per second tape stored at 30 frames per second,
for example). The settings are then applied in this order:

| Step      | Settings                               | ffmpeg filters                                |
| --------- | -------------------------------------- | --------------------------------------------- |
| Cadence   | Deinterlace, original cadence          | `bwdif`, `decimate`                           |
| Frame     | Black borders, trim edges              | `cropdetect`, `crop`                          |
| Cleanup   | Compression blocks, stabilize, flicker | `deblock`, `deshake`, `deflicker`             |
| Cleanup   | Dust and scratches                     | `tmedian`, `maskedthreshold`                  |
| Color     | Automatic white balance                | `grayworld`                                   |
| Cleanup   | Noise, noise method, color noise       | `atadenoise`, `hqdn3d`, `nlmeans`, `chromanr` |
| Character | Keep texture                           | `blend` with the picture before denoising     |
| Color     | Levels, warmth, brightness, contrast   | `normalize`, `colortemperature`, `eq`         |
| Detail    | Clarity, height, sharpen               | `unsharp`, `scale` (Lanczos), `cas`           |
| Character | Add grain                              | `noise`, `gblur`, `blend`                     |
| Sound     | Hum, hiss, loudness                    | `highpass`, `afftdn`, `loudnorm`              |

Keeping the character of the medium is the point of the "Character" settings:
"Keep texture" mixes some of the original grain or tape noise back in, "Add
grain" lays fine grain over the scaled picture so that it does not look
plastic, and "Original cadence" restores the frame rate the camera recorded at
instead of inventing new frames.

## Presets

Every medium has a gentle, a balanced and a strong preset. They are starting
points, every value can be changed afterwards.

| Medium    | What the presets focus on                                               |
| --------- | ----------------------------------------------------------------------- |
| 8 mm film | Grain and flicker, color casts, keeps the scanned resolution            |
| VHS       | Color noise, head switching noise at the bottom edge, tape hiss and hum |
| DV        | Compression blocks and light noise, scaled to 1080 lines                |

A film scan often shows the frame line at the top or bottom. It differs per
scan, so trim it with the "Frame" settings.

## Tests

```sh
flutter test                       # everything, needs ffmpeg
flutter test --exclude-tags ffmpeg # without the tests that run ffmpeg
```

## Open source building blocks

- [ffmpeg](https://ffmpeg.org) for analysis, filtering and encoding
- [file_selector](https://pub.dev/packages/file_selector),
  [desktop_drop](https://pub.dev/packages/desktop_drop) and
  [video_player](https://pub.dev/packages/video_player) for the interface

Considered and not used yet: [Real-ESRGAN](https://github.com/xinntao/Real-ESRGAN)
for learned upscaling, and [VapourSynth](https://www.vapoursynth.com) with
QTGMC and other restoration plugins, which would need a larger installation
than a single ffmpeg.
