import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:open_video_enhancer/src/update_check.dart';
import 'package:pub_semver/pub_semver.dart';

void main() {
  UpdateChecker checkerFor(
    String current,
    MockClientHandler respond, {
    Duration timeout = const Duration(seconds: 10),
  }) => UpdateChecker(
    currentVersion: () async => current,
    client: MockClient(respond),
    timeout: timeout,
  );

  MockClientHandler release(String tag) =>
      (request) async => http.Response(jsonEncode({'tag_name': tag}), 200);

  test('asks GitHub for the latest release', () async {
    late http.Request asked;
    await checkerFor('1.1.0', (request) async {
      asked = request;
      return http.Response('{}', 200);
    }).check();

    expect(
      asked.url,
      Uri.parse(
        'https://api.github.com/repos/spydon/open_video_enhancer/releases/latest',
      ),
    );
    expect(asked.headers['Accept'], 'application/vnd.github+json');
  });

  test('reports a newer release', () async {
    final update = await checkerFor('1.1.0', release('v1.2.0+3')).check();

    expect(update?.version, Version(1, 2, 0));
  });

  test('reports nothing when the release is the running version', () async {
    expect(await checkerFor('1.1.0', release('v1.1.0+2')).check(), isNull);
  });

  test('reports nothing when the release is older', () async {
    expect(await checkerFor('1.2.0', release('v1.1.0+2')).check(), isNull);
  });

  test('leaves the build number out of the comparison', () async {
    expect(await checkerFor('1.1.0+2', release('v1.1.0+9')).check(), isNull);
  });

  test('treats a release as newer than its own prerelease', () async {
    final update = await checkerFor('1.2.0-dev.1', release('v1.2.0')).check();

    expect(update?.version, Version(1, 2, 0));
  });

  test('reports nothing when GitHub answers with an error', () async {
    final checker = checkerFor(
      '1.1.0',
      (request) async => http.Response('rate limit exceeded', 403),
    );

    expect(await checker.check(), isNull);
  });

  test('reports nothing when the answer cannot be read', () async {
    for (final body in ['not json', '[]', '{}', '{"tag_name": "nightly"}']) {
      final checker = checkerFor(
        '1.1.0',
        (request) async => http.Response(body, 200),
      );

      expect(await checker.check(), isNull, reason: body);
    }
  });

  test('reports nothing without a connection', () async {
    final checker = checkerFor(
      '1.1.0',
      (request) => throw http.ClientException('No route to host'),
    );

    expect(await checker.check(), isNull);
  });

  test('reports nothing when GitHub does not answer in time', () async {
    final checker = checkerFor(
      '1.1.0',
      (request) => Completer<http.Response>().future,
      timeout: const Duration(milliseconds: 10),
    );

    expect(await checker.check(), isNull);
  });

  test('reports nothing when the running version is unknown', () async {
    final checker = UpdateChecker(
      currentVersion: () => throw Exception('No version'),
      client: MockClient(release('v1.2.0')),
    );

    expect(await checker.check(), isNull);
  });
}
