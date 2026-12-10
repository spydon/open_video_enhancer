import 'package:material_ui/material_ui.dart';
import 'package:open_video_enhancer/src/export_queue.dart';
import 'package:open_video_enhancer/src/file_dialogs.dart';
import 'package:open_video_enhancer/src/ui/format.dart';
import 'package:path/path.dart' as p;

/// The exports in the queue, which run one after the other from the top.
class QueueView extends StatelessWidget {
  const QueueView({required this.queue, required this.onReveal, super.key});

  final ExportQueue queue;
  final ValueChanged<String> onReveal;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final items = queue.items;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Export queue', style: theme.textTheme.titleLarge),
                    Text(
                      'Exports run one at a time from the top. Drag them to '
                      'change the order.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              TextButton.icon(
                onPressed: queue.hasFinished ? queue.clearFinished : null,
                icon: const Icon(Icons.clear_all),
                label: const Text('Clear finished'),
              ),
            ],
          ),
        ),
        Expanded(
          child: ReorderableListView.builder(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            buildDefaultDragHandles: false,
            itemCount: items.length,
            onReorderItem: queue.move,
            itemBuilder: (context, index) => _QueueEntry(
              key: ObjectKey(items[index]),
              index: index,
              export: items[index],
              queue: queue,
              onReveal: onReveal,
            ),
          ),
        ),
      ],
    );
  }
}

class _QueueEntry extends StatelessWidget {
  const _QueueEntry({
    required this.index,
    required this.export,
    required this.queue,
    required this.onReveal,
    super.key,
  });

  final int index;
  final QueuedExport export;
  final ExportQueue queue;
  final ValueChanged<String> onReveal;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final status = export.status;
    final progress = export.progress;
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: colors.onSurfaceVariant,
    );
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      color: status == ExportStatus.done
          ? colors.primaryContainer
          : colors.surfaceContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 8, 8, 8),
        child: Row(
          spacing: 8,
          children: [
            ReorderableDragStartListener(
              index: index,
              child: MouseRegion(
                cursor: SystemMouseCursors.grab,
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Icon(Icons.drag_indicator, color: colors.outline),
                ),
              ),
            ),
            _StatusIcon(status: status),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Text(
                    p.basename(export.outputPath),
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall,
                  ),
                  Text(
                    'From ${p.basename(export.sourcePath)} into '
                    '${p.dirname(export.outputPath)}',
                    overflow: TextOverflow.ellipsis,
                    style: muted,
                  ),
                  if (status.isActive) ...[
                    const SizedBox(height: 4),
                    LinearProgressIndicator(
                      value: progress.fraction,
                      minHeight: 6,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ],
                  Text(_describe(), style: muted),
                  if (export.error case final error?)
                    Text(
                      error.split('\n').first,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.error,
                      ),
                    ),
                ],
              ),
            ),
            if (status == ExportStatus.running && queue.canPause)
              IconButton(
                tooltip: 'Pause',
                onPressed: queue.pause,
                icon: const Icon(Icons.pause),
              ),
            if (status == ExportStatus.paused)
              IconButton(
                tooltip: 'Resume',
                onPressed: queue.resume,
                icon: const Icon(Icons.play_arrow),
              ),
            if (status == ExportStatus.done)
              TextButton.icon(
                onPressed: () => onReveal(export.outputPath),
                icon: const Icon(Icons.folder_open),
                label: Text(FileDialogs.revealLabel),
              ),
            IconButton(
              tooltip: status.isActive ? 'Cancel and remove' : 'Remove',
              onPressed: () => queue.remove(export),
              icon: const Icon(Icons.close),
            ),
          ],
        ),
      ),
    );
  }

  String _describe() {
    final progress = export.progress;
    final percent = '${(progress.fraction * 100).toStringAsFixed(1)} %';
    final remaining = switch (export.remaining) {
      final remaining? => '${formatDuration(remaining)} left',
      null => null,
    };
    return switch (export.status) {
      ExportStatus.waiting => () {
        final place = queue.waiting.toList().indexOf(export) + 1;
        return place == 1 && queue.current == null
            ? 'Starting'
            : 'Waiting, number $place in line, '
                  '${formatDuration(progress.total)} of movie';
      }(),
      ExportStatus.running => [?progress.label, percent, ?remaining].join(', '),
      ExportStatus.paused => ['Paused', percent, ?remaining].join(', '),
      ExportStatus.done => 'Done',
      ExportStatus.failed => 'Failed',
    };
  }
}

class _StatusIcon extends StatelessWidget {
  const _StatusIcon({required this.status});

  final ExportStatus status;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return switch (status) {
      ExportStatus.waiting => Icon(Icons.schedule, color: colors.outline),
      ExportStatus.running => const SizedBox.square(
        dimension: 24,
        child: Padding(
          padding: EdgeInsets.all(2),
          child: CircularProgressIndicator(strokeWidth: 3),
        ),
      ),
      ExportStatus.paused => Icon(
        Icons.pause_circle_outline,
        color: colors.primary,
      ),
      ExportStatus.done => Icon(
        Icons.check_circle,
        color: colors.onPrimaryContainer,
      ),
      ExportStatus.failed => Icon(Icons.error_outline, color: colors.error),
    };
  }
}
