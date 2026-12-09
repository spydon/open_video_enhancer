import 'package:open_video_enhancer/src/engine/enhance_settings.dart';
import 'package:test/test.dart';

void main() {
  group('EnhanceSettings', () {
    test('survives a round trip through JSON', () {
      for (final medium in Medium.values) {
        for (final strength in Strength.values) {
          final settings = EnhanceSettings.preset(medium, strength);
          expect(EnhanceSettings.fromJson(settings.toJson()), settings);
        }
      }
    });

    test('keeps the stabilization settings through JSON', () {
      const settings = EnhanceSettings(
        stabilize: 35,
        stabilizeEdges: StabilizeEdges.black,
      );
      expect(settings.toJson()['stabilizeEdges'], 'black');
      expect(EnhanceSettings.fromJson(settings.toJson()), settings);
      expect(
        EnhanceSettings.fromJson({'stabilizeEdges': 'sideways'}),
        const EnhanceSettings(),
      );
    });

    test('falls back to defaults for missing and unknown values', () {
      final settings = EnhanceSettings.fromJson({
        'denoise': 42,
        'codec': 'betamax',
      });
      expect(settings, const EnhanceSettings(denoise: 42));
    });

    test('compares by value', () {
      const settings = EnhanceSettings(grain: 10);
      expect(settings.copyWith(), settings);
      expect(settings.copyWith(grain: 11), isNot(settings));
      expect(settings.copyWith().hashCode, settings.hashCode);
      expect(
        settings.copyWith(stabilizeEdges: StabilizeEdges.fill),
        isNot(settings),
      );
    });

    test('stronger presets denoise more and keep less texture', () {
      for (final medium in Medium.values) {
        final [gentle, balanced, strong] = [
          for (final strength in Strength.values)
            EnhanceSettings.preset(medium, strength),
        ];
        expect(gentle.denoise, lessThan(balanced.denoise));
        expect(balanced.denoise, lessThan(strong.denoise));
        expect(gentle.keepTexture, greaterThan(strong.keepTexture));
        expect(gentle.stabilize, greaterThan(0));
        expect(gentle.stabilize, lessThan(balanced.stabilize));
        expect(balanced.stabilize, lessThan(strong.stabilize));
        expect(strong.stabilizeEdges, StabilizeEdges.zoom);
      }
    });
  });
}
