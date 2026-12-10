import 'package:open_video_enhancer/src/engine/enhance_settings.dart';
import 'package:test/test.dart';

void main() {
  group('EnhanceSettings', () {
    test('survives a round trip through JSON', () {
      for (final medium in Medium.values) {
        for (final strength in Strength.values) {
          for (final motionCompensation in [false, true]) {
            final settings = EnhanceSettings.preset(
              medium,
              strength,
              motionCompensation: motionCompensation,
            );
            expect(EnhanceSettings.fromJson(settings.toJson()), settings);
          }
        }
      }
    });

    test('keeps the motion compensated noise method through JSON', () {
      const settings = EnhanceSettings(
        denoise: 55,
        denoiseQuality: DenoiseQuality.motion,
      );
      expect(settings.toJson(), containsPair('denoiseQuality', 'motion'));
      expect(EnhanceSettings.fromJson(settings.toJson()), settings);
      expect(settings, isNot(settings.copyWith(denoiseQuality: .best)));
    });

    test('keeps learned upscaling through JSON and off in presets', () {
      const settings = EnhanceSettings(
        outputHeight: OutputHeight.h1080,
        learnedUpscale: 50,
      );
      expect(settings.toJson(), containsPair('learnedUpscale', 50));
      expect(EnhanceSettings.fromJson(settings.toJson()), settings);
      expect(settings, isNot(settings.copyWith(learnedUpscale: 0)));
      expect(
        settings.hashCode,
        isNot(settings.copyWith(learnedUpscale: 0).hashCode),
      );
      expect(settings.copyWith(), settings);
      expect(EnhanceSettings.fromJson(const {}).learnedUpscale, 0);
      for (final medium in Medium.values) {
        for (final strength in Strength.values) {
          for (final motionCompensation in [false, true]) {
            expect(
              EnhanceSettings.preset(
                medium,
                strength,
                motionCompensation: motionCompensation,
              ).learnedUpscale,
              0,
            );
          }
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

    test('keeps the sound settings through JSON', () {
      const settings = EnhanceSettings(
        removeRumble: true,
        mainsHum: MainsHum.hz60,
        hissReduction: 45,
        removeLineWhistle: true,
        quietPauses: true,
        loudness: Loudness.evenOut,
      );
      expect(settings.toJson(), containsPair('mainsHum', 'hz60'));
      expect(settings.toJson(), containsPair('loudness', 'evenOut'));
      expect(settings.toJson(), containsPair('hissReduction', 45));
      expect(EnhanceSettings.fromJson(settings.toJson()), settings);
      expect(
        EnhanceSettings.fromJson({'mainsHum': 'hz55', 'loudness': 'loud'}),
        const EnhanceSettings(),
      );
    });

    test('tells sound settings apart', () {
      const settings = EnhanceSettings();
      for (final changed in [
        settings.copyWith(removeRumble: true),
        settings.copyWith(mainsHum: MainsHum.automatic),
        settings.copyWith(hissReduction: 1),
        settings.copyWith(removeLineWhistle: true),
        settings.copyWith(quietPauses: true),
        settings.copyWith(loudness: Loudness.match),
      ]) {
        expect(changed, isNot(settings));
        expect(changed.hashCode, isNot(settings.hashCode));
        expect(changed.copyWith(), changed);
      }
    });

    test('presets clean the sound more as they get stronger', () {
      for (final (medium, hiss, whistle) in [
        (Medium.film, [20, 40, 60], false),
        (Medium.vhs, [25, 60, 80], true),
        (Medium.dv, [15, 35, 60], false),
      ]) {
        final presets = [
          for (final strength in Strength.values)
            EnhanceSettings.preset(medium, strength),
        ];
        expect([for (final preset in presets) preset.hissReduction], hiss);
        for (final preset in presets) {
          expect(preset.removeRumble, isTrue);
          expect(preset.mainsHum, MainsHum.automatic);
          expect(preset.removeLineWhistle, whistle);
          expect(preset.loudness, Loudness.match);
        }
        expect(
          [for (final preset in presets) preset.quietPauses],
          [false, false, medium != Medium.film],
        );
      }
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
      for (final (medium, motionCompensation) in [
        for (final medium in Medium.values)
          for (final motionCompensation in [false, true])
            (medium, motionCompensation),
      ]) {
        final [gentle, balanced, strong] = [
          for (final strength in Strength.values)
            EnhanceSettings.preset(
              medium,
              strength,
              motionCompensation: motionCompensation,
            ),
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

    test('film presets remove the noise with motion compensation', () {
      for (final strength in Strength.values) {
        final motion = EnhanceSettings.preset(
          .film,
          strength,
          motionCompensation: true,
        );
        final ffmpegOnly = EnhanceSettings.preset(.film, strength);
        expect(motion.denoiseQuality, DenoiseQuality.motion);
        expect(motion.chromaDenoise, 0);
        expect(motion.grain, inInclusiveRange(1, 4));
        expect(ffmpegOnly.denoiseQuality, isNot(DenoiseQuality.motion));
      }
      expect(
        [
          for (final strength in Strength.values)
            EnhanceSettings.preset(
              .film,
              strength,
              motionCompensation: true,
            ).keepTexture,
        ],
        [10, 0, 0],
      );
    });

    test('tape presets stay with the ffmpeg noise removal', () {
      for (final medium in [Medium.vhs, Medium.dv]) {
        for (final strength in Strength.values) {
          expect(
            EnhanceSettings.preset(medium, strength, motionCompensation: true),
            EnhanceSettings.preset(medium, strength),
          );
        }
      }
    });
  });
}
