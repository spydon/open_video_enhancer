import 'dart:convert';
import 'dart:io';

import 'package:open_video_enhancer/src/engine/enhance_settings.dart';
import 'package:open_video_enhancer/src/engine/looks.dart';
import 'package:open_video_enhancer/src/engine/preset_suggestion.dart';
import 'package:open_video_enhancer/src/engine/video_info.dart';
import 'package:open_video_enhancer/src/json_fields.dart';

/// How the settings for a movie are chosen when that is asked for from
/// outside the window: whole [settings], a [template], or the template that
/// fits the movie best when there is neither.
class SettingsChoice {
  const SettingsChoice({
    this.settings,
    this.template,
    this.strength = Strength.balanced,
    this.changes = const {},
  });

  /// Throws a [FormatException] when a field has the wrong type.
  factory SettingsChoice.fromJson(Map<String, Object?> json) {
    final strength = json.field<String>('strength');
    return SettingsChoice(
      settings: switch (json.field<Map<String, Object?>>('settings')) {
        final settings? => EnhanceSettings.fromJson(settings),
        null => null,
      },
      template: json.field<String>('template'),
      strength: strength == null
          ? Strength.balanced
          : Strength.values.asNameMap()[strength] ??
                (throw FormatException(
                  'strength has to be one of '
                  '${Strength.values.map((s) => s.name).join(', ')}.',
                )),
      changes: json.field<Map<String, Object?>>('changes') ?? const {},
    );
  }

  final EnhanceSettings? settings;

  /// A built-in template or a saved preset.
  final String? template;

  /// How strongly a built-in template is applied.
  final Strength strength;

  /// Single settings that are changed afterwards, by their names in
  /// [EnhanceSettings.toJson].
  final Map<String, Object?> changes;

  Map<String, Object?> toJson() => {
    'settings': ?settings?.toJson(),
    'template': ?template,
    'strength': strength.name,
    'changes': changes,
  };

  /// The format that the movie is exported in, which no template changes.
  VideoCodec codec(List<SavedPreset> saved) => withChanges(
    settings ??
        findTemplate(
          template ?? '',
          strength: strength,
          motionCompensation: false,
          saved: saved,
        ) ??
        const EnhanceSettings(),
    changes,
  ).codec;

  /// Makes the settings for a movie from what was measured of it.
  ///
  /// Throws a [FormatException] when there is no such template or a change
  /// is not possible.
  EnhanceSettings Function(VideoAnalysis analysis) resolve({
    required List<SavedPreset> saved,
    required bool motionCompensation,
  }) {
    if (settings != null && template != null) {
      throw const FormatException(
        'Give either whole settings or a template, not both.',
      );
    }
    EnhanceSettings? chosen([TapeSigns? tape]) => switch (template) {
      final name? =>
        findTemplate(
              name,
              strength: strength,
              motionCompensation: motionCompensation,
              tape: tape,
              saved: saved,
            ) ??
            (throw FormatException(
              'There is no template called "$name". ${templateNames(saved)}',
            )),
      null => settings,
    };
    _checkLut(withChanges(chosen() ?? const EnhanceSettings(), changes));
    return (analysis) => withChanges(
      chosen(analysis.tape) ??
          EnhanceSettings.preset(
            PresetSuggestion.forMovie(analysis).medium,
            strength,
            motionCompensation: motionCompensation,
            tape: analysis.tape,
          ),
      changes,
    );
  }

  static void _checkLut(EnhanceSettings settings) {
    if (settings.look != Look.custom) {
      return;
    }
    if (settings.customLut.isEmpty) {
      throw FormatException(
        'The ${Look.custom.name} filter needs a LUT file in customLut.',
      );
    }
    try {
      CubeLut.read(settings.customLut);
    } on FileSystemException catch (error) {
      throw FormatException(
        'Could not read ${settings.customLut}: ${error.message}',
      );
    }
  }
}

/// The values of every setting that takes one of a few names.
final settingValues = <String, List<String>>{
  for (final MapEntry(:key, value: values) in <String, List<Enum>>{
    'denoiseQuality': DenoiseQuality.values,
    'stabilizeEdges': StabilizeEdges.values,
    'recordedAt': FilmSpeed.values,
    'outputHeight': OutputHeight.values,
    'deinterlace': DeinterlaceMode.values,
    'rotation': Rotation.values,
    'displayAspect': DisplayAspect.values,
    'channels': SoundChannels.values,
    'mainsHum': MainsHum.values,
    'loudness': Loudness.values,
    'codec': VideoCodec.values,
    'speed': EncodeSpeed.values,
    'look': Look.values,
  }.entries)
    key: [for (final value in values) value.name],
};

/// The settings of the template called [name]: a built-in one, by the name
/// of its medium or its label, or one of the [saved] presets. Null when
/// there is none by that name. A built-in one fits a movie with the signs of
/// [tape].
EnhanceSettings? findTemplate(
  String name, {
  required Strength strength,
  required bool motionCompensation,
  TapeSigns? tape,
  List<SavedPreset> saved = const [],
}) {
  bool same(String a) => a.trim().toLowerCase() == name.trim().toLowerCase();
  for (final medium in Medium.values) {
    if (same(medium.name) || same(medium.label)) {
      return EnhanceSettings.preset(
        medium,
        strength,
        motionCompensation: motionCompensation,
        tape: tape,
      );
    }
  }
  for (final preset in saved) {
    if (same(preset.name)) {
      return preset.settings;
    }
  }
  return null;
}

/// A sentence that lists the templates that can be given.
String templateNames(List<SavedPreset> saved) => [
  'Built-in templates: ${Medium.values.map((m) => m.name).join(', ')}.',
  if (saved.isNotEmpty)
    'Saved presets: ${saved.map((s) => '"${s.name}"').join(', ')}.',
].join(' ');

/// Reads changes of settings such as `denoise=50`.
///
/// Throws a [FormatException] for one that names no setting.
Map<String, Object?> changesFrom(List<String> overrides) {
  final standard = const EnhanceSettings().toJson();
  final changes = <String, Object?>{};
  for (final entry in overrides) {
    final split = entry.indexOf('=');
    if (split < 0) {
      throw FormatException('--set takes name=value, not "$entry".');
    }
    final name = entry.substring(0, split);
    final text = entry.substring(split + 1);
    changes[name] = standard[name] is String ? text : _value(text);
  }
  return changes;
}

/// Changes [settings] by [changes], which are named as in
/// [EnhanceSettings.toJson].
///
/// Throws a [FormatException] for one that names no setting or gives a value
/// that the setting can not have.
EnhanceSettings withChanges(
  EnhanceSettings settings,
  Map<String, Object?> changes,
) {
  final before = settings.toJson();
  for (final name in changes.keys) {
    if (!before.containsKey(name)) {
      throw FormatException('There is no setting called "$name".');
    }
  }
  final changed = EnhanceSettings.fromJson({...before, ...changes});
  final after = changed.toJson();
  for (final MapEntry(key: name, :value) in changes.entries) {
    if (after[name] != value) {
      final values = settingValues[name];
      throw FormatException(
        '"$value" is not a value for $name.'
        '${values == null ? '' : ' It takes ${values.join(', ')}.'}',
      );
    }
  }
  return changed;
}

Object? _value(String text) {
  try {
    return jsonDecode(text);
  } on FormatException {
    return text;
  }
}
