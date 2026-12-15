import 'dart:async';

/// Opening the image sheet and the fullscreen viewer both hold a lease so
/// closing either route cannot resume the feed while the other is still open.
class OriginalImageFocus {
  OriginalImageFocus() {
    _leases++;
  }

  static int _leases = 0;
  static final _observers = <void Function()>{};

  bool _isOpen = true;
  bool get isOpen => _isOpen;
  static bool get isFocused => _leases != 0;

  void close() {
    if (!_isOpen) return;
    _isOpen = false;
    _leases--;
    _notify();
  }

  static void _notify() {
    for (final observer in _observers.toList()) {
      observer();
    }
  }
}

/// Metadata and encoded images each have a small independent queue. Cover
/// transfers already on the wire can finish, rather than being redownloaded.
/// A reserved slot lets the current work start even when all feed slots are
/// occupied, and no new background originals start until the routes close.
class OriginalRequestQueue {
  OriginalRequestQueue({required this.maxWaiting});

  final int maxWaiting;
  static const _backgroundWidth = 3;
  final _waiting = <_OriginalJob>[];
  int _active = 0;
  bool _pumping = false;

  Future<T> schedule<T>(
    Future<T> Function() run, {
    required bool Function() foreground,
    required bool Function() needed,
    required FutureOr<T> Function() dropped,
  }) {
    if (_waiting.length >= maxWaiting && !foreground()) {
      return Future<T>.sync(dropped);
    }
    final result = Completer<T>();
    final zone = Zone.current;
    _waiting.add((
      foreground: foreground,
      needed: needed,
      drop: () => result.complete(zone.run(() => Future<T>.sync(dropped))),
      start: () {
        _active++;
        result.complete(zone.run(() => Future<T>.sync(run).whenComplete(() {
              _active--;
              reconsider();
            })));
      },
    ));
    OriginalImageFocus._observers.add(reconsider);
    reconsider();
    return result.future;
  }

  /// A foreground consumer may join a queued background request for exactly
  /// the same resource. Reprioritize the original job, never start a copy.
  void reconsider() {
    if (_pumping) return;
    _pumping = true;
    try {
      _waiting.removeWhere((job) {
        if (job.needed()) return false;
        job.drop();
        return true;
      });
      while (_waiting.isNotEmpty) {
        final priority = _waiting.indexWhere((job) => job.foreground());
        if (priority >= 0 && _active <= _backgroundWidth) {
          _waiting.removeAt(priority).start();
        } else if (priority < 0 &&
            !OriginalImageFocus.isFocused &&
            _active < _backgroundWidth) {
          _waiting.removeAt(0).start();
        } else {
          break;
        }
      }
    } finally {
      if (_waiting.isEmpty) OriginalImageFocus._observers.remove(reconsider);
      _pumping = false;
    }
  }
}

typedef _OriginalJob = ({
  bool Function() foreground,
  bool Function() needed,
  void Function() start,
  void Function() drop,
});
