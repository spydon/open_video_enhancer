import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_video_enhancer/src/bundled_licenses.dart';
import 'package:path/path.dart' as p;

void main() {
  group('directory', () {
    test('is Contents/Resources/licenses of the macOS application bundle', () {
      expect(
        BundledLicenses.directory(
          '/Applications/Open Video Enhancer.app/Contents/MacOS/Open Video Enhancer',
          operatingSystem: 'macos',
        ),
        '/Applications/Open Video Enhancer.app/Contents/Resources/licenses',
      );
    });

    test('is missing outside a macOS application bundle', () {
      expect(
        BundledLicenses.directory(
          '/Users/me/open_video_enhancer/build/open_video_enhancer',
          operatingSystem: 'macos',
        ),
        isNull,
      );
    });

    test('is resources/licenses next to the executable on Windows', () {
      expect(
        BundledLicenses.directory(
          r'C:\Program Files\WindowsApps\OpenVideoEnhancer\open_video_enhancer.exe',
          operatingSystem: 'windows',
        ),
        r'C:\Program Files\WindowsApps\OpenVideoEnhancer\resources\licenses',
      );
    });

    test('is resources/licenses next to the executable on Linux', () {
      expect(
        BundledLicenses.directory(
          '/opt/open-video-enhancer/open_video_enhancer',
          operatingSystem: 'linux',
        ),
        '/opt/open-video-enhancer/resources/licenses',
      );
    });
  });

  group('read', () {
    late Directory directory;

    setUp(() {
      directory = Directory.systemTemp.createTempSync('licenses');
      addTearDown(() => directory.deleteSync(recursive: true));
    });

    test('gives one entry for every file, sorted by name', () async {
      File(p.join(directory.path, 'Python.txt')).writeAsStringSync('PSF');
      File(p.join(directory.path, 'GPL-3.0.txt')).writeAsStringSync('GPL');
      File(p.join(directory.path, 'THIRD_PARTY_NOTICES.md'))
          .writeAsStringSync('# Notices');

      final entries = await BundledLicenses.read(directory.path).toList();

      expect(entries.map((entry) => entry.packages.single), [
        'GPL-3.0',
        'Python',
        'Bundled tools',
      ]);
      expect(entries.first.paragraphs.single.text, 'GPL');
    });

    test('names the FFmpeg build versions of each Mac processor', () {
      expect(
        BundledLicenses.packageName('ffmpeg-build-versions.txt'),
        'FFmpeg build versions',
      );
      expect(
        BundledLicenses.packageName('ffmpeg-build-versions-arm64.txt'),
        'FFmpeg build versions (Apple silicon)',
      );
      expect(
        BundledLicenses.packageName('ffmpeg-build-versions-x86_64.txt'),
        'FFmpeg build versions (Intel)',
      );
    });

    test('wraps the lines of plain license texts into paragraphs', () async {
      File(p.join(directory.path, 'MIT.txt')).writeAsStringSync(
        'Permission is hereby\ngranted.\n\nThe above notice.',
      );

      final entry = await BundledLicenses.read(directory.path).single;

      expect(entry.paragraphs.map((paragraph) => paragraph.text), [
        'Permission is hereby granted.',
        'The above notice.',
      ]);
    });

    test('keeps every line of Markdown notices', () async {
      File(p.join(directory.path, 'THIRD_PARTY_NOTICES.md'))
          .writeAsStringSync('# Notices\n\n| A | B |\n| C | D |\n');

      final entry = await BundledLicenses.read(directory.path).single;

      expect(entry.paragraphs.map((paragraph) => paragraph.text), [
        '# Notices',
        '| A | B |',
        '| C | D |',
      ]);
    });

    test('gives nothing when the directory does not exist', () async {
      expect(
        await BundledLicenses.read(p.join(directory.path, 'missing')).toList(),
        isEmpty,
      );
    });
  });

  test('registers the license texts with the license registry', () async {
    final directory = Directory.systemTemp.createTempSync('licenses');
    addTearDown(() => directory.deleteSync(recursive: true));
    File(p.join(directory.path, 'ncnn.txt')).writeAsStringSync('BSD');

    BundledLicenses.register(directory: directory.path);

    final packages = await LicenseRegistry.licenses
        .expand((entry) => entry.packages)
        .toList();
    expect(packages, contains('ncnn'));
  });
}
