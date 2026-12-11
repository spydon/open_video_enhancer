// Updates the pinned versions of the bundled tools in tool/fetch_tools.sh to
// the newest ones, with their checksums, and the places that name them:
// THIRD_PARTY_NOTICES.md, the license texts copied from them and the build
// versions of the Intel FFmpeg build.
//
// Usage: dart run tool/update_tools.dart [--summary <file>]
//
// Tools that have to move together, such as the FFmpeg builds of several
// platforms that are documented as the same snapshot, are only updated when
// all of them have the same newer version. Everything that is skipped or
// needs a person is listed in the summary, which becomes the body of the
// pull request of the monthly workflow .github/workflows/update-tools.yaml.
//
// Reads GITHUB_TOKEN, when set, for the GitHub API. Recording the
// configuration of a new Intel FFmpeg build runs that build, so it needs an
// Intel Mac or Rosetta.
import 'dart:convert';
import 'dart:io';

Future<void> main(List<String> arguments) async {
  String? summaryPath;
  for (var i = 0; i < arguments.length; i++) {
    if (arguments[i] == '--summary' && i + 1 < arguments.length) {
      summaryPath = arguments[++i];
    } else {
      stderr.writeln(
        'Usage: dart run tool/update_tools.dart [--summary <file>]',
      );
      exitCode = 64;
      return;
    }
  }
  final root = File.fromUri(Platform.script).parent.parent.path;
  final updater = ToolUpdater(root, Web());
  final String summary;
  try {
    summary = await updater.run();
  } finally {
    updater.web.close();
  }
  stdout.writeln(summary);
  if (summaryPath != null) {
    File(summaryPath).writeAsStringSync(summary);
  }
}

/// One line of the manifest in tool/fetch_tools.sh.
class ManifestEntry {
  ManifestEntry(String line) {
    replaceLine(line);
  }

  late String line;
  late String platform;
  late String kind;
  late String name;
  late String file;
  late String sha256;
  late String license;
  late String url;

  /// Takes all fields from [line].
  void replaceLine(String line) {
    final fields = line.trim().split(RegExp(r'\s+'));
    if (fields.length != 7) {
      throw FormatException('A manifest line needs 7 fields: $line');
    }
    this.line = line;
    platform = fields[0];
    kind = fields[1];
    name = fields[2];
    file = fields[3];
    sha256 = fields[4];
    license = fields[5];
    url = fields[6];
  }

  /// Changes the file, checksum and URL in [line], keeping its layout.
  void update({String? file, String? sha256, String? url}) {
    if (file != null && file != this.file) {
      line = line.replaceFirst(this.file, file);
      this.file = file;
    }
    if (sha256 != null && sha256 != this.sha256) {
      line = line.replaceFirst(this.sha256, sha256);
      this.sha256 = sha256;
    }
    if (url != null && url != this.url) {
      line = line.replaceFirst(this.url, url);
      this.url = url;
    }
  }
}

/// The manifest block of tool/fetch_tools.sh, between its heredoc markers.
class Manifest {
  Manifest(this.script) {
    final start = script.indexOf(_start);
    final end = script.indexOf(_end, start);
    if (start < 0 || end < 0) {
      throw const FormatException('No manifest in tool/fetch_tools.sh');
    }
    _before = script.substring(0, start + _start.length);
    _after = script.substring(end);
    entries = [
      for (final line
          in script.substring(start + _start.length, end).split('\n'))
        if (line.trim().isNotEmpty) ManifestEntry(line),
    ];
  }

  static const _start = "manifest() {\n  cat <<'EOF'\n";
  static const _end = '\nEOF\n}';

  final String script;
  late final String _before;
  late final String _after;
  late final List<ManifestEntry> entries;

  Iterable<ManifestEntry> named(String name) =>
      entries.where((entry) => entry.name == name);

  ManifestEntry single(String name, {String? platform}) => entries.singleWhere(
    (entry) =>
        entry.name == name && (platform == null || entry.platform == platform),
  );

  @override
  String toString() =>
      '$_before${entries.map((entry) => entry.line).join('\n')}$_after';
}

/// Replaces [from] with [to] in [text] where it is not part of a longer
/// number or name, so that 9.1 does not change 19.1 or 9.10, and v29 not
/// xv29 or v290. A version that starts with a digit may follow a letter, as
/// in n9.1 or %2B20261208.
String replaceToken(String text, String from, String to) {
  final before = from.startsWith(RegExp('[0-9]')) ? '[0-9.]' : '[0-9A-Za-z]';
  return text.replaceAll(
    RegExp('(?<!$before)${RegExp.escape(from)}(?![0-9])'),
    to,
  );
}

/// The Python, ABI and platform a wheel is built for, such as
/// cp312-abi3-macosx-arm64, so that the wheel of a newer release that
/// replaces it can be found. The minimum macOS and glibc versions are left
/// out, they may rise between releases.
String? wheelPlatform(String file) {
  final tags = file.replaceFirst(RegExp(r'\.whl$'), '').split('-');
  if (!file.endsWith('.whl') || tags.length < 5) {
    return null;
  }
  final python = '${tags[tags.length - 3]}-${tags[tags.length - 2]}';
  final platform = tags.last;
  if (platform.startsWith('macosx_')) {
    final architecture = platform.replaceFirst(RegExp(r'^macosx_\d+_\d+_'), '');
    return '$python-macosx-$architecture';
  }
  if (platform.startsWith('manylinux') && platform.endsWith('x86_64')) {
    return '$python-manylinux-x86_64';
  }
  if (platform == 'win_amd64') {
    return '$python-win_amd64';
  }
  return null;
}

/// The FFmpeg build versions of the Intel macOS build, in the layout of
/// tool/ffmpeg-build-versions-macos-x86_64.txt.
///
/// [info] is https://evermeet.cx/ffmpeg/info/ffmpeg/release, [version] the
/// output of `ffmpeg -version` of that build.
String evermeetBuildVersions({
  required Map<String, Object?> info,
  required String version,
  required String ffmpegUrl,
  required String ffprobeUrl,
}) {
  final lines = const LineSplitter().convert(version);
  String line(String prefix) => lines.firstWhere(
    (line) => line.startsWith(prefix),
    orElse: () => throw FormatException('No "$prefix" line in ffmpeg -version'),
  );
  final libraries = info['libraries']! as Map<String, Object?>;
  Iterable<Map<String, Object?>> list(String key) =>
      (libraries[key]! as List).cast<Map<String, Object?>>();
  return [
    'ffmpeg version ${info['version']}-tessus, static build for macOS on '
        'Intel (x86_64) by Helmut K. C. Tessarek',
    'Obtained from $ffmpegUrl and $ffprobeUrl',
    line('built with '),
    line('configuration: '),
    for (final library in list('internal'))
      '${(library['name']! as String).padRight(15)}${library['version']}',
    '',
    'External libraries, as listed at '
        'https://evermeet.cx/ffmpeg/info/ffmpeg/release for this build:',
    '',
    for (final library in list('external'))
      '${(library['name']! as String).padRight(20)}${library['version']}',
    '',
  ].join('\n');
}

/// What the updater asks the web, behind an interface for the tests.
class Web {
  final _client = HttpClient()..userAgent = 'open-video-enhancer-update-tools';

  Map<String, String> get _headers => {
    if (Platform.environment['GITHUB_TOKEN'] case final token?
        when token.isNotEmpty)
      'authorization': 'Bearer $token',
  };

  void close() => _client.close(force: true);

  Future<HttpClientResponse> _open(String url, {bool follow = true}) async {
    final request = await _client.getUrl(Uri.parse(url));
    request.followRedirects = follow;
    if (url.startsWith('https://api.github.com/')) {
      _headers.forEach(request.headers.set);
      request.headers.set('accept', 'application/vnd.github+json');
    }
    return request.close();
  }

  Future<String> text(String url) async {
    final response = await _open(url);
    final body = await response.transform(utf8.decoder).join();
    if (response.statusCode != 200) {
      throw HttpException('${response.statusCode} for $url');
    }
    return body;
  }

  Future<Object?> json(String url) async => jsonDecode(await text(url));

  /// Where [url] redirects to, resolved against it.
  Future<String> redirect(String url) async {
    final response = await _open(url, follow: false);
    await response.drain<void>();
    final location = response.headers.value('location');
    if (!response.isRedirect || location == null) {
      throw HttpException('${response.statusCode} without a redirect for $url');
    }
    return Uri.parse(url).resolve(location).toString();
  }

  /// Downloads [url] into [directory] and returns the file.
  Future<File> download(String url, Directory directory) async {
    final response = await _open(url);
    if (response.statusCode != 200) {
      await response.drain<void>();
      throw HttpException('${response.statusCode} for $url');
    }
    final file = File('${directory.path}/${Uri.parse(url).pathSegments.last}');
    await response.pipe(file.openWrite());
    return file;
  }
}

class ToolUpdater {
  ToolUpdater(this.root, this.web);

  final String root;
  final Web web;

  final _updated = <String>[];
  final _skipped = <String>[];
  final _manual = <String>[];

  /// Token replacements for THIRD_PARTY_NOTICES.md and the manifest, in
  /// order.
  final _replacements = <(String, String)>[];

  /// Files whose new content is known, by their path in the repository.
  final _files = <String, String>{};

  late Manifest _manifest;
  late final Directory _work;

  File _file(String path) => File('$root/$path');

  Future<String> run() async {
    _work = Directory.systemTemp.createTempSync('update_tools');
    try {
      _manifest = Manifest(_file('tool/fetch_tools.sh').readAsStringSync());
      final before = {for (final entry in _manifest.entries) entry: entry.url};
      for (final (name, update) in [
        ('FFmpeg snapshot', _ffmpegSnapshot),
        ('FFmpeg release', _ffmpegRelease),
        ('Python', _python),
        ('VapourSynth', () => _pypi('vapoursynth', release: 'R')),
        ('MVTools', () => _pypi('vapoursynth_mvtools', release: 'v')),
        ('BestSource', () => _pypi('vapoursynth_bestsource', release: 'R')),
        ('FFTW', _fftw),
        ('FFmpeg in BestSource', _bestSourceFfmpeg),
        ('Real-ESRGAN', _realEsrgan),
      ]) {
        try {
          await update();
        } on Object catch (error) {
          _skipped.add('$name: could not be checked, $error');
        }
      }
      await _applyReplacements(before);
      _write();
    } finally {
      _work.deleteSync(recursive: true);
    }
    return _summary();
  }

  void _replace(String from, String to) {
    if (from != to) {
      _replacements.add((from, to));
    }
  }

  // FFmpeg snapshot builds by Martin Riedl, for Apple silicon and Linux.
  Future<void> _ffmpegSnapshot() async {
    final pattern = RegExp(
      r'/download/(\w+)/(\w+)/(\d+)_(N-\d+-g([0-9a-f]+))/',
    );
    final current = <String, RegExpMatch>{};
    final latest = <String, RegExpMatch>{};
    for (final (platform, os, arch) in [
      ('macos-arm64', 'macos', 'arm64'),
      ('linux', 'linux', 'amd64'),
    ]) {
      current[platform] = pattern.firstMatch(
        _manifest.single('ffmpeg', platform: platform).url,
      )!;
      latest[platform] = pattern.firstMatch(
        await web.redirect(
          'https://ffmpeg.martin-riedl.de/redirect/latest/$os/$arch/snapshot/ffmpeg.zip',
        ),
      )!;
    }
    final builds = {for (final match in latest.values) match[4]!};
    final old = current.values.first[4]!;
    if (builds.length != 1) {
      _skipped.add(
        'FFmpeg snapshot: the newest builds differ between Apple silicon and '
        'Linux (${builds.join(', ')}), they stay at $old',
      );
      return;
    }
    final build = builds.single;
    if (build == old) {
      return;
    }
    for (final platform in current.keys) {
      _replace(
        '${current[platform]![3]}_$old',
        '${latest[platform]![3]}_$build',
      );
    }
    _replace(old, build);
    final oldCommit = _manifest
        .single('ffmpeg-source')
        .file
        .split(RegExp('[-.]'))[1];
    final commit = await _fullCommit(latest.values.first[5]!);
    _replace(oldCommit, commit);
    for (final (license, path) in [
      ('LICENSE.md', 'licenses/FFmpeg.md'),
      ('COPYING.LGPLv2.1', 'licenses/LGPL-2.1.txt'),
    ]) {
      _files[path] = await web.text(
        'https://raw.githubusercontent.com/FFmpeg/FFmpeg/$commit/$license',
      );
    }
    _updated.add('FFmpeg snapshot $old → $build (commit `$commit`)');
  }

  Future<String> _fullCommit(String short) async {
    final commit = await web.json(
      'https://api.github.com/repos/FFmpeg/FFmpeg/commits/$short',
    );
    return (commit! as Map<String, Object?>)['sha']! as String;
  }

  // FFmpeg releases: evermeet.cx for Intel Macs and Gyan Doshi for Windows,
  // documented as one version with one source archive.
  Future<void> _ffmpegRelease() async {
    final old = RegExp(r'^ffmpeg-([\d.]+)-macos-x86_64').firstMatch(
      _manifest.single('ffmpeg', platform: 'macos-x86_64').file,
    )![1]!;
    final ffmpegInfo = await web.json(
      'https://evermeet.cx/ffmpeg/info/ffmpeg/release',
    ) as Map<String, Object?>;
    final ffprobeInfo = await web.json(
      'https://evermeet.cx/ffmpeg/info/ffprobe/release',
    ) as Map<String, Object?>;
    final gyan = await web.json(
      'https://api.github.com/repos/GyanD/codexffmpeg/releases/latest',
    ) as Map<String, Object?>;
    final versions = {
      ffmpegInfo['version']! as String,
      ffprobeInfo['version']! as String,
      gyan['tag_name']! as String,
    };
    if (versions.length != 1) {
      _skipped.add(
        'FFmpeg release: evermeet.cx and Gyan Doshi have different newest '
        'versions (${versions.join(', ')}), they stay at $old',
      );
      return;
    }
    final version = versions.single;
    if (version == old) {
      return;
    }
    if (!(Platform.isMacOS)) {
      _skipped.add(
        'FFmpeg release $version: recording the configuration of the Intel '
        'build needs a Mac, it stays at $old',
      );
      return;
    }
    final ffmpegUrl = 'https://evermeet.cx/ffmpeg/ffmpeg-$version.zip';
    final archive = await web.download(ffmpegUrl, _work);
    final unpacked = Directory('${_work.path}/evermeet')..createSync();
    await _run('unzip', ['-q', '-o', archive.path, '-d', unpacked.path]);
    final output = await _run('${unpacked.path}/ffmpeg', [
      '-hide_banner',
      '-version',
    ]);
    _files['tool/ffmpeg-build-versions-macos-x86_64.txt'] =
        evermeetBuildVersions(
          info: ffmpegInfo,
          version: output,
          ffmpegUrl: ffmpegUrl,
          ffprobeUrl: 'https://evermeet.cx/ffmpeg/ffprobe-$version.zip',
        );
    for (final (from, to) in [
      ('ffmpeg-$old-', 'ffmpeg-$version-'),
      ('ffprobe-$old-', 'ffprobe-$version-'),
      ('ffmpeg-$old.zip', 'ffmpeg-$version.zip'),
      ('ffprobe-$old.zip', 'ffprobe-$version.zip'),
      ('download/$old/', 'download/$version/'),
      ('tag/$old', 'tag/$version'),
      ('n$old', 'n$version'),
      ('FFmpeg $old', 'FFmpeg $version'),
    ]) {
      _replace(from, to);
    }
    _updated.add('FFmpeg release $old → $version (Intel Macs and Windows)');
  }

  // CPython from python-build-standalone, staying on the same minor version,
  // since the paths of the bundled site-packages name it.
  Future<void> _python() async {
    final match = RegExp(r'^cpython-(\d+\.\d+)\.(\d+)\+(\d+)-')
        .firstMatch(_manifest.named('python').first.file)!;
    final minor = match[1]!;
    final oldVersion = '$minor.${match[2]}';
    final oldTag = match[3]!;
    final release = await web.json(
      'https://api.github.com/repos/astral-sh/python-build-standalone/releases/latest',
    ) as Map<String, Object?>;
    final tag = release['tag_name']! as String;
    final versions = [
      for (final asset
          in (release['assets']! as List).cast<Map<String, Object?>>())
        if (RegExp(
              '^cpython-${RegExp.escape(minor)}\\.(\\d+)\\+$tag-x86_64-unknown-linux-gnu-install_only_stripped',
            ).firstMatch(asset['name']! as String)
            case final found?)
          int.parse(found[1]!),
    ];
    if (versions.isEmpty) {
      _skipped.add('Python: release $tag has no build of Python $minor');
      return;
    }
    final version = '$minor.${versions.reduce((a, b) => a > b ? a : b)}';
    if (tag == oldTag && version == oldVersion) {
      return;
    }
    _replace(oldTag, tag);
    _replace(oldVersion, version);
    if (version != oldVersion) {
      _files['licenses/Python.txt'] = await web.text(
        'https://raw.githubusercontent.com/python/cpython/v$version/LICENSE',
      );
    }
    _updated.add('Python $oldVersion+$oldTag → $version+$tag');
  }

  /// The PyPI downloads of the release being moved to, by file name.
  final _pypiFiles = <String, (String, String)>{};

  // VapourSynth and its plugins from PyPI, wheels and source archives.
  Future<void> _pypi(String package, {required String release}) async {
    final entries = [
      for (final entry in _manifest.entries)
        if (entry.file.startsWith('$package-')) entry,
    ];
    final old = RegExp('^$package-(\\d+)').firstMatch(entries.first.file)![1]!;
    final info = await web.json(
      'https://pypi.org/pypi/$package/json',
    ) as Map<String, Object?>;
    final version =
        (info['info']! as Map<String, Object?>)['version']! as String;
    if (version == old) {
      return;
    }
    final files =
        ((info['releases']! as Map<String, Object?>)[version]! as List)
            .cast<Map<String, Object?>>();
    final renamed = <String, String>{};
    for (final entry in entries) {
      final platform = entry.file.endsWith('.whl')
          ? wheelPlatform(entry.file)
          : null;
      final match = files.where((file) {
        final name = file['filename']! as String;
        return entry.file.endsWith('.whl')
            ? name.endsWith('.whl') && wheelPlatform(name) == platform
            : name == entry.file.replaceFirst('-$old.', '-$version.');
      }).toList();
      if (match.length != 1) {
        _skipped.add(
          '$package $version: no single download replaces ${entry.file}, '
          'it stays at $old',
        );
        return;
      }
      final file = match.single;
      final name = file['filename']! as String;
      renamed[entry.file] = name;
      _pypiFiles[name] = (
        file['url']! as String,
        (file['digests']! as Map<String, Object?>)['sha256']! as String,
      );
    }
    renamed.forEach(_replace);
    _replace('$package-$old', '$package-$version');
    _replace('$release$old', '$release$version');
    _newWheels[package] = [
      for (final name in renamed.values)
        if (name.endsWith('.whl')) _pypiFiles[name]!.$1,
    ];
    _updated.add('$package $old → $version');
  }

  /// The wheels of the PyPI packages that move to a newer release.
  final _newWheels = <String, List<String>>{};

  // FFTW comes inside the MVTools wheels, the version is read from the
  // macOS ones, which THIRD_PARTY_NOTICES.md describes. The Linux wheel
  // bundles an older FFTW of its own.
  Future<void> _fftw() async {
    final wheels = _newWheels['vapoursynth_mvtools']
        ?.where((url) => url.contains('macosx'))
        .toList();
    if (wheels == null) {
      return;
    }
    final old = RegExp(r'^fftw-([\d.]+)\.tar\.gz$')
        .firstMatch(_manifest.single('fftw-source').file)![1]!;
    final found = await _versionsInWheels(
      wheels,
      RegExp(r'fftw-(3\.\d+\.\d+)'),
      library: 'fftw',
    );
    if (found.length != 1) {
      _manual.add(
        'FFTW: the new macOS MVTools wheels name ${found.isEmpty ? 'no' : found.join(' and ')} '
        'FFTW version, check `fftw-source` by hand',
      );
      return;
    }
    if (found.single != old) {
      _replace(old, found.single);
      _updated.add('FFTW $old → ${found.single} (inside MVTools)');
    }
  }

  // BestSource links FFmpeg statically, and names its commit inside.
  Future<void> _bestSourceFfmpeg() async {
    final wheels = _newWheels['vapoursynth_bestsource'];
    if (wheels == null) {
      return;
    }
    final old = _manifest
        .single('bestsource-ffmpeg')
        .file
        .split(RegExp('[-.]'))[1];
    final found = await _versionsInWheels(
      wheels,
      RegExp(r'FFmpeg version git-\d{4}-\d\d-\d\d-([0-9a-f]{7,})'),
    );
    if (found.length != 1) {
      _manual.add(
        'FFmpeg in BestSource: the new wheels name '
        '${found.isEmpty ? 'no' : found.join(' and ')} FFmpeg commit, check '
        '`bestsource-ffmpeg` by hand',
      );
      return;
    }
    final commit = await _fullCommit(found.single);
    if (commit != old) {
      _replace(old, commit);
      _updated.add('FFmpeg inside BestSource → commit `$commit`');
    }
  }

  /// The values [pattern] captures in the libraries of [wheels], only in
  /// those whose name contains [library] when it is given.
  Future<Set<String>> _versionsInWheels(
    List<String> wheels,
    RegExp pattern, {
    String? library,
  }) async {
    final found = <String>{};
    for (final url in wheels) {
      final wheel = await web.download(url, _work);
      final directory = Directory('${wheel.path}.unpacked')..createSync();
      await _run('unzip', ['-q', '-o', wheel.path, '-d', directory.path]);
      for (final file
          in directory.listSync(recursive: true).whereType<File>()) {
        final name = file.uri.pathSegments.last;
        if (RegExp(r'\.(so|dylib|dll)(\.\d+)*$').hasMatch(name) &&
            (library == null || name.contains(library))) {
          final text = latin1.decode(file.readAsBytesSync());
          found.addAll(pattern.allMatches(text).map((match) => match[1]!));
        }
      }
    }
    return found;
  }

  // The ncnn builds of Real-ESRGAN were only published with v0.2.5.0, a
  // newer release needs a person to look at what it offers.
  Future<void> _realEsrgan() async {
    final release = await web.json(
      'https://api.github.com/repos/xinntao/Real-ESRGAN/releases/latest',
    ) as Map<String, Object?>;
    final tag = release['tag_name']! as String;
    final old = RegExp(r'/download/([^/]+)/')
        .firstMatch(_manifest.named('realesrgan').first.url)![1]!;
    if (tag != old) {
      _manual.add(
        'Real-ESRGAN: $tag is out, the bundled ncnn builds come from $old. '
        'Check whether it has ncnn Vulkan builds worth moving to.',
      );
    }
  }

  Future<void> _applyReplacements(Map<ManifestEntry, String> before) async {
    for (final entry in _manifest.entries) {
      var line = entry.line;
      for (final (from, to) in _replacements) {
        line = replaceToken(line, from, to);
      }
      entry.replaceLine(line);
      if (_pypiFiles[entry.file] case (final url, final sha256)) {
        entry.update(url: url, sha256: sha256);
      } else if (entry.url != before[entry]) {
        final file = await web.download(entry.url, _work);
        entry.update(sha256: await _sha256(file));
        file.deleteSync();
      }
    }
    var notices = _file('THIRD_PARTY_NOTICES.md').readAsStringSync();
    for (final (from, to) in _replacements) {
      notices = replaceToken(notices, from, to);
    }
    _files['THIRD_PARTY_NOTICES.md'] = notices;
    _files['tool/fetch_tools.sh'] = _manifest.toString();
  }

  void _write() {
    _files.forEach((path, content) {
      final file = _file(path);
      if (!file.existsSync() || file.readAsStringSync() != content) {
        file.writeAsStringSync(content);
      }
    });
  }

  Future<String> _sha256(File file) async {
    final (executable, arguments) = Platform.isMacOS
        ? ('shasum', ['-a', '256', file.path])
        : ('sha256sum', [file.path]);
    return (await _run(executable, arguments)).split(' ').first;
  }

  Future<String> _run(String executable, List<String> arguments) async {
    final result = await Process.run(executable, arguments);
    if (result.exitCode != 0) {
      throw ProcessException(
        executable,
        arguments,
        '${result.stdout}${result.stderr}',
        result.exitCode,
      );
    }
    return result.stdout as String;
  }

  String _summary() => [
    '## Updated',
    '',
    if (_updated.isEmpty) 'Nothing, every tool is at its newest version.',
    for (final line in _updated) '- $line',
    if (_skipped.isNotEmpty) ...[
      '',
      '## Skipped',
      '',
      for (final line in _skipped) '- $line',
    ],
    if (_manual.isNotEmpty) ...[
      '',
      '## Needs a person',
      '',
      for (final line in _manual) '- $line',
    ],
    '',
    'CI downloads every tool with its new checksum, checks that the programs '
        'run on macOS, Linux and Windows and enhances a short movie with each '
        'application. Check that `THIRD_PARTY_NOTICES.md` still describes '
        'what is bundled before merging.',
  ].join('\n');
}
