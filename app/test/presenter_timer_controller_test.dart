import 'package:command/src/remote_input/presenter_timer_controller.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('PresenterTimerController', () {
    test('starts at 00:00 and is not running', () {
      final controller = PresenterTimerController();
      addTearDown(controller.dispose);

      expect(controller.isRunning, isFalse);
      expect(controller.elapsed, Duration.zero);
      expect(controller.formattedTime, '00:00');
    });

    test(
      'formatDuration formats MM:SS including over 60 minutes and clamps negative',
      () {
        expect(
          PresenterTimerController.formatDuration(const Duration(seconds: -5)),
          '00:00',
        );
        expect(PresenterTimerController.formatDuration(Duration.zero), '00:00');
        expect(
          PresenterTimerController.formatDuration(const Duration(seconds: 9)),
          '00:09',
        );
        expect(
          PresenterTimerController.formatDuration(const Duration(seconds: 59)),
          '00:59',
        );
        expect(
          PresenterTimerController.formatDuration(const Duration(minutes: 1)),
          '01:00',
        );
        expect(
          PresenterTimerController.formatDuration(
            const Duration(minutes: 5, seconds: 23),
          ),
          '05:23',
        );
        expect(
          PresenterTimerController.formatDuration(
            const Duration(minutes: 125, seconds: 4),
          ),
          '125:04',
        );
      },
    );

    test(
      'start, pause, resume, toggle, and reset transition state accurately',
      () {
        var currentTime = DateTime(2026, 12, 19, 10, 0, 0);
        final controller = PresenterTimerController(
          now: () => currentTime,
          tickInterval: const Duration(hours: 1),
        );
        addTearDown(controller.dispose);

        var notifications = 0;
        controller.addListener(() => notifications++);

        controller.start();
        expect(controller.isRunning, isTrue);
        expect(notifications, 1);

        // Calling start while already running is a no-op.
        controller.start();
        expect(notifications, 1);

        currentTime = currentTime.add(const Duration(seconds: 65));
        expect(controller.elapsed, const Duration(seconds: 65));
        expect(controller.formattedTime, '01:05');

        controller.pause();
        expect(controller.isRunning, isFalse);
        expect(notifications, 2);

        // Advancing clock while paused does not increment elapsed time.
        currentTime = currentTime.add(const Duration(seconds: 40));
        expect(controller.elapsed, const Duration(seconds: 65));
        expect(controller.formattedTime, '01:05');

        // Resume via toggle preserves accumulated elapsed time.
        controller.toggle();
        expect(controller.isRunning, isTrue);
        currentTime = currentTime.add(const Duration(seconds: 15));
        expect(controller.elapsed, const Duration(seconds: 80));
        expect(controller.formattedTime, '01:20');

        // Pause via toggle.
        controller.toggle();
        expect(controller.isRunning, isFalse);
        expect(controller.formattedTime, '01:20');

        // Reset clears elapsed time and stops timer.
        controller.reset();
        expect(controller.isRunning, isFalse);
        expect(controller.elapsed, Duration.zero);
        expect(controller.formattedTime, '00:00');

        final countAfterReset = notifications;
        controller.reset();
        expect(notifications, countAfterReset);
      },
    );

    test(
      'periodic ticker notifies listeners when displayed second changes',
      () async {
        var currentTime = DateTime(2026, 12, 19, 10, 0, 0);
        final controller = PresenterTimerController(
          now: () => currentTime,
          tickInterval: const Duration(milliseconds: 20),
        );
        addTearDown(controller.dispose);

        final seenTimes = <String>[];
        controller.addListener(() => seenTimes.add(controller.formattedTime));

        controller.start();
        expect(seenTimes, ['00:00']);

        currentTime = currentTime.add(const Duration(seconds: 2));
        await Future<void>.delayed(const Duration(milliseconds: 50));

        expect(seenTimes, contains('00:02'));
        controller.pause();
      },
    );
  });
}
