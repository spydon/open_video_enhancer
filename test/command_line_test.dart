import 'package:flutter_test/flutter_test.dart';
import 'package:open_video_enhancer/src/command_line.dart';
import 'package:open_video_enhancer/src/engine/enhance_settings.dart';
import 'package:path/path.dart' as p;

void main() {
  group('defaultOutputPath', () {
    test('adds _enhanced before the extension of the movie', () {
      expect(
        defaultOutputPath(p.join('movies', 'tape.mov'), codec: .h264),
        p.join('movies', 'tape_enhanced.mov'),
      );
    });

    test('uses the extension of the codec when the container can not '
        'hold it', () {
      expect(defaultOutputPath('tape.mpg', codec: .h264), 'tape_enhanced.mp4');
      expect(
        defaultOutputPath('tape.mp4', codec: .proRes),
        'tape_enhanced.mov',
      );
      expect(defaultOutputPath('tape', codec: .hevc), 'tape_enhanced.mp4');
    });

    test('writes a comparison as MP4', () {
      expect(defaultOutputPath('tape.mkv', codec: null), 'tape_enhanced.mp4');
    });
  });

  group('settingsFromJson', () {
    test('reads settings and leaves out ones at their default', () {
      final settings = settingsFromJson('{"denoise": 42}');
      expect(settings.denoise, 42);
      expect(
        settings.copyWith(denoise: const EnhanceSettings().denoise),
        const EnhanceSettings(),
      );
    });

    test('reads a saved preset', () {
      const preset = SavedPreset('Mine', EnhanceSettings(denoise: 7));
      expect(
        settingsFromJson('{"name": "Mine", "settings": {"denoise": 7}}'),
        preset.settings,
      );
    });

    test('rejects what is not an object of settings', () {
      expect(() => settingsFromJson('[1]'), throwsFormatException);
      expect(() => settingsFromJson('{'), throwsFormatException);
      expect(
        () => settingsFromJson('{"denoise": "a lot"}'),
        throwsFormatException,
      );
    });
  });

  group('template', () {
    EnhanceSettings? find(String name, {List<SavedPreset> saved = const []}) =>
        template(
          name,
          strength: .balanced,
          motionCompensation: false,
          saved: saved,
        );

    test('finds a built-in template by its name or its label', () {
      final vhs = EnhanceSettings.preset(
        .vhs,
        .balanced,
        motionCompensation: false,
      );
      expect(find('vhs'), vhs);
      expect(find('VHS'), vhs);
      expect(find('8 mm film'), find('film'));
    });

    test('finds a saved preset by its name', () {
      const saved = SavedPreset('My Tapes', EnhanceSettings(denoise: 3));
      expect(find('my tapes', saved: [saved]), saved.settings);
    });

    test('is null for an unknown name', () {
      expect(find('nope'), isNull);
    });
  });
}
