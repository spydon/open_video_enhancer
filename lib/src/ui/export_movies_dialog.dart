import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_video_enhancer/src/ui/l10n.dart';
import 'package:path/path.dart' as p;

/// Which movies are exported together, and where to.
typedef MoviesExport = ({List<String> movies, String directory, String suffix});

/// Asks for the folder and the names of several movies that are exported with
/// the same settings. Pops with a [MoviesExport] to export them.
class ExportMoviesDialog extends StatefulWidget {
  const ExportMoviesDialog({
    required this.movies,
    required this.extension,
    required this.onPickDirectory,
    super.key,
  });

  final List<String> movies;

  /// The extension of the exported movies, without the dot.
  final String extension;
  final Future<String?> Function() onPickDirectory;

  @override
  State<ExportMoviesDialog> createState() => _ExportMoviesDialogState();
}

class _ExportMoviesDialogState extends State<ExportMoviesDialog> {
  late final _movies = [...widget.movies];
  late var _directory = p.dirname(widget.movies.first);
  TextEditingController? _suffix;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _suffix ??= TextEditingController(text: context.l10n.exportFileName(''));
  }

  @override
  void dispose() {
    _suffix?.dispose();
    super.dispose();
  }

  Future<void> _pickDirectory() async {
    final directory = await widget.onPickDirectory();
    if (directory != null && mounted) {
      setState(() => _directory = directory);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final suffix = _suffix!;
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return AlertDialog(
      title: Text(l10n.exportMovies(_movies.length)),
      content: SizedBox(
        width: 560,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          spacing: 16,
          children: [
            Text(l10n.exportMoviesHelp),
            Flexible(
              child: Material(
                color: theme.colorScheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(8),
                clipBehavior: Clip.antiAlias,
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: _movies.length,
                  itemBuilder: (context, index) => ListTile(
                    dense: true,
                    title: Text(
                      p.basename(_movies[index]),
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: IconButton(
                      tooltip: l10n.remove,
                      onPressed: _movies.length > 1
                          ? () => setState(() => _movies.removeAt(index))
                          : null,
                      icon: const Icon(Icons.close),
                    ),
                  ),
                ),
              ),
            ),
            Row(
              spacing: 12,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(l10n.exportFolder, style: muted),
                      Text(
                        _directory,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: _pickDirectory,
                  icon: const Icon(Icons.folder_open),
                  label: Text(l10n.chooseFolder),
                ),
              ],
            ),
            ListenableBuilder(
              listenable: suffix,
              builder: (context, _) => TextField(
                controller: suffix,
                inputFormatters: [
                  // Characters that Windows does not allow in names.
                  FilteringTextInputFormatter.deny(
                    RegExp(r'[\\/:*?"<>|\x00-\x1f]'),
                  ),
                ],
                decoration: InputDecoration(
                  border: const OutlineInputBorder(),
                  labelText: l10n.exportSuffix,
                  helperText: l10n.exportSuffixExample(
                    '${p.basenameWithoutExtension(_movies.first)}'
                    '${suffix.text}.${widget.extension}',
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.pop<MoviesExport>(context, (
            movies: _movies,
            directory: _directory,
            suffix: suffix.text,
          )),
          child: Text(l10n.exportMovies(_movies.length)),
        ),
      ],
    );
  }
}
