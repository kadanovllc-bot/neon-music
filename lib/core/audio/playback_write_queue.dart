import 'dart:async';
import 'package:flutter/foundation.dart';

/// Serializes persistence for the shared music/podcast player.
///
/// Both playback screens write the same preference keys, so a single queue
/// prevents asynchronous writes from different sources completing out of order.
Future<void> _efirPlaybackStateWriteQueue = Future<void>.value();

Future<void> enqueuePlaybackStateWrite(
  Future<void> Function() write, {
  required String label,
}) {
  final next = _efirPlaybackStateWriteQueue.then((_) => write());
  _efirPlaybackStateWriteQueue = next.catchError(
    (Object error, StackTrace stack) {
      debugPrint('$label playback write queue: $error\n$stack');
    },
  );
  return next;
}

/// Coordinates asynchronous startup restores for the shared audio player.
///
/// Once the user chooses or changes playback, no pending or newly-started
/// restore may replace that choice for the remainder of this app process.
class PlaybackRestoreGuard {
  int _revision = 0;
  bool _userInteracted = false;

  void beginSession() {
    _revision++;
    _userInteracted = false;
  }

  int beginRestore() => _revision;

  /// Changes whenever the user explicitly takes control of playback.
  int get revision => _revision;

  void markUserInteraction() {
    _userInteracted = true;
    _revision++;
  }

  bool canApply(int revision) =>
      !_userInteracted && revision == _revision;
}

/// One process-wide guard shared by music and podcast restoration.
final efirPlaybackRestoreGuard = PlaybackRestoreGuard();
