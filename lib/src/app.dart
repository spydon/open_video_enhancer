import 'package:material_ui/material_ui.dart';
import 'package:open_video_enhancer/src/app_controller.dart';
import 'package:open_video_enhancer/src/app_preferences.dart';
import 'package:open_video_enhancer/src/file_dialogs.dart';
import 'package:open_video_enhancer/src/ui/home_page.dart';

class OpenVideoEnhancerApp extends StatelessWidget {
  const OpenVideoEnhancerApp({
    required this.controller,
    required this.preferences,
    this.dialogs = const FileDialogs(),
    super.key,
  });

  final AppController controller;
  final AppPreferences preferences;
  final FileDialogs dialogs;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Open Video Enhancer',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: .fromSeed(
          seedColor: const Color(0xFFE2A04A),
          brightness: .dark,
        ),
        visualDensity: VisualDensity.compact,
      ),
      home: HomePage(
        controller: controller,
        dialogs: dialogs,
        preferences: preferences,
      ),
    );
  }
}
