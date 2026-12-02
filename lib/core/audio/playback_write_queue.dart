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
      debugPrint('$label playback write queue: $error');
    },
  );
  return next;
}
