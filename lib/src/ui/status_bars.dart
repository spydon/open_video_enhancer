import 'package:material_ui/material_ui.dart';
import 'package:open_video_enhancer/src/app_controller.dart';
import 'package:open_video_enhancer/src/file_dialogs.dart';
import 'package:open_video_enhancer/src/ui/format.dart';
import 'package:path/path.dart' as p;

/// Shows the progress and the result of an export.
class ExportBar extends StatelessWidget {
  const ExportBar({
    required this.export,
    required this.onCancel,
    required this.onReveal,
    required this.onDismiss,
    this.onPause,
    this.onResume,
    super.key,
  });

  final ExportState export;
  final VoidCallback onCancel;

  /// Pauses the export, null where exports can not be paused.
  final VoidCallback? onPause;
  final VoidCallback? onResume;
  final ValueChanged<String> onReveal;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return switch (export) {
      ExportIdle() => const SizedBox.shrink(),
      ExportRunning(
        :final outputPath,
        :final progress,
        :final isPaused,
        :final remaining,
        :final waiting,
        :final inBackground,
      ) =>
        Material(
          color: theme.colorScheme.surfaceContainerHigh,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              spacing: 16,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '${isPaused ? 'Paused' : 'Exporting'} '
                      '${p.basename(outputPath)}'
                      '${inBackground ? ' in the background' : ''}',
                    ),
                    if (!inBackground)
                      Text(
                        'You can open another movie meanwhile',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
                Expanded(
                  child: LinearProgressIndicator(
                    value: progress.fraction,
                    minHeight: 6,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
                Text(
                  [
                    ?progress.label,
                    '${(progress.fraction * 100).toStringAsFixed(1)} %',
                    if (progress.framesPerSecond > 0 && !isPaused)
                      '${progress.framesPerSecond.round()} frames per second',
                    if (remaining != null) '${formatDuration(remaining)} left',
                    if (waiting > 0) '$waiting more in the queue',
                  ].join(', '),
                ),
                if (isPaused)
                  TextButton(onPressed: onResume, child: const Text('Resume'))
                else if (onPause case final pause?)
                  TextButton(onPressed: pause, child: const Text('Pause')),
                TextButton(onPressed: onCancel, child: const Text('Cancel')),
              ],
            ),
          ),
        ),
      ExportFinished(:final outputPath) => Material(
        color: theme.colorScheme.primaryContainer,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Row(
            spacing: 8,
            children: [
              Icon(
                Icons.check_circle_outline,
                color: theme.colorScheme.onPrimaryContainer,
              ),
              Expanded(
                child: Text(
                  'Saved $outputPath',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: theme.colorScheme.onPrimaryContainer),
                ),
              ),
              TextButton(
                onPressed: () => onReveal(outputPath),
                child: Text(FileDialogs.revealLabel),
              ),
              IconButton(
                tooltip: 'Close',
                onPressed: onDismiss,
                icon: const Icon(Icons.close),
              ),
            ],
          ),
        ),
      ),
    };
  }
}

/// Shows a problem until it is dismissed.
class ErrorBar extends StatelessWidget {
  const ErrorBar({required this.message, required this.onDismiss, super.key});

  final String message;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.errorContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            Icon(Icons.error_outline, color: colors.onErrorContainer),
            Expanded(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 120),
                child: SingleChildScrollView(
                  child: SelectableText(
                    message,
                    style: TextStyle(color: colors.onErrorContainer),
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: 'Close',
              onPressed: onDismiss,
              icon: Icon(Icons.close, color: colors.onErrorContainer),
            ),
          ],
        ),
      ),
    );
  }
}
