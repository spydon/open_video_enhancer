import 'package:material_ui/material_ui.dart';
import 'package:open_video_enhancer/src/app_controller.dart';
import 'package:open_video_enhancer/src/ui/format.dart';
import 'package:path/path.dart' as p;

/// The bar at the top with the movie that is open and the main actions.
class TopBar extends StatelessWidget {
  const TopBar({
    required this.controller,
    required this.onOpen,
    required this.onExport,
    required this.onAbout,
    super.key,
  });

  final AppController controller;
  final VoidCallback onOpen;
  final VoidCallback onExport;
  final VoidCallback onAbout;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final path = controller.sourcePath;
    final info = controller.analysis?.info;
    final geometry = controller.builder?.geometry;
    final canExport = geometry != null;
    final toQueue = controller.exportsToQueue;
    return Material(
      color: theme.colorScheme.surfaceContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          spacing: 12,
          children: [
            Tooltip(
              message: controller.exportsToQueue
                  ? 'The export keeps running while you open and set up '
                        'another movie'
                  : '',
              child: OutlinedButton.icon(
                onPressed: controller.hasTools ? onOpen : null,
                icon: const Icon(Icons.folder_open),
                label: Text(
                  controller.exportsToQueue
                      ? 'Open another movie'
                      : 'Open movie',
                ),
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    path == null ? 'Open Video Enhancer' : p.basename(path),
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall,
                  ),
                  if (info != null && geometry != null)
                    Text(
                      '${info.width} x ${info.height}, '
                      '${formatFrameRate(info.frameRate)} frames per second, '
                      '${formatDuration(info.duration)}'
                      '   →   '
                      '${geometry.width} x ${geometry.height}, '
                      '${formatFrameRate(geometry.frameRate)} frames per second',
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
            FilledButton.icon(
              onPressed: canExport ? onExport : null,
              icon: Icon(
                toQueue ? Icons.playlist_add : Icons.movie_creation_outlined,
              ),
              label: Text(
                toQueue ? 'Add to export queue' : 'Export enhanced movie',
              ),
            ),
            IconButton(
              tooltip: 'About Open Video Enhancer',
              onPressed: onAbout,
              icon: const Icon(Icons.info_outline),
            ),
          ],
        ),
      ),
    );
  }
}
