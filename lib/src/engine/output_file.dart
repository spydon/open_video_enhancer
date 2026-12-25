import 'dart:io';

import 'package:path/path.dart' as p;

/// What is added to the name of an enhanced movie when nothing else is asked
/// for.
const defaultSuffix = '_enhanced';

/// Whether [a] and [b] are the same file, also when they are spelled
/// differently or lead to it through links.
bool isSameFile(String a, String b) {
  final first = p.canonicalize(a);
  final second = p.canonicalize(b);
  // The disks of macOS usually ignore case, as those of Windows do.
  if (Platform.isMacOS
      ? first.toLowerCase() == second.toLowerCase()
      : first == second) {
    return true;
  }
  try {
    return FileSystemEntity.identicalSync(
      File(first).resolveSymbolicLinksSync(),
      File(second).resolveSymbolicLinksSync(),
    );
  } on FileSystemException {
    // One of them does not exist yet.
    return false;
  }
}

/// A movie that is written next to where it belongs and only takes its
/// place once it is complete, so that an earlier movie at that place
/// survives when the export is cancelled or fails.
class PartialFile {
  /// Picks a name next to [target] that is not taken.
  factory PartialFile.nextTo(String target) {
    final name = p.basenameWithoutExtension(target);
    final extension = p.extension(target);
    String path(int number) => p.join(
      p.dirname(target),
      '$name.partial${number == 1 ? '' : '-$number'}$extension',
    );
    var number = 1;
    while (FileSystemEntity.typeSync(path(number)) !=
        FileSystemEntityType.notFound) {
      number++;
    }
    return PartialFile._(target, path(number));
  }

  const PartialFile._(this.target, this.path);

  final String target;

  /// Where the movie is written until it is complete.
  final String path;

  /// Moves the complete movie to [target].
  ///
  /// Throws an [UnplacedMovieException] when that fails, and leaves the movie
  /// where it is.
  void complete() {
    try {
      File(path).renameSync(target);
    } on FileSystemException catch (error) {
      throw UnplacedMovieException(path, error.osError);
    }
  }

  void delete() => deleteQuietly(File(path));
}

/// Thrown when a complete movie could not be moved to its destination, for
/// example because another program has the file there open.
class UnplacedMovieException implements Exception {
  const UnplacedMovieException(this.path, [this.reason]);

  /// Where the complete movie was left.
  final String path;
  final OSError? reason;

  @override
  String toString() => [
    'The movie is complete, but it could not be moved to its destination. '
        'It was left at $path.',
    if (reason case final reason? when reason.message.isNotEmpty)
      reason.message,
  ].join('\n');
}

/// Deletes [entity] if it exists. One that can not be deleted, such as a
/// file that another program still has open on Windows, stays.
void deleteQuietly(FileSystemEntity entity) {
  try {
    if (entity.existsSync()) {
      entity.deleteSync(recursive: true);
    }
  } on FileSystemException {
    return;
  }
}
