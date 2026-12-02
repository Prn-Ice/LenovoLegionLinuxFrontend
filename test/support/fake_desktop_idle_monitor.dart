import 'dart:async';

import 'package:legion_frontend/features/lighting/services/desktop_idle_monitor.dart';

class FakeDesktopIdleMonitor extends DesktopIdleMonitor {
  FakeDesktopIdleMonitor({this.supported = true});

  final bool supported;
  final started = Completer<Duration>();
  void Function(bool)? notify;

  @override
  Future<bool> get available async => supported;

  @override
  Future<void> watch(Duration timeout, void Function(bool) changed) async {
    notify = changed;
    if (!started.isCompleted) started.complete(timeout);
  }

  @override
  Future<void> stop() async => notify = null;
}
