import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:open_video_enhancer/src/app_controller.dart';
import 'package:open_video_enhancer/src/engine/video_info.dart';
import 'package:open_video_enhancer/src/ui/format.dart';

/// Picks the moment that is previewed and the part of the movie that is
/// exported.
class TimelineBar extends StatelessWidget {
  const TimelineBar({required this.controller, super.key});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final duration = controller.analysis?.info.duration ?? Duration.zero;
    final position = controller.position;
    final range = controller.range;
    final last = math.max(0, duration.inMilliseconds - 1000).toDouble();
    final isRenderingClip = controller.clipProgress != null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Text(formatDuration(position)),
              Expanded(
                child: Slider(
                  value: position.inMilliseconds.toDouble().clamp(0, last),
                  max: math.max(last, 1),
                  onChanged: (value) =>
                      controller.seek(Duration(milliseconds: value.round())),
                ),
              ),
              Text(formatDuration(duration)),
            ],
          ),
          Row(
            spacing: 8,
            children: [
              if (controller.clip == null)
                FilledButton.tonalIcon(
                  onPressed: isRenderingClip ? null : controller.renderClip,
                  icon: const Icon(Icons.play_arrow),
                  label: Text(
                    'Play ${controller.previewClipLength.inSeconds} second preview',
                  ),
                )
              else
                FilledButton.tonalIcon(
                  onPressed: controller.closeClip,
                  icon: const Icon(Icons.image_outlined),
                  label: const Text('Back to still frame'),
                ),
              Expanded(
                child: Text(
                  range.isEmpty
                      ? 'Exporting the whole movie'
                      : 'Exporting ${formatDuration(range.startOr(Duration.zero))}'
                            ' to ${formatDuration(range.end ?? duration)}',
                  textAlign: TextAlign.end,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              OutlinedButton(
                onPressed: () => controller.setRange(
                  TimeRange(
                    start: position,
                    end: range.end != null && range.end! > position
                        ? range.end
                        : null,
                  ),
                ),
                child: const Text('Start here'),
              ),
              OutlinedButton(
                onPressed: () => controller.setRange(
                  TimeRange(
                    start: range.start != null && range.start! < position
                        ? range.start
                        : null,
                    end: position,
                  ),
                ),
                child: const Text('End here'),
              ),
              IconButton(
                tooltip: 'Export the whole movie',
                onPressed: range.isEmpty
                    ? null
                    : () => controller.setRange(const TimeRange()),
                icon: const Icon(Icons.clear),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
