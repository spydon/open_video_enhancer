import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// The few choices that are remembered between launches.
class AppPreferences {
  AppPreferences(this._file);

  /// The preferences in the settings directory of the user.
  factory AppPreferences.standard() =>
      AppPreferences(File(p.join(directoryFor(), 'preferences.json')));

  /// The directory the preferences are kept in on [operatingSystem]: the
  /// application support directory on macOS, the roaming application data
  /// on Windows and the XDG configuration directory elsewhere.
  static String directoryFor({
    String? operatingSystem,
    Map<String, String>? environment,
  }) {
    final variables = environment ?? Platform.environment;
    final fallback = Directory.systemTemp.path;
    String home() => variables['HOME'] ?? fallback;
    return switch (operatingSystem ?? Platform.operatingSystem) {
      'macos' => p.join(
        home(),
        'Library',
        'Application Support',
        'Open Video Enhancer',
      ),
      'windows' => p.windows.join(
        variables['APPDATA'] ?? fallback,
        'Open Video Enhancer',
      ),
      _ => p.join(switch (variables['XDG_CONFIG_HOME']) {
        final String config when config.isNotEmpty => config,
        _ => p.join(home(), '.config'),
      }, 'open-video-enhancer'),
    };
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
