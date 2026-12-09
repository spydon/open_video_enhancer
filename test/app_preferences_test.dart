import 'package:flutter_test/flutter_test.dart';
import 'package:open_video_enhancer/src/app_preferences.dart';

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
}
