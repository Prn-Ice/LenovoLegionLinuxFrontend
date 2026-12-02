import 'dart:async';

import 'package:legion_frontend/features/lighting/services/desktop_idle_monitor.dart';

class FakeDesktopIdleMonitor extends DesktopIdleMonitor {
  FakeDesktopIdleMonitor({this.supported = true});

  final bool supported;
  final started = Completer<Duration>();
  void Function(bool)? notify;

  @override
  bool isIdle = false;

  @override
  bool get isWatching => notify != null;

  @override
  Future<bool> get available async => supported;

  @override
  Future<void> watch(Duration timeout, void Function() changed) async {
    void update(bool idle) {
      if (notify != update) return;
      isIdle = idle;
      changed();
    }

    notify = update;
    if (!started.isCompleted) started.complete(timeout);
  }

  @override
  Future<void> stop() async {
    isIdle = false;
    notify = null;
  }
}
