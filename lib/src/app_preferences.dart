import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// The few choices that are remembered between launches.
class AppPreferences {
  AppPreferences(this._file);

  /// The preferences in the application support directory of the user.
  factory AppPreferences.standard() {
    final home = Platform.environment['HOME'] ?? Directory.systemTemp.path;
    return AppPreferences(
      File(
        p.join(
          home,
          'Library',
          'Application Support',
          'Open Video Enhancer',
          'preferences.json',
        ),
      ),
    );
  }

  static const _ffmpegDirectoryKey = 'ffmpegDirectory';

  final File _file;

  /// The directory the user picked as the location of ffmpeg.
  String? get ffmpegDirectory => _read()[_ffmpegDirectoryKey] as String?;

  set ffmpegDirectory(String? directory) {
    _file.parent.createSync(recursive: true);
    _file.writeAsStringSync(
      jsonEncode({..._read(), _ffmpegDirectoryKey: directory}),
    );
  }

  Map<String, Object?> _read() {
    if (!_file.existsSync()) {
      return const {};
    }
    try {
      return jsonDecode(_file.readAsStringSync()) as Map<String, Object?>;
    } on FormatException {
      return const {};
    }
  }
}
