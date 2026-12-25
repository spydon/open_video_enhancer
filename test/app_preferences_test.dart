import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_video_enhancer/src/app_preferences.dart';
import 'package:open_video_enhancer/src/engine/enhance_settings.dart';
import 'package:path/path.dart' as p;

void main() {
  group('AppPreferences.directoryFor', () {
    test('uses the application support directory on macOS', () {
      expect(
        AppPreferences.directoryFor(
          operatingSystem: 'macos',
          environment: const {'HOME': '/Users/someone'},
        ),
        '/Users/someone/Library/Application Support/Open Video Enhancer',
      );
    });

    test('uses the roaming application data on Windows', () {
      expect(
        AppPreferences.directoryFor(
          operatingSystem: 'windows',
          environment: const {'APPDATA': r'C:\Users\someone\AppData\Roaming'},
        ),
        r'C:\Users\someone\AppData\Roaming\Open Video Enhancer',
      );
    });

    test('follows XDG_CONFIG_HOME on Linux', () {
      expect(
        AppPreferences.directoryFor(
          operatingSystem: 'linux',
          environment: const {
            'HOME': '/home/someone',
            'XDG_CONFIG_HOME': '/home/someone/settings',
          },
        ),
        '/home/someone/settings/open-video-enhancer',
      );
      expect(
        AppPreferences.directoryFor(
          operatingSystem: 'linux',
          environment: const {'HOME': '/home/someone', 'XDG_CONFIG_HOME': ''},
        ),
        '/home/someone/.config/open-video-enhancer',
      );
    });
  });

  group('AppPreferences.presets', () {
    late Directory directory;
    late File file;

    setUp(() {
      directory = Directory.systemTemp.createTempSync('preferences_test');
      file = File(p.join(directory.path, 'preferences.json'));
    });

    tearDown(() => directory.deleteSync(recursive: true));

    test('are empty until something is saved', () {
      expect(AppPreferences(file).presets, isEmpty);
    });

    test('keep the saved presets next to the other preferences', () {
      final presets = [
        const SavedPreset('Bright tapes', EnhanceSettings(brightness: 10)),
        const SavedPreset('Soft film', EnhanceSettings(denoise: 70)),
      ];
      AppPreferences(file)
        ..ffmpegDirectory = '/opt/ffmpeg'
        ..presets = presets;

      final reloaded = AppPreferences(file);
      expect(reloaded.presets, presets);
      expect(reloaded.ffmpegDirectory, '/opt/ffmpeg');
    });

    test('skip presets that can not be read', () {
      file.writeAsStringSync(
        '{"presets": [{"name": 3}, "text", '
        '{"name": "Kept", "settings": {"grain": 5}}]}',
      );
      expect(AppPreferences(file).presets, const [
        SavedPreset('Kept', EnhanceSettings(grain: 5)),
      ]);
    });
  });

  test('a damaged file counts as no preferences', () {
    final directory = Directory.systemTemp.createTempSync('preferences');
    addTearDown(() => directory.deleteSync(recursive: true));
    final file = File(p.join(directory.path, 'preferences.json'));
    final preferences = AppPreferences(file);
    for (final bytes in [
      '[]'.codeUnits,
      '{"language":3,"ffmpegDirectory":[],"presets":4}'.codeUnits,
      '{"presets":[{"name":"a","settings":3},5]}'.codeUnits,
      const [0xff, 0xfe, 0x00],
    ]) {
      file.writeAsBytesSync(bytes);
      expect(preferences.language, isNull);
      expect(preferences.ffmpegDirectory, isNull);
      expect(preferences.presets, isEmpty);
    }
    preferences.language = 'sv';
    expect(preferences.language, 'sv');
    expect(directory.listSync(), hasLength(1));
  });
}
