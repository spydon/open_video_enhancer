import 'package:flutter_test/flutter_test.dart';
import 'package:open_video_enhancer/src/engine/enhance_settings.dart';
import 'package:open_video_enhancer/src/engine/video_info.dart';
import 'package:open_video_enhancer/src/settings_choice.dart';

import 'fakes.dart';

void main() {
  EnhanceSettings resolved(SettingsChoice choice) => choice.resolve(
    saved: const [SavedPreset('Mine', EnhanceSettings(denoise: 77))],
    motionCompensation: false,
  )(filmAnalysis);

  test('names the values of every setting that takes a name', () {
    final standard = const EnhanceSettings().toJson();
    expect(settingValues.keys.toSet(), {
      for (final MapEntry(:key, :value) in standard.entries)
        if (value is String && key != 'customLut') key,
    });
    for (final MapEntry(key: name, value: values) in settingValues.entries) {
      for (final value in values) {
        final changed = withChanges(const EnhanceSettings(), {name: value});
        expect(changed.toJson()[name], value);
      }
    }
  });

  test('picks the template that fits the movie', () {
    expect(
      resolved(const SettingsChoice(strength: Strength.strong)),
      EnhanceSettings.preset(
        Medium.film,
        Strength.strong,
        motionCompensation: false,
      ),
    );
  });

  test('trims what is torn in the movie unless a trim is given', () {
    final torn = VideoAnalysis(
      info: filmAnalysis.info,
      tape: const TapeSigns(colorNoise: 0.2, bottomUnrest: 1, tornBottom: 9),
    );
    double trim(SettingsChoice choice) => choice
        .resolve(saved: const [], motionCompensation: false)(torn)
        .trimBottom;
    expect(trim(const SettingsChoice(template: 'vhs')), 9);
    expect(
      trim(const SettingsChoice(template: 'vhs', changes: {'trimBottom': 2})),
      2,
    );
  });

  test('changes a saved preset', () {
    final settings = resolved(
      const SettingsChoice(template: 'mine', changes: {'grain': 12}),
    );
    expect((settings.denoise, settings.grain), (77, 12));
  });

  test('survives JSON', () {
    const choice = SettingsChoice(
      settings: EnhanceSettings(clarity: 31),
      changes: {'codec': 'proRes'},
    );
    final read = SettingsChoice.fromJson(choice.toJson());
    expect(resolved(read), resolved(choice));
    expect(read.codec(const []), VideoCodec.proRes);
  });

  test('explains what is wrong', () {
    void rejects(Map<String, Object?> json, String reason) => expect(
      () => resolved(SettingsChoice.fromJson(json)),
      throwsA(
        isFormatException.having((e) => e.message, 'message', contains(reason)),
      ),
      reason: '$json',
    );
    rejects({'template': 'betamax'}, 'Built-in templates: film');
    rejects({'template': 3}, 'template');
    rejects({'strength': 'mighty'}, 'gentle, balanced, strong');
    rejects({
      'changes': {'noise': 3},
    }, 'no setting called "noise"');
    rejects({
      'changes': {'denoise': 300},
    }, 'not a value for denoise');
    rejects({
      'changes': {'codec': 'av1'},
    }, 'It takes h264');
    rejects({
      'changes': {'look': 'custom'},
    }, 'customLut');
    rejects({
      'changes': {'look': 'custom', 'customLut': '/missing.cube'},
    }, 'Could not read');
    rejects({'template': 'vhs', 'settings': <String, Object?>{}}, 'not both');
  });
}
