import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/update_tools.dart';

void main() {
  group('Manifest', () {
    final script = File('tool/fetch_tools.sh').readAsStringSync();

    test('writes tool/fetch_tools.sh back unchanged', () {
      expect(Manifest(script).toString(), script);
    });

    test('reads every line of the manifest', () {
      final manifest = Manifest(script);
      expect(
        manifest.single('ffmpeg', platform: 'linux').url,
        contains('martin-riedl'),
      );
      expect(manifest.named('wheel'), hasLength(12));
      for (final entry in manifest.entries) {
        expect(entry.sha256, matches(RegExp(r'^[0-9a-f]{64}$')));
      }
    });

    test('changes a line and keeps its layout', () {
      final entry = ManifestEntry(
        'linux  tool  python  a.tar.gz  ${'0' * 64}  PSF  https://x/a.tar.gz',
      );
      entry.update(sha256: '1' * 64, url: 'https://x/b.tar.gz');
      expect(
        entry.line,
        'linux  tool  python  a.tar.gz  ${'1' * 64}  PSF  https://x/b.tar.gz',
      );
    });
  });

  test('replaceToken leaves longer numbers and names alone', () {
    expect(
      replaceToken('FFmpeg 9.1, n9.1.tar.gz, 9.10, 19.1', '9.1', '9.2'),
      'FFmpeg 9.2, n9.2.tar.gz, 9.10, 19.1',
    );
    expect(
      replaceToken('tree/v29, v290, xv29', 'v29', 'v30'),
      'tree/v30, v290, xv29',
    );
    expect(replaceToken('R82 and R821', 'R82', 'R83'), 'R83 and R821');
    expect(
      replaceToken('download/20261208/a%2B20261208-x', '20261208', '20261210'),
      'download/20261210/a%2B20261210-x',
    );
  });

  test('wheelPlatform names the platform of a wheel', () {
    expect(
      wheelPlatform('vapoursynth-82-cp312-abi3-macosx_13_0_arm64.whl'),
      'cp312-abi3-macosx-arm64',
    );
    expect(
      wheelPlatform('vapoursynth_mvtools-29-py3-none-macosx_15_0_x86_64.whl'),
      'py3-none-macosx-x86_64',
    );
    expect(
      wheelPlatform(
        'vapoursynth-82-cp312-abi3-manylinux_2_27_x86_64.manylinux_2_28_x86_64.whl',
      ),
      'cp312-abi3-manylinux-x86_64',
    );
    expect(
      wheelPlatform('vapoursynth-82-cp312-abi3-win_amd64.whl'),
      'cp312-abi3-win_amd64',
    );
    expect(
      wheelPlatform('vapoursynth-82-cp315-cp315t-macosx_13_0_arm64.whl'),
      'cp315-cp315t-macosx-arm64',
    );
    expect(
      wheelPlatform('vapoursynth-82-cp312-abi3-musllinux_1_2_x86_64.whl'),
      isNull,
    );
    expect(wheelPlatform('vapoursynth-82.tar.gz'), isNull);
  });

  test('evermeetBuildVersions writes the layout of the stored file', () {
    final stored = File('tool/ffmpeg-build-versions-macos-x86_64.txt')
        .readAsStringSync();
    final lines = stored.split('\n');
    final blank = lines.indexOf('');
    List<Map<String, Object?>> libraries(Iterable<String> lines, int width) => [
      for (final line in lines)
        if (line.isNotEmpty)
          {
            'name': line.substring(0, width).trimRight(),
            'version': line.substring(width),
          },
    ];
    final info = {
      'version': RegExp(r'^ffmpeg version ([\d.]+)-').firstMatch(lines[0])![1],
      'libraries': {
        'internal': libraries(lines.sublist(4, blank), 15),
        'external': libraries(lines.sublist(blank + 3), 20),
      },
    };
    expect(
      evermeetBuildVersions(
        info: info,
        version:
            'ffmpeg version 9.1-tessus https://evermeet.cx/ffmpeg/\n${lines[2]}\n${lines[3]}\nlibavutil  61. 19.100 / 61. 19.100\n',
        ffmpegUrl: 'https://evermeet.cx/ffmpeg/ffmpeg-9.1.zip',
        ffprobeUrl: 'https://evermeet.cx/ffmpeg/ffprobe-9.1.zip',
      ),
      stored,
    );
  });
}
