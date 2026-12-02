import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:neon_music/core/audio/playback_write_queue.dart';

void main() {
  group('enqueuePlaybackStateWrite', () {
    test('serializes writes in enqueue order', () async {
      final events = <String>[];
      final firstStarted = Completer<void>();
      final releaseFirst = Completer<void>();

      final first = enqueuePlaybackStateWrite(() async {
        events.add('first:start');
        firstStarted.complete();
        await releaseFirst.future;
        events.add('first:end');
      }, label: 'Test');

      await firstStarted.future;

      final second = enqueuePlaybackStateWrite(() async {
        events.add('second');
      }, label: 'Test');

      expect(events, ['first:start']);

      releaseFirst.complete();
      await Future.wait([first, second]);

      expect(events, ['first:start', 'first:end', 'second']);
    });

    test('continues processing after a failed write', () async {
      final events = <String>[];

      final failed = enqueuePlaybackStateWrite(() async {
        events.add('failed');
        throw StateError('simulated persistence failure');
      }, label: 'Test');

      final following = enqueuePlaybackStateWrite(() async {
        events.add('following');
      }, label: 'Test');

      await expectLater(failed, throwsA(isA<StateError>()));
      await following;

      expect(events, ['failed', 'following']);
    });
  });

  group('PlaybackRestoreGuard', () {
    test('invalidates an in-flight restore after user playback selection', () {
      final guard = PlaybackRestoreGuard();
      final revision = guard.beginRestore();

      expect(guard.canApply(revision), isTrue);
      guard.markUserInteraction();
      expect(guard.canApply(revision), isFalse);
    });

    test('blocks restores started after the user has selected playback', () {
      final guard = PlaybackRestoreGuard();
      guard.markUserInteraction();
      final revision = guard.beginRestore();

      expect(guard.canApply(revision), isFalse);
    });

    test('allows restore again in a new app session', () {
      final guard = PlaybackRestoreGuard();
      guard.markUserInteraction();
      guard.beginSession();
      final revision = guard.beginRestore();

      expect(guard.canApply(revision), isTrue);
    });
  });
}
