import 'package:material_ui/material_ui.dart';
import 'package:open_video_enhancer/src/app_controller.dart';
import 'package:open_video_enhancer/src/engine/enhance_settings.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_command_builder.dart';
import 'package:open_video_enhancer/src/ui/setting_controls.dart';

/// The column with every enhancement setting.
class SettingsPanel extends StatelessWidget {
  const SettingsPanel({required this.controller, super.key});

  final AppController controller;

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
                  'pass that finds similar spots inside each frame.',
              value: settings.denoiseQuality,
              values: DenoiseQuality.values,
              labelOf: (quality) => quality.label,
              onChanged: (v) => update(settings.copyWith(denoiseQuality: v)),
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
                'Simpler stabilization is in use. Install ffmpeg-full with '
                'Homebrew for the steadier two pass method.',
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
        SettingsSection(
          title: 'Sound',
          icon: Icons.graphic_eq,
          initiallyExpanded: false,
          children: [
            AmountSetting(
              label: 'Hiss',
              help: 'Reduces steady background hiss.',
              value: settings.audioDenoise.toDouble(),
              onChanged: (v) =>
                  update(settings.copyWith(audioDenoise: v.round())),
            ),
            ToggleSetting(
              label: 'Hum',
              detail: 'Remove low rumble',
              value: settings.removeHum,
              onChanged: (v) => update(settings.copyWith(removeHum: v)),
            ),
            ToggleSetting(
              label: 'Loudness',
              detail: 'Even out the volume',
              value: settings.normalizeLoudness,
              onChanged: (v) => update(settings.copyWith(normalizeLoudness: v)),
            ),
          ],
        ),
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
      ],
    );
  }
}

/// Picks the medium and how strongly its preset is applied.
class PresetSelector extends StatelessWidget {
  const PresetSelector({required this.controller, super.key});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final medium = controller.medium;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Text('Recorded on', style: theme.textTheme.labelLarge),
          SegmentedButton<Medium>(
            showSelectedIcon: false,
            emptySelectionAllowed: true,
            segments: [
              for (final medium in Medium.values)
                ButtonSegment(value: medium, label: Text(medium.label)),
            ],
            selected: {?medium},
            onSelectionChanged: (selection) {
              if (selection.firstOrNull case final medium?) {
                controller.selectPreset(medium, controller.strength);
              }
            },
          ),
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
          if (medium != null && controller.isCustomized)
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Adjusted by hand',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () =>
                      controller.selectPreset(medium, controller.strength),
                  child: const Text('Back to preset'),
                ),
              ],
            ),
        ],
      ),
    );
  }
}
