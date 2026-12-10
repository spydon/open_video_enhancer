import 'dart:io';

import 'package:material_ui/material_ui.dart';

/// Shown until a movie is opened.
class WelcomeView extends StatelessWidget {
  const WelcomeView({required this.onOpen, super.key});

  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 16,
        children: [
          Icon(
            Icons.video_library_outlined,
            size: 72,
            color: theme.colorScheme.primary,
          ),
          Text('Drop a movie here', style: theme.textTheme.headlineSmall),
          Text(
            'Any video, from a film or VHS transfer to a phone recording,\n'
            'is cleaned up without losing the look of the medium.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          FilledButton.icon(
            onPressed: onOpen,
            icon: const Icon(Icons.folder_open),
            label: const Text('Open movie'),
          ),
        ],
      ),
    );
  }
}

/// Shown when ffmpeg could not be found.
class MissingToolsView extends StatelessWidget {
  const MissingToolsView({
    required this.onRetry,
    required this.onChooseDirectory,
    this.bundledFailed = false,
    super.key,
  });

  final VoidCallback onRetry;
  final VoidCallback onChooseDirectory;

  /// Whether the app comes with an ffmpeg that did not start on this
  /// computer, as opposed to a build without the bundled tools.
  final bool bundledFailed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 16,
          children: [
            Icon(
              Icons.build_circle_outlined,
              size: 72,
              color: theme.colorScheme.primary,
            ),
            Text('ffmpeg is needed', style: theme.textTheme.headlineSmall),
            if (bundledFailed)
              const Text(
                'The ffmpeg that comes with Open Video Enhancer could not '
                'start on this computer. You can install your own copy '
                'instead.',
                textAlign: TextAlign.center,
              ),
            if (!Platform.isMacOS)
              const Text(
                'Open Video Enhancer does its work with ffmpeg, a free and '
                'open source video tool. Install a build that includes '
                'libvidstab, for example from ffmpeg.org, and choose the '
                'folder it is in.',
                textAlign: TextAlign.center,
              )
            else ...[
              const Text(
                'Open Video Enhancer does its work with ffmpeg, a free and '
                'open source video tool. Install the full version with '
                'Homebrew by running this in Terminal:',
                textAlign: TextAlign.center,
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  child: SelectableText(
                    'brew install ffmpeg-full',
                    style: TextStyle(fontFamily: 'Menlo'),
                  ),
                ),
              ),
              Text(
                'The plain ffmpeg formula works too, with a simpler '
                'stabilization.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 12,
              runSpacing: 12,
              children: [
                FilledButton(
                  onPressed: onRetry,
                  child: const Text('Check again'),
                ),
                OutlinedButton(
                  onPressed: onChooseDirectory,
                  child: const Text('Choose the folder with ffmpeg'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
