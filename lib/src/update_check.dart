import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:pub_semver/pub_semver.dart';

/// A release that is newer than the application that is running.
class AvailableUpdate {
  const AvailableUpdate(this.version);

  final Version version;
}

/// Asks GitHub whether a newer release of the application exists.
class UpdateChecker {
  UpdateChecker({
    required this.currentVersion,
    this._client,
    this.timeout = const Duration(seconds: 10),
  });

  /// Compares against the version the running application was built as.
  factory UpdateChecker.ofThisApplication() => UpdateChecker(
    currentVersion: () async => (await PackageInfo.fromPlatform()).version,
  );

  /// The page the newest release is downloaded from.
  static final downloadPage = Uri.https(
    'github.com',
    '/spydon/open_video_enhancer/releases/latest',
  );

  static final _latestRelease = Uri.https(
    'api.github.com',
    '/repos/spydon/open_video_enhancer/releases/latest',
  );

  /// Reads the version of the application that is running.
  final Future<String> Function() currentVersion;

  final Duration timeout;

  final http.Client? _client;

  /// The newest release when it is newer than [currentVersion], and null
  /// when there is none or it could not be found out. Build numbers are
  /// left out of the comparison.
  Future<AvailableUpdate?> check() async {
    final client = _client ?? http.Client();
    try {
      final current = _parse(await currentVersion());
      final response = await client
          .get(
            _latestRelease,
            headers: {'Accept': 'application/vnd.github+json'},
          )
          .timeout(timeout);
      if (response.statusCode != 200) {
        return null;
      }
      final latest = switch (jsonDecode(response.body)) {
        {'tag_name': final String tag} => _parse(
          tag.startsWith('v') ? tag.substring(1) : tag,
        ),
        _ => null,
      };
      return latest != null && latest > current
          ? AvailableUpdate(latest)
          : null;
    } on Exception {
      return null;
    } finally {
      if (_client == null) {
        client.close();
      }
    }
  }

  Version _parse(String text) {
    final version = Version.parse(text);
    return Version(
      version.major,
      version.minor,
      version.patch,
      pre: version.isPreRelease ? version.preRelease.join('.') : null,
    );
  }
}
