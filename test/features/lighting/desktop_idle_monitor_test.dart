import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:legion_frontend/features/lighting/services/desktop_idle_monitor.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'replacing or stopping a watch discards late desktop notifications',
    () async {
      const channel = MethodChannel('io.github.prnice.legion/desktop_idle');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      int? watchId;
      messenger.setMockMethodCallHandler(channel, (call) async {
        watchId = call.arguments['generation'] as int;
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      Future<void> notify(String method, int id) {
        final delivered = Completer<void>();
        messenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(MethodCall(method, id)),
          (_) => delivered.complete(),
        );
        return delivered.future;
      }

      final monitor = DesktopIdleMonitor();
      final changes = <bool>[];
      void record() => changes.add(monitor.isIdle);
      await monitor.watch(const Duration(seconds: 30), record);
      final first = watchId!;
      await notify('idled', first);
      expect(monitor.isIdle, isTrue);

      await monitor.stop();
      await monitor.watch(const Duration(minutes: 5), record);
      final second = watchId!;
      await notify('idled', first);
      expect(monitor.isIdle, isFalse);
      await notify('idled', second);
      await notify('resumed', second);
      await monitor.stop();
      await notify('idled', second);
      expect(monitor.isWatching, isFalse);
      expect(monitor.isIdle, isFalse);
      expect(changes, [true, true, false]);
    },
  );
}
