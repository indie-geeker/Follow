import 'dart:async';

import 'package:flutter/foundation.dart';

/// Tracks whether the server answers at all. The value is true while offline.
///
/// The device's own network state is not enough: a home server is often out of
/// reach while Wi-Fi is fine. Requests report what happened to them, and while
/// offline a small probe looks for the server to come back.
class ServerReachability extends ValueNotifier<bool> {
  ServerReachability({required Future<bool> Function() probe})
    : _probe = probe,
      super(false);

  static const _probeDelays = [
    Duration(seconds: 5),
    Duration(seconds: 10),
    Duration(seconds: 20),
    Duration(seconds: 40),
    Duration(seconds: 60),
  ];

  final Future<bool> Function() _probe;
  Timer? _timer;
  int _attempt = 0;
  int _epoch = 0;
  bool _probing = false;
  bool _disposed = false;

  bool get isOffline => value;

  void markOffline() {
    if (value) return;
    value = true;
    _attempt = 0;
    _schedule();
  }

  void markOnline() {
    _epoch++;
    _timer?.cancel();
    _timer = null;
    value = false;
  }

  /// Checks right away, for example when the app returns to the foreground.
  Future<void> probeNow() async {
    if (!value || _probing) return;
    _timer?.cancel();
    _probing = true;
    final epoch = _epoch;
    var reachable = false;
    try {
      reachable = await _probe();
    } catch (_) {
      // Still unreachable.
    } finally {
      _probing = false;
    }
    if (_disposed || !value) return;
    if (epoch != _epoch) {
      // This answer is about an earlier outage. The check for the current one
      // may have come due meanwhile and been skipped.
      if (!(_timer?.isActive ?? false)) _schedule();
      return;
    }
    if (reachable) {
      markOnline();
    } else {
      _schedule();
    }
  }

  void _schedule() {
    final index = _attempt.clamp(0, _probeDelays.length - 1);
    _attempt++;
    _timer?.cancel();
    _timer = Timer(_probeDelays[index], () => unawaited(probeNow()));
  }

  @override
  void dispose() {
    _disposed = true;
    _epoch++;
    _timer?.cancel();
    super.dispose();
  }
}
