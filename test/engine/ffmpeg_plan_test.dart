import 'package:open_video_enhancer/src/engine/ffmpeg_plan.dart';
import 'package:test/test.dart';

void main() {
  group('a plan followed by another step', () {
    FfmpegStep step(String label) =>
        FfmpegStep(label: label, arguments: [label], duration: Duration.zero);

    test('runs the step last', () {
      final plan = FfmpegPlan([step('first')]).followedBy(step('second'));

      expect(plan.steps.map((step) => step.label), ['first', 'second']);
    });

    test('keeps the files it prepares and deletes and the space it needs', () {
      const space = SpaceNeed(directory: '/tmp', bytes: 1024);
      final plan = FfmpegPlan(
        [step('degrain')],
        temporaryFiles: ['/tmp/frames.mkv'],
        preparedFiles: {'/tmp/degrain.vpy': 'script'},
        space: space,
      ).followedBy(step('frames'));

      expect(plan.temporaryFiles, ['/tmp/frames.mkv']);
      expect(plan.preparedFiles, {'/tmp/degrain.vpy': 'script'});
      expect(plan.space, same(space));
    });
  });
}
