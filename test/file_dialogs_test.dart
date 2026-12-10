import 'package:flutter_test/flutter_test.dart';
import 'package:open_video_enhancer/src/file_dialogs.dart';

void main() {
  test('the open dialog offers movies with upper case extensions', () {
    final extensions = FileDialogs.movies.extensions;
    expect(extensions, containsAll(['mp4', 'MP4', 'mov', 'MOV', 'mts', 'MTS']));
  });
}
