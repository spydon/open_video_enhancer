import 'package:material_ui/material_ui.dart';

/// The pages the about dialog links to.
abstract final class AboutLinks {
  static final website = Uri.parse('https://openvideoenhancer.org');
  static final sourceCode = Uri.parse(
    'https://github.com/spydon/open_video_enhancer',
  );
}

/// Shows the version, the author and the links of the application, with
/// the button that lists the licenses of everything it includes.
void showAbout(
  BuildContext context, {
  required String version,
  required void Function(Uri page) onOpenPage,
}) {
  showAboutDialog(
    context: context,
    applicationName: 'Open Video Enhancer',
    applicationVersion: version,
    applicationLegalese:
        'Copyright (c) 2026 Lukas Klingsbo\n'
        'Free and open source under the MIT license. The bundled tools keep '
        'their own licenses, listed under "View licenses".',
    children: [
      const SizedBox(height: 16),
      const Text('Made by Lukas Klingsbo (spydon)'),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        children: [
          TextButton(
            onPressed: () => onOpenPage(AboutLinks.website),
            child: const Text('Website'),
          ),
          TextButton(
            onPressed: () => onOpenPage(AboutLinks.sourceCode),
            child: const Text('Source code'),
          ),
        ],
      ),
    ],
  );
}
