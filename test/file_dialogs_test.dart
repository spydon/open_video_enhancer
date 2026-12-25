import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_video_enhancer/src/file_dialogs.dart';
import 'package:path/path.dart' as p;

void main() {
  test('a movie gets the extension of a movie without replacing another', () {
    final directory = Directory.systemTemp.createTempSync('names');
    addTearDown(() => directory.deleteSync(recursive: true));
    String name(String typed) =>
        p.basename(movieFileName(p.join(directory.path, typed), 'mp4'));

    expect(name('Film.mov'), 'Film.mov');
    expect(name('Film.MP4'), 'Film.MP4');
    expect(name('Christmas 24.12.1994'), 'Christmas 24.12.1994.mp4');
    expect(name('Film'), 'Film.mp4');
    File(p.join(directory.path, 'Film.mp4')).createSync();
    expect(name('Film'), 'Film 2.mp4');
  });

  test('the open dialog offers movies with upper case extensions', () {
    final extensions = FileDialogs.movies.extensions;
    expect(extensions, containsAll(['mp4', 'MP4', 'mov', 'MOV', 'mts', 'MTS']));
  });
}
