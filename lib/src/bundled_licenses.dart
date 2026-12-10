import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_tools.dart';
import 'package:path/path.dart' as p;

/// The license texts and notices of the tools that are bundled with the
/// application, so that the license page lists them next to the Flutter
/// packages.
abstract final class BundledLicenses {
  /// The directory with the license texts that are bundled with
  /// [executable]: `Contents/Resources/licenses` of the macOS application
  /// bundle, `resources/licenses` next to the executable on Linux and
  /// Windows. Null outside a macOS application bundle.
  static String? directory(String executable, {String? operatingSystem}) {
    final system = operatingSystem ?? Platform.operatingSystem;
    final helpers = FfmpegTools.bundledDirectory(
      executable,
      operatingSystem: system,
    );
    if (helpers == null) {
      return null;
    }
    final path = system == 'windows' ? p.windows : p.posix;
    final resources = path.basename(helpers) == 'helpers'
        ? 'resources'
        : 'Resources';
    return path.normalize(path.join(helpers, '..', resources, 'licenses'));
  }

  /// Registers the license texts in the [directory] the application was
  /// started from, which is skipped when it does not exist.
  static void register({String? directory}) {
    final licenses =
        directory ?? BundledLicenses.directory(Platform.resolvedExecutable);
    if (licenses != null) {
      LicenseRegistry.addLicense(() => read(licenses));
    }
  }

  /// One entry for every file in [directory], sorted by name, nothing when
  /// it does not exist.
  static Stream<LicenseEntry> read(String directory) async* {
    final folder = Directory(directory);
    if (!folder.existsSync()) {
      return;
    }
    final files = folder.listSync().whereType<File>().toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    for (final file in files) {
      final text = await file.readAsString();
      final package = packageName(p.basename(file.path));
      yield p.extension(file.path) == '.md'
          ? _LineLicenseEntry([package], text)
          : LicenseEntryWithLineBreaks([package], text);
    }
  }

  /// The name the license page shows for the license file [fileName].
  static String packageName(String fileName) {
    final name = p.basenameWithoutExtension(fileName);
    return switch (name) {
      'THIRD_PARTY_NOTICES' => 'Bundled tools',
      'ffmpeg-build-versions' => 'FFmpeg build versions',
      'ffmpeg-build-versions-arm64' => 'FFmpeg build versions (Apple silicon)',
      'ffmpeg-build-versions-x86_64' => 'FFmpeg build versions (Intel)',
      _ => name,
    };
  }
}

/// A license entry that keeps every line of the text, for notices written
/// in Markdown, whose tables and lists would run together otherwise.
class _LineLicenseEntry extends LicenseEntry {
  _LineLicenseEntry(this.packages, this.text);

  @override
  final List<String> packages;

  final String text;

  @override
  Iterable<LicenseParagraph> get paragraphs => text
      .split('\n')
      .map((line) => line.trimRight())
      .where((line) => line.isNotEmpty)
      .map((line) => LicenseParagraph(line, 0));
}
