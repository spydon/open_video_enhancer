import 'package:material_ui/material_ui.dart';
import 'package:open_video_enhancer/src/ui/l10n.dart';

/// Asks whether to quit although exports are not finished. Pops with true to
/// quit.
class QuitDialog extends StatelessWidget {
  const QuitDialog({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(l10n.quitTitle),
      content: Text(l10n.quitMessage),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(l10n.quit),
        ),
        FilledButton(
          autofocus: true,
          onPressed: () => Navigator.pop(context, false),
          child: Text(l10n.keepExporting),
        ),
      ],
    );
  }
}
