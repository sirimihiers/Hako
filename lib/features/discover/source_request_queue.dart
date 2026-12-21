import 'dart:async';
import 'dart:collection';

/// Limits active work across Discover and online Search in the same store.
///
/// Canceled work stays counted until it settles, unless a newer request for
/// the same site needs to reuse that stale slot. This keeps unrelated queued
/// work from jumping ahead while allowing a replacement controller to make
/// progress when an HTTP client cannot abort its old request.
final class SourceRequestQueue {
  SourceRequestQueue({this.globalLimit = 4, this.siteLimit = 2}) {
    if (siteLimit < 1 || globalLimit < siteLimit) {
      throw ArgumentError('Invalid source concurrency limits');
    }
  }

  final int globalLimit;
  final int siteLimit;
  final _pending = Queue<_QueuedRequest>();
  final _runningBySite = <String, int>{};
  final _cancelledSlots = <String, Queue<void Function()>>{};
  int _running = 0;

  SourceRequest<T> schedule<T>(
    String site,
    Future<T> Function() load, {
    void Function()? abort,
  }) {
    final completer = Completer<T>();
    var cancelled = false;
    var started = false;
    var released = false;

    late final void Function() releaseSlot;
    releaseSlot = () {
      if (!started || released) return;
      released = true;
      final cancelled = _cancelledSlots[site];
      if (cancelled != null) {
        cancelled.remove(releaseSlot);
        if (cancelled.isEmpty) _cancelledSlots.remove(site);
      }
      _running--;
      final left = _runningBySite[site]! - 1;
      if (left == 0) {
        _runningBySite.remove(site);
      } else {
        _runningBySite[site] = left;
      }
      _dispatch();
    };

    late final _QueuedRequest ticket;
    ticket = _QueuedRequest(site, () {
      started = true;
      unawaited(Future.sync(load).then<void>((value) {
        if (!cancelled) completer.complete(value);
      }, onError: (Object error, StackTrace stack) {
        if (!cancelled) completer.completeError(error, stack);
      }).whenComplete(releaseSlot));
    });
    final handle = SourceRequest<T>._(completer.future, (shouldAbort) {
      if (completer.isCompleted) return;
      cancelled = true;
      if (!started) _pending.remove(ticket);
      completer.completeError(const SourceRequestCancelled());
      if (started) {
        if (shouldAbort) abort?.call();
        _cancelledSlots
            .putIfAbsent(site, Queue<void Function()>.new)
            .add(releaseSlot);
      }
      _dispatch();
    });
    final staleSlot = _cancelledSlots[site];
    if (staleSlot != null && staleSlot.isNotEmpty) {
      _pending.addFirst(ticket);
      staleSlot.removeFirst()();
      if (staleSlot.isEmpty) _cancelledSlots.remove(site);
    } else {
      _pending.add(ticket);
    }
    _dispatch();
    return handle;
  }

  void _dispatch() {
    while (_running < globalLimit) {
      _QueuedRequest? chosen;
      for (final ticket in _pending) {
        if ((_runningBySite[ticket.site] ?? 0) < siteLimit) {
          chosen = ticket;
          break;
        }
      }
      if (chosen == null) return;
      _pending.remove(chosen);
      _running++;
      _runningBySite.update(chosen.site, (count) => count + 1,
          ifAbsent: () => 1);
      chosen.run();
    }
  }
}

final class SourceRequest<T> {
  const SourceRequest._(this.result, this._cancel);

  final Future<T> result;
  final void Function(bool) _cancel;
  void cancel({bool abort = true}) => _cancel(abort);
}

final class SourceRequestCancelled implements Exception {
  const SourceRequestCancelled();
}

final class _QueuedRequest {
  const _QueuedRequest(this.site, this.run);
  final String site;
  final void Function() run;
}
