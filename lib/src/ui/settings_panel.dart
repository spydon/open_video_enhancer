import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:open_video_enhancer/src/app_controller.dart';
import 'package:open_video_enhancer/src/engine/enhance_settings.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_command_builder.dart';
import 'package:open_video_enhancer/src/engine/looks.dart';
import 'package:open_video_enhancer/src/engine/sound_cleanup.dart';
import 'package:open_video_enhancer/src/ui/format.dart';
import 'package:open_video_enhancer/src/ui/setting_controls.dart';
import 'package:path/path.dart' as p;

/// The column with every enhancement setting.
class SettingsPanel extends StatelessWidget {
  const SettingsPanel({
    required this.controller,
    required this.onPickLut,
    super.key,
  });

  final AppController controller;

  /// Asks for the `.cube` file of the custom filter, null when none was
  /// chosen.
  final Future<String?> Function() onPickLut;

  @override
  Widget build(BuildContext context) {
    final settings = controller.settings;
    final analysis = controller.analysis;
    final update = controller.updateSettings;
    final crop = analysis?.crop;
    final cycle = analysis?.duplicateCycle;
    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 6),
      children: [
        PresetSelector(controller: controller),
        SettingsSection(
          title: 'Cleanup',
          icon: Icons.auto_fix_high,
          children: [
            AmountSetting(
              label: 'Noise',
              help: 'Removes noise that changes from frame to frame.',
              value: settings.denoise.toDouble(),
              onChanged: (v) => update(settings.copyWith(denoise: v.round())),
            ),
            ChoiceSetting(
              label: 'Noise method',
              help:
                  'Fast smooths every frame toward the one before. Balanced '
                  'only averages pixels that stay still. Best adds a slower '
                  'pass that finds similar spots inside each frame. Motion '
                  'compensated follows the movement from frame to frame, so '
                  'it removes much more grain without smearing.',
              value: settings.denoiseQuality,
              values: DenoiseQuality.values,
              labelOf: (quality) => quality.label,
              isAvailable: (quality) =>
                  quality != .motion ||
                  (controller.motionCompensation ?? false),
              onChanged: (v) => update(settings.copyWith(denoiseQuality: v)),
            ),
            if (controller.hasTools && controller.motionCompensation == false)
              const SettingNote(
                'Motion compensated noise removal needs the VapourSynth that '
                'comes with the app, which on macOS needs macOS 15 or newer. '
                'Best is used in its place.',
              ),
            AmountSetting(
              label: 'Color noise',
              help:
                  'Smooths colored speckles and smear without touching '
                  'brightness detail.',
              value: settings.chromaDenoise.toDouble(),
              onChanged: (v) =>
                  update(settings.copyWith(chromaDenoise: v.round())),
            ),
            AmountSetting(
              label: 'Compression blocks',
              help: 'Softens the block edges left by a low bitrate transfer.',
              value: settings.deblock.toDouble(),
              onChanged: (v) => update(settings.copyWith(deblock: v.round())),
            ),
            AmountSetting(
              label: 'Dust and scratches',
              help:
                  'Repairs specks that appear on a single frame only. Can '
                  'also remove small details that move quickly.',
              value: settings.dustRemoval.toDouble(),
              onChanged: (v) =>
                  update(settings.copyWith(dustRemoval: v.round())),
            ),
            ToggleSetting(
              label: 'Flicker',
              help: 'Evens out brightness that pumps from frame to frame.',
              detail: 'Even out brightness',
              value: settings.deflicker,
              onChanged: (v) => update(settings.copyWith(deflicker: v)),
            ),
          ],
        ),
        SettingsSection(
          title: 'Stabilize',
          icon: Icons.videocam_outlined,
          children: [
            AmountSetting(
              label: 'Steadiness',
              help:
                  'Smooths out a shaky camera, which also helps noise removal.',
              value: settings.stabilize.toDouble(),
              onChanged: (v) => update(settings.copyWith(stabilize: v.round())),
            ),
            ChoiceSetting(
              label: 'Moving edges',
              help:
                  'Zoom in hides the edges that the steadied picture moves '
                  'away from. Fill in repeats the picture there and leave '
                  'black shows them.',
              value: settings.stabilizeEdges,
              values: StabilizeEdges.values,
              labelOf: (edges) => edges.label,
              enabled: settings.stabilize > 0,
              onChanged: (v) => update(settings.copyWith(stabilizeEdges: v)),
            ),
            if (controller.hasTools &&
                controller.stabilizer == Stabilizer.deshake)
              const SettingNote(
                'Simpler stabilization is in use. Use an ffmpeg with '
                'libvidstab, such as ffmpeg-full from Homebrew, for the '
                'steadier two pass method.',
              ),
          ],
        ),
        SettingsSection(
          title: 'Character',
          icon: Icons.movie_filter_outlined,
          children: [
            AmountSetting(
              label: 'Keep texture',
              help:
                  'Mixes part of the original grain and noise back in so '
                  'that the picture does not turn waxy.',
              value: settings.keepTexture.toDouble(),
              onChanged: (v) =>
                  update(settings.copyWith(keepTexture: v.round())),
            ),
            AmountSetting(
              label: 'Add grain',
              help: 'Lays fine film-like grain over the finished picture.',
              value: settings.grain.toDouble(),
              onChanged: (v) => update(settings.copyWith(grain: v.round())),
            ),
            ToggleSetting(
              label: 'Original cadence',
              help:
                  'Drops repeated frames so that motion runs at the frame '
                  'rate the movie was recorded with.',
              detail: cycle == null
                  ? 'No repeated frames found'
                  : 'One in $cycle frames is a repeat',
              value: settings.removeDuplicateFrames,
              onChanged: (v) =>
                  update(settings.copyWith(removeDuplicateFrames: v)),
            ),
          ],
        ),
        SettingsSection(
          title: 'Detail',
          icon: Icons.center_focus_strong_outlined,
          children: [
            ChoiceSetting(
              label: 'Height',
              help:
                  'The height of the exported movie. The width follows '
                  'from the shape of the picture.',
              value: settings.outputHeight,
              values: OutputHeight.values,
              labelOf: (height) => height.label,
              onChanged: (v) => update(settings.copyWith(outputHeight: v)),
            ),
            AmountSetting(
              label: 'Learned upscaling',
              help:
                  'A neural network redraws fine detail such as eyes, hair '
                  'and edges while the picture is enlarged, mixed with the '
                  'ordinary enlargement by this amount. It is slow, about four '
                  'times as long as the movie plays or longer. Best around 50.',
              value: settings.learnedUpscale.toDouble(),
              enabled: controller.learnedUpscaling ?? false,
              onChanged: (v) =>
                  update(settings.copyWith(learnedUpscale: v.round())),
            ),
            LearnedUpscaleNotes(controller: controller),
            AmountSetting(
              label: 'Clarity',
              help: 'Raises contrast between neighboring areas.',
              value: settings.clarity.toDouble(),
              onChanged: (v) => update(settings.copyWith(clarity: v.round())),
            ),
            AmountSetting(
              label: 'Sharpen',
              help: 'Sharpens fine edges after scaling.',
              value: settings.sharpen.toDouble(),
              onChanged: (v) => update(settings.copyWith(sharpen: v.round())),
            ),
          ],
        ),
        SettingsSection(
          title: 'Color',
          icon: Icons.palette_outlined,
          initiallyExpanded: false,
          children: [
            AmountSetting(
              label: 'Restore colors',
              help:
                  'Measures every shot and removes its color cast and '
                  'restores its range of tones, for faded or tinted film.',
              value: settings.restoreColors.toDouble(),
              onChanged: (v) =>
                  update(settings.copyWith(restoreColors: v.round())),
            ),
            AmountSetting(
              label: 'White balance',
              help: 'Pulls a color cast toward neutral, scene by scene.',
              value: settings.autoWhiteBalance.toDouble(),
              onChanged: (v) =>
                  update(settings.copyWith(autoWhiteBalance: v.round())),
            ),
            AmountSetting(
              label: 'Levels',
              help: 'Stretches faded blacks and whites back out.',
              value: settings.autoLevels.toDouble(),
              onChanged: (v) =>
                  update(settings.copyWith(autoLevels: v.round())),
            ),
            AmountSetting(
              label: 'Warmth',
              min: -100,
              value: settings.warmth.toDouble(),
              onChanged: (v) => update(settings.copyWith(warmth: v.round())),
            ),
            AmountSetting(
              label: 'Brightness',
              min: -100,
              value: settings.brightness.toDouble(),
              onChanged: (v) =>
                  update(settings.copyWith(brightness: v.round())),
            ),
            AmountSetting(
              label: 'Contrast',
              min: -100,
              value: settings.contrast.toDouble(),
              onChanged: (v) => update(settings.copyWith(contrast: v.round())),
            ),
            AmountSetting(
              label: 'Saturation',
              min: -100,
              value: settings.saturation.toDouble(),
              onChanged: (v) =>
                  update(settings.copyWith(saturation: v.round())),
            ),
            AmountSetting(
              label: 'Midtones',
              help: 'Lifts or lowers the middle of the brightness range.',
              min: -100,
              value: settings.midtones.toDouble(),
              onChanged: (v) => update(settings.copyWith(midtones: v.round())),
            ),
          ],
        ),
        SettingsSection(
          title: 'Frame',
          icon: Icons.crop,
          initiallyExpanded: false,
          children: [
            ToggleSetting(
              label: 'Black borders',
              help: 'Crops to the area that holds the picture.',
              detail: crop == null
                  ? 'No borders found'
                  : 'Picture is ${crop.width} x ${crop.height}',
              value: settings.autoCrop,
              onChanged: (v) => update(settings.copyWith(autoCrop: v)),
            ),
            AmountSetting(
              label: 'Trim top',
              max: 15,
              divisions: 30,
              fractionDigits: 1,
              unit: ' %',
              value: settings.trimTop,
              onChanged: (v) => update(settings.copyWith(trimTop: v)),
            ),
            AmountSetting(
              label: 'Trim bottom',
              help:
                  'Hides the flickering line at the bottom of a tape or '
                  'the edge of the next film frame.',
              max: 15,
              divisions: 30,
              fractionDigits: 1,
              unit: ' %',
              value: settings.trimBottom,
              onChanged: (v) => update(settings.copyWith(trimBottom: v)),
            ),
            AmountSetting(
              label: 'Trim left',
              max: 15,
              divisions: 30,
              fractionDigits: 1,
              unit: ' %',
              value: settings.trimLeft,
              onChanged: (v) => update(settings.copyWith(trimLeft: v)),
            ),
            AmountSetting(
              label: 'Trim right',
              max: 15,
              divisions: 30,
              fractionDigits: 1,
              unit: ' %',
              value: settings.trimRight,
              onChanged: (v) => update(settings.copyWith(trimRight: v)),
            ),
            ChoiceSetting(
              label: 'Deinterlace',
              help:
                  'Turns the two fields of interlaced video into whole '
                  'frames, which keeps the fluid motion of video.',
              value: settings.deinterlace,
              values: DeinterlaceMode.values,
              labelOf: (mode) => mode == DeinterlaceMode.auto
                  ? analysis?.interlaced ?? false
                        ? 'Automatic (on)'
                        : 'Automatic (off)'
                  : mode.label,
              onChanged: (v) => update(settings.copyWith(deinterlace: v)),
            ),
          ],
        ),
        SoundSection(controller: controller),
        SettingsSection(
          title: 'Export format',
          icon: Icons.save_alt,
          initiallyExpanded: false,
          children: [
            ChoiceSetting(
              label: 'Format',
              value: settings.codec,
              values: VideoCodec.values,
              labelOf: (codec) => codec.label,
              onChanged: (v) => update(settings.copyWith(codec: v)),
            ),
            AmountSetting(
              label: 'Quality',
              help: 'Higher quality keeps more grain and makes larger files.',
              value: settings.quality.toDouble(),
              onChanged: (v) => update(settings.copyWith(quality: v.round())),
            ),
            ChoiceSetting(
              label: 'Encoding',
              value: settings.speed,
              values: EncodeSpeed.values,
              labelOf: (speed) => speed.label,
              onChanged: (v) => update(settings.copyWith(speed: v)),
            ),
          ],
        ),
        LookSection(controller: controller, onPickLut: onPickLut),
      ],
    );
  }
}

/// The filter that gives the finished picture a look, and how strongly it
/// is applied.
class LookSection extends StatelessWidget {
  const LookSection({
    required this.controller,
    required this.onPickLut,
    super.key,
  });

  final AppController controller;
  final Future<String?> Function() onPickLut;

  Future<void> _pickLut() async {
    final path = await onPickLut();
    if (path != null) {
      await controller.useCustomLut(path);
    }
  }

  /// Applies [look], and asks for a file first when the custom filter has
  /// none or the one chosen last is gone.
  void _select(Look look) {
    final file = controller.settings.customLut;
    if (look == Look.custom && (file.isEmpty || !File(file).existsSync())) {
      _pickLut();
    } else {
      controller.selectLook(look);
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = controller.settings;
    final look = settings.look;
    final file = settings.customLut;
    return SettingsSection(
      title: 'Filter',
      icon: Icons.photo_filter_outlined,
      children: [
        LookSetting(value: look, onChanged: _select),
        AmountSetting(
          label: 'Strength',
          help: 'How strongly the filter is applied.',
          unit: ' %',
          value: settings.lookStrength.toDouble(),
          enabled: look != Look.none,
          onChanged: (v) => controller.updateSettings(
            settings.copyWith(lookStrength: v.round()),
          ),
        ),
        if (look == Look.custom)
          Row(
            children: [
              Expanded(
                child: SettingNote(
                  file.isEmpty ? 'No file chosen.' : p.basename(file),
                ),
              ),
              TextButton(
                onPressed: _pickLut,
                child: Text(file.isEmpty ? 'Choose file' : 'Change file'),
              ),
            ],
          ),
      ],
    );
  }
}

/// The list of filters, grouped under headings, with None first.
class LookSetting extends StatelessWidget {
  const LookSetting({required this.value, required this.onChanged, super.key});

  final Look value;
  final ValueChanged<Look> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final heading = theme.textTheme.labelMedium?.copyWith(
      color: theme.colorScheme.primary,
    );
    final entries = <(Object, Widget, Widget)>[
      for (final group in [null, ...LookGroup.values]) ...[
        if (group != null)
          (group, Text(group.label, style: heading), const SizedBox.shrink()),
        for (final look in Look.values)
          if (look.group == group)
            (
              look,
              Padding(
                padding: EdgeInsets.only(left: group == null ? 0 : 12),
                child: Text(look.label, overflow: TextOverflow.ellipsis),
              ),
              Text(look.label, overflow: TextOverflow.ellipsis),
            ),
      ],
    ];
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 40),
      child: Row(
        children: [
          SizedBox(
            width: 128,
            child: Tooltip(
              message:
                  'Gives the finished picture a look. It is applied after '
                  'every other setting and shows in the preview.',
              waitDuration: const Duration(milliseconds: 400),
              child: Text('Filter', style: theme.textTheme.bodyMedium),
            ),
          ),
          Expanded(
            child: DropdownButton<Object>(
              value: value,
              isDense: true,
              isExpanded: true,
              alignment: AlignmentDirectional.centerEnd,
              underline: const SizedBox.shrink(),
              style: theme.textTheme.bodyMedium,
              selectedItemBuilder: (context) => [
                for (final (_, _, selected) in entries)
                  Align(alignment: Alignment.centerRight, child: selected),
              ],
              items: [
                for (final (choice, child, _) in entries)
                  DropdownMenuItem(
                    value: choice,
                    enabled: choice is Look,
                    child: child,
                  ),
              ],
              onChanged: (choice) {
                if (choice is Look) {
                  onChanged(choice);
                }
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// What learned upscaling can do for the current movie and settings.
class LearnedUpscaleNotes extends StatelessWidget {
  const LearnedUpscaleNotes({required this.controller, super.key});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final builder = controller.builder;
    final amount = controller.settings.learnedUpscale;
    final available = controller.learnedUpscaling ?? false;
    final notes = [
      if (controller.hasTools && controller.learnedUpscaling == false)
        controller.hasUpscaler
            ? 'Learned upscaling could not run on the graphics processor of '
                  'this computer, so the ordinary enlargement is used.'
            : 'Learned upscaling needs the Real-ESRGAN that comes with the '
                  'app, so the ordinary enlargement is used.',
      if (available && amount > 0 && builder != null)
        if (!builder.enlarges)
          'The chosen height does not enlarge the picture, so learned '
              'upscaling does nothing. Choose a larger height.'
        else
          'Takes about ${describeDuration(builder.learnedUpscaleEstimate)} '
              'for ${controller.range.isEmpty ? 'the whole movie' : 'the selected part'}, '
              '${builder.outputFrames} frames at about '
              '${_rate(builder.learnedUpscaleFramesPerSecond)} frames per second.',
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [for (final note in notes) SettingNote(note)],
    );
  }
}

String _rate(double framesPerSecond) =>
    framesPerSecond.toStringAsFixed(framesPerSecond < 10 ? 1 : 0);

/// The settings that clean the sound, with what was measured in it.
class SoundSection extends StatelessWidget {
  const SoundSection({required this.controller, super.key});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final settings = controller.settings;
    final update = controller.updateSettings;
    final analysis = controller.analysis;
    final sound = analysis?.sound;
    final hum = sound?.humFrequency;
    final whistle = controller.builder?.soundCleanup.whistleFrequency;
    return SettingsSection(
      title: 'Sound',
      icon: Icons.graphic_eq,
      initiallyExpanded: false,
      children: [
        if (analysis != null && !analysis.info.hasAudio)
          const SettingNote(
            'This movie has no sound, so there is nothing to clean.',
          )
        else ...[
          ToggleSetting(
            label: 'Rumble',
            help: 'Removes deep rumble from wind, handling and motors.',
            detail: 'Remove rumble',
            value: settings.removeRumble,
            onChanged: (v) => update(settings.copyWith(removeRumble: v)),
          ),
          ChoiceSetting(
            label: 'Mains hum',
            help:
                'Removes the hum of the power grid and its overtones. '
                'Automatic listens for 50 Hz or 60 Hz hum in the pauses.',
            value: settings.mainsHum,
            values: MainsHum.values,
            labelOf: (choice) => choice.label,
            onChanged: (v) => update(settings.copyWith(mainsHum: v)),
          ),
          AmountSetting(
            label: 'Hiss',
            help:
                'Reduces the steady hiss of the tape, as heard in its '
                'quietest stretch. High amounts can make voices sound thin.',
            value: settings.hissReduction.toDouble(),
            onChanged: (v) =>
                update(settings.copyWith(hissReduction: v.round())),
          ),
          ToggleSetting(
            label: 'Line whistle',
            help:
                'Removes the high whistle that the picture lines of a video '
                'camera or television leak into the sound.',
            detail: whistle == null
                ? 'Remove the whistle'
                : 'Remove the $whistle Hz whistle',
            value: settings.removeLineWhistle,
            onChanged: (v) => update(settings.copyWith(removeLineWhistle: v)),
          ),
          ToggleSetting(
            label: 'Pauses',
            help: 'Lowers the noise that remains between words and sounds.',
            detail: 'Quiet the pauses',
            value: settings.quietPauses,
            onChanged: (v) => update(settings.copyWith(quietPauses: v)),
          ),
          ChoiceSetting(
            label: 'Loudness',
            help:
                'Match brings the movie to a common volume with one fixed '
                'gain and keeps the difference between quiet and loud parts. '
                'Even out also lifts quiet parts and lowers loud ones.',
            value: settings.loudness,
            values: Loudness.values,
            labelOf: (loudness) => loudness.label,
            onChanged: (v) => update(settings.copyWith(loudness: v)),
          ),
          if (analysis != null)
            SettingNote(switch ((controller.isMeasuringSound, sound)) {
              (true, _) => 'Measuring the noise and hum of the sound.',
              (false, final sound?) =>
                'Noise floor ${sound.noiseFloor.round()} dB, '
                    '${hum == null ? 'no hum found' : '$hum Hz hum found'}.',
              (false, null) =>
                'The sound could not be measured, so hiss reduction '
                    'assumes a noise floor of '
                    '${SoundCleanup.assumedNoiseFloor.round()} dB.',
            }),
        ],
      ],
    );
  }
}

/// Picks a built-in or saved preset, how strongly a built-in preset is
/// applied, and saves the settings as a preset of the user.
class PresetSelector extends StatelessWidget {
  const PresetSelector({required this.controller, super.key});

  final AppController controller;

  Future<void> _save(BuildContext context) async {
    final name = await showDialog<String>(
      context: context,
      builder: (context) => SavePresetDialog(controller: controller),
    );
    if (name != null) {
      controller.savePreset(name);
    }
  }

  Future<void> _delete(BuildContext context, SavedPreset preset) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete preset'),
        content: Text('Delete the preset "${preset.name}"?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed ?? false) {
      controller.deleteSavedPreset(preset);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final medium = controller.medium;
    final saved = controller.savedPreset;
    final hasPreset = medium != null || saved != null;
    final suggestion = controller.suggestion;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Text('Presets', style: theme.textTheme.labelLarge),
          Row(
            spacing: 4,
            children: [
              Expanded(
                child: InputDecorator(
                  decoration: const InputDecoration(
                    border: OutlineInputBorder(),
                    contentPadding: EdgeInsets.symmetric(horizontal: 12),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<Object>(
                      value: saved ?? medium,
                      isExpanded: true,
                      hint: const Text('Choose a preset'),
                      items: [
                        for (final medium in Medium.values)
                          DropdownMenuItem(
                            value: medium,
                            child: BuiltInPresetLabel(
                              medium: medium,
                              isSuggested: medium == suggestion?.medium,
                            ),
                          ),
                        for (final preset in controller.savedPresets)
                          DropdownMenuItem(
                            value: preset,
                            child: SavedPresetLabel(name: preset.name),
                          ),
                      ],
                      onChanged: (choice) => switch (choice) {
                        final Medium medium => controller.selectPreset(
                          medium,
                          controller.strength,
                        ),
                        final SavedPreset preset =>
                          controller.selectSavedPreset(preset),
                        _ => null,
                      },
                    ),
                  ),
                ),
              ),
              if (saved != null)
                IconButton(
                  tooltip: 'Delete preset',
                  onPressed: () => _delete(context, saved),
                  icon: const Icon(Icons.delete_outline),
                ),
            ],
          ),
          if (suggestion != null && medium == suggestion.medium)
            Text(
              'Suggested for this movie. ${suggestion.reason}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          if (saved == null) ...[
            Text('Enhancement', style: theme.textTheme.labelLarge),
            SegmentedButton<Strength>(
              showSelectedIcon: false,
              segments: [
                for (final strength in Strength.values)
                  ButtonSegment(value: strength, label: Text(strength.label)),
              ],
              selected: {controller.strength},
              onSelectionChanged: medium == null
                  ? null
                  : (selection) =>
                        controller.selectPreset(medium, selection.single),
            ),
          ],
          if (controller.canSavePreset)
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  controller.isCustomized
                      ? 'Adjusted by hand'
                      : 'With a filter',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                OverflowBar(
                  alignment: MainAxisAlignment.end,
                  overflowAlignment: OverflowBarAlignment.end,
                  children: [
                    if (hasPreset && controller.isCustomized)
                      TextButton(
                        onPressed: controller.revertToPreset,
                        child: const Text('Back to preset'),
                      ),
                    TextButton(
                      onPressed: () => _save(context),
                      child: const Text('Save preset'),
                    ),
                  ],
                ),
              ],
            ),
        ],
      ),
    );
  }
}

/// The name of a built-in preset in the list of presets, marked when it
/// is the one suggested for the open movie.
class BuiltInPresetLabel extends StatelessWidget {
  const BuiltInPresetLabel({
    required this.medium,
    required this.isSuggested,
    super.key,
  });

  final Medium medium;
  final bool isSuggested;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      spacing: 8,
      children: [
        Flexible(child: Text(medium.label, overflow: TextOverflow.ellipsis)),
        if (isSuggested)
          Text(
            'Suggested',
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.primary,
            ),
          ),
      ],
    );
  }
}

/// The name of a saved preset in the list of presets, marked as one of the
/// user.
class SavedPresetLabel extends StatelessWidget {
  const SavedPresetLabel({required this.name, super.key});

  final String name;

  @override
  Widget build(BuildContext context) {
    return Row(
      spacing: 8,
      children: [
        Flexible(child: Text(name, overflow: TextOverflow.ellipsis)),
        Icon(
          Icons.person_outline,
          size: 16,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ],
    );
  }
}

/// Asks for the name to save the current settings under, and warns before a
/// saved preset is overwritten. Built-in presets can not be overwritten.
class SavePresetDialog extends StatefulWidget {
  const SavePresetDialog({required this.controller, super.key});

  final AppController controller;

  @override
  State<SavePresetDialog> createState() => _SavePresetDialogState();
}

class _SavePresetDialogState extends State<SavePresetDialog> {
  late final _name = TextEditingController(
    text: widget.controller.savedPreset?.name ?? '',
  );

  @override
  void initState() {
    super.initState();
    _name.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _submit() {
    if (_canSave) {
      Navigator.pop(context, _name.text.trim());
    }
  }

  bool get _isBuiltIn => AppController.isBuiltInPresetName(_name.text);

  bool get _canSave => _name.text.trim().isNotEmpty && !_isBuiltIn;

  @override
  Widget build(BuildContext context) {
    final existing = widget.controller.savedPresetNamed(_name.text);
    return AlertDialog(
      title: const Text('Save preset'),
      content: SizedBox(
        width: 320,
        child: TextField(
          controller: _name,
          autofocus: true,
          decoration: InputDecoration(
            labelText: 'Name',
            errorText: _isBuiltIn
                ? 'Built-in presets can not be overwritten.'
                : null,
            helperText: existing == null
                ? null
                : 'Overwrites your preset "${existing.name}".',
          ),
          onSubmitted: (_) => _submit(),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _canSave ? _submit : null,
          child: Text(existing == null ? 'Save' : 'Overwrite'),
        ),
      ],
    );
  }
}
