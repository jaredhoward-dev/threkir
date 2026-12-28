import 'dart:async';

import 'package:flutter/widgets.dart';

/// Changes that arrive together are read together.
const kChangeSettle = Duration(milliseconds: 250);

/// Reads what realtime said has changed: at once for the first change, then at
/// most once in each [gap] however many follow, one read at a time, and only
/// while the page can be seen. Changes that arrive meanwhile are one read when
/// it can (decisions § 3497).
class ChangeReads with WidgetsBindingObserver {
  ChangeReads({required this.read, this.gap = Duration.zero}) {
    WidgetsBinding.instance.addObserver(this);
  }

  /// Must not throw or hang.
  final Future<void> Function() read;
  final Duration gap;

  bool _changed = false;
  bool _reading = false;
  bool _covered = false;
  bool _closed = false;
  Timer? _settle;
  Timer? _rest;

  /// A change has not been read yet.
  bool get waiting => _changed;

  void changed() {
    _changed = true;
    _arm();
  }

  /// Another screen is open over the page.
  set covered(bool value) {
    _covered = value;
    _arm();
  }

  bool get _visible {
    final s = WidgetsBinding.instance.lifecycleState;
    return !_covered &&
        (s == null ||
            s == AppLifecycleState.resumed ||
            s == AppLifecycleState.inactive);
  }

  void _arm() {
    if (_closed || !_visible) {
      _settle?.cancel();
      _settle = null;
      return;
    }
    if (!_changed || _reading || _rest != null || _settle != null) return;
    _settle = Timer(kChangeSettle, _beat);
  }

  Future<void> _beat() async {
    _settle = null;
    _changed = false;
    _reading = true;
    if (gap > Duration.zero) {
      _rest = Timer(gap, () {
        _rest = null;
        _arm();
      });
    }
    try {
      await read();
    } finally {
      _reading = false;
      _arm();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _arm();

  void dispose() {
    _closed = true;
    _settle?.cancel();
    _rest?.cancel();
    WidgetsBinding.instance.removeObserver(this);
  }
}
