import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:legion_frontend/core/services/legion_control_client.dart';
import 'package:legion_frontend/core/services/control_launcher.dart';

import '../../support/helper_process.dart';

void main() {
  late HelperProcessFixture process;
  late ControlLauncher launcher;
  void createFixture({
    Duration startupTimeout = const Duration(seconds: 20),
    Duration stopTimeout = const Duration(seconds: 3),
  }) {
    process = HelperProcessFixture();
    launcher = ControlLauncher(
      executable: '/bundle with spaces/libexec/legion-control-helper',
      startupTimeout: startupTimeout,
      stopTimeout: stopTimeout,
      startProcess: (
        _,
        _, {
        required environment,
        required workingDirectory,
        required includeParentEnvironment,
      }) async => process,
    );
  }

  setUp(() => createFixture());
  tearDown(() => launcher.close());

  test('starts one fixed helper with a host environment and neutral working directory', () async {
    var starts = 0;
    launcher = ControlLauncher(
      executable: '/bundle with spaces/helper',
      environment: const {
        'HOME': '/home/example',
        'DISPLAY': ':1',
        'PATH': '/app/bin',
        'LD_PRELOAD': '/app/code.so',
        'LD_AUDIT': '/app/audit.so',
        'GIO_EXTRA_MODULES': '/app/gio',
        'GIO_MODULE_DIR': '/app/gio',
        'GDK_PIXBUF_MODULE_FILE': '/app/loaders.cache',
        'GDK_PIXBUF_MODULEDIR': '/app/loaders',
        'GSETTINGS_SCHEMA_DIR': '/app/schemas',
        'FONTCONFIG_FILE': '/app/fonts.conf',
        'FONTCONFIG_PATH': '/app/fonts',
        'XDG_DATA_DIRS': '/app/share',
        'GTK_MODULES': 'app-module',
        'PYTHONPATH': '/app/python',
        'DBUS_SYSTEM_BUS_ADDRESS': 'unix:path=/app/bus',
        'APPDIR': '/app',
      },
      startProcess:
          (
            executable,
            arguments, {
            required environment,
            required workingDirectory,
            required includeParentEnvironment,
          }) async {
            starts++;
            expect(executable, '/bundle with spaces/helper');
            expect(arguments, ['--control']);
            expect(workingDirectory, '/');
            expect(includeParentEnvironment, isFalse);
            expect(environment, {
              'HOME': '/home/example',
              'DISPLAY': ':1',
              'PATH':
                  '/run/current-system/sw/bin:/usr/sbin:/usr/bin:/sbin:/bin',
            });
            return process;
          },
    );
    final first = launcher.start();
    final second = launcher.start();
    await process.listening.future;
    process.ready();
    final endpoint = await first;
    expect(await second, same(endpoint));
    expect(endpoint.address, helperTestAddress);
    expect(endpoint.helperPid, 123);
    expect(starts, 1);
  });

  test(
    'waits for acknowledgement even if root readiness arrives first',
    () async {
      final starting = launcher.start();
      await process.listening.future;
      process.ready(acknowledgementFirst: false);
      expect((await starting).unit, helperTestUnit);
    },
  );

  test(
    'rejects the wrong launcher PID before publishing an endpoint',
    () async {
      final rejected = expectLater(
        launcher.start(),
        throwsA(isA<LegionControlSetupException>()),
      );
      await process.listening.future;
      process.line('SNAPSHOT_READY launcher=999 unit=$helperTestUnit');
      await rejected;
      expect(process.signals, [ProcessSignal.sigterm]);
    },
  );

  test('accepts the production session name and its matching socket', () async {
    final unit = helperTestUnit.replaceFirst(
      'bootstrap-probe',
      'control-helper',
    );
    final address = helperTestAddress.replaceFirst(
      'bootstrap-probe',
      'control-helper',
    );
    final starting = launcher.start();
    await process.listening.future;
    process.line('SNAPSHOT_READY launcher=${process.pid} unit=$unit');
    process.line('START_ACKNOWLEDGED');
    process.line(
      'CONTROL_READY helper=123 unit=$unit address=$address bus=:1.23 cli=${Uri.encodeComponent(helperTestCli)}',
    );
    expect((await starting).unit, unit);
  });

  test('reports CLI setup failure and stops the launcher', () async {
    final rejected = expectLater(
      launcher.start(),
      throwsA(
        isA<LegionControlSetupException>().having(
          (error) => error.message,
          'message',
          contains('missing command'),
        ),
      ),
    );
    await process.listening.future;
    process.line('SNAPSHOT_READY launcher=${process.pid} unit=$helperTestUnit');
    process.line(
      'CONTROL_SETUP_ERROR Installed legion_cli is missing command: graphics-mode',
    );
    await rejected;
    expect(process.signals, [ProcessSignal.sigterm]);
  });

  test('rejects an endpoint from another session directory', () async {
    final rejected = expectLater(
      launcher.start(),
      throwsA(isA<LegionControlSetupException>()),
    );
    await process.listening.future;
    process.line('SNAPSHOT_READY launcher=${process.pid} unit=$helperTestUnit');
    process.line('START_ACKNOWLEDGED');
    process.line(
      'CONTROL_READY helper=123 unit=$helperTestUnit address=unix:path=/tmp/other.sock',
    );
    await rejected;
  });

  test(
    'rejects invalid UTF-8 and overlong lines without growing buffers',
    () async {
      for (final bytes in [
        [0xff, 10],
        List.filled(4097, 65),
      ]) {
        final child = HelperProcessFixture();
        final owner = ControlLauncher(
          executable: '/bundle/helper',
          startProcess: (
            _,
            _, {
            required environment,
            required workingDirectory,
            required includeParentEnvironment,
          }) async => child,
        );
        final rejected = expectLater(
          owner.start(),
          throwsA(isA<LegionControlSetupException>()),
        );
        await child.listening.future;
        child.output.add(bytes);
        await rejected;
        await owner.close();
        expect(child.signals, [ProcessSignal.sigterm]);
      }
    },
  );

  test('rejects excessive diagnostics', () async {
    final rejected = expectLater(
      launcher.start(),
      throwsA(isA<LegionControlSetupException>()),
    );
    await process.listening.future;
    process.errors.add(List.filled(8193, 65));
    await rejected;
  });

  test('reports a loader failure before readiness as a setup error', () async {
    final rejected = expectLater(
      launcher.start(),
      throwsA(isA<LegionControlSetupException>()),
    );
    await process.listening.future;
    process.errors.add(utf8.encode('Missing host helper library'));
    process.finish(127);
    await rejected;
  });
  test('reports denial after draining final stderr', () async {
    final rejected = expectLater(
      launcher.start(),
      throwsA(isA<LegionControlPermissionDeniedException>()),
    );
    await process.listening.future;
    process.errors.add(
      utf8.encode(
        'GDBus.Error:org.freedesktop.DBus.Error.AccessDenied: denied',
      ),
    );
    process.finish(1);
    await rejected;
  });

  for (final acknowledged in [false, true]) {
    test(
      'startup denial retry requires no start acknowledgement ($acknowledged)',
      () async {
        LegionControlException? failure;
        final starting = launcher.start().catchError((Object error) {
          failure = error as LegionControlException;
          throw error;
        });
        final rejected = expectLater(
          starting,
          throwsA(isA<LegionControlPermissionDeniedException>()),
        );
        await process.listening.future;
        process.line(
          'SNAPSHOT_READY launcher=${process.pid} unit=$helperTestUnit',
        );
        if (acknowledged) process.line('START_ACKNOWLEDGED');
        process.errors.add(
          utf8.encode(
            'GDBus.Error:org.freedesktop.DBus.Error.AccessDenied: denied',
          ),
        );
        process.finish(1);
        await rejected;
        expect(failure is LegionControlStartupDeniedException, !acknowledged);
      },
    );
  }

  test(
    'drains a late start acknowledgement before allowing approval retry',
    () async {
      LegionControlException? failure;
      final starting = launcher.start().catchError((Object error) {
        failure = error as LegionControlException;
        throw error;
      });
      final rejected = expectLater(
        starting,
        throwsA(isA<LegionControlPermissionDeniedException>()),
      );
      await process.listening.future;
      process.line(
        'SNAPSHOT_READY launcher=${process.pid} unit=$helperTestUnit',
      );
      process.errors.add(
        utf8.encode(
          'GDBus.Error:org.freedesktop.DBus.Error.AccessDenied: denied',
        ),
      );
      unawaited(process.errors.close());
      process.exit.complete(1);
      await Future<void>.delayed(Duration.zero);
      expect(failure, isNull);
      process.line('START_ACKNOWLEDGED');
      await process.output.close();
      await rejected;
      expect(failure, isNot(isA<LegionControlStartupDeniedException>()));
    },
  );

  test('closing while spawn is pending stops the late child', () async {
    final spawned = Completer<Process>();
    launcher = ControlLauncher(
      executable: '/bundle/helper',
      startProcess: (
        _,
        _, {
        required environment,
        required workingDirectory,
        required includeParentEnvironment,
      }) => spawned.future,
    );
    final rejected = expectLater(
      launcher.start(),
      throwsA(isA<LegionControlUnavailableException>()),
    );
    await launcher.close();
    await rejected;
    spawned.complete(process);
    await process.exitCode;
    await launcher.close();
    expect(process.signals, [ProcessSignal.sigterm]);
  });

  test(
    'startup timeout stops the process and rejects late readiness',
    () async {
      createFixture(startupTimeout: Duration.zero);
      final rejected = expectLater(
        launcher.start(),
        throwsA(isA<LegionControlTimeoutException>()),
      );
      await rejected;
      expect(process.signals, [ProcessSignal.sigterm]);
    },
  );

  test(
    'shutdown escalates to SIGKILL when the child ignores SIGTERM',
    () async {
      createFixture(stopTimeout: Duration.zero);
      process.ignoreTerm = true;
      final ready = launcher.start();
      await process.listening.future;
      process.ready();
      await ready;
      final closing = launcher.close();
      await closing;
      expect(process.signals, [ProcessSignal.sigterm, ProcessSignal.sigkill]);
    },
  );

  test(
    'a missing helper produces setup guidance and blocks retry in that session',
    () async {
      launcher = ControlLauncher(
        executable: '/missing/helper',
        startProcess:
            (
              _,
              _, {
              required environment,
              required workingDirectory,
              required includeParentEnvironment,
            }) async => throw const ProcessException(
              '/missing/helper',
              [],
              'not found',
              2,
            ),
      );
      await expectLater(
        launcher.start(),
        throwsA(isA<LegionControlSetupException>()),
      );
      await expectLater(
        launcher.start(),
        throwsA(isA<LegionControlUnavailableException>()),
      );
    },
  );

  test(
    'clean idle expiration completes ended with session expired exception',
    () async {
      final started = launcher.start();
      await process.listening.future;
      process.ready();
      await started;

      process.line('CONTROL_IDLE_EXPIRED');
      process.finish(0);

      await expectLater(
        launcher.ended,
        completion(isA<LegionControlSessionExpiredException>()),
      );
    },
  );

  test(
    'trailing idle expiration after exit completes before stdout closes',
    () async {
      final started = launcher.start();
      await process.listening.future;
      process.ready();
      await started;

      unawaited(process.errors.close());
      process.exit.complete(0);
      await Future<void>.delayed(Duration.zero);
      process.line('CONTROL_IDLE_EXPIRED');
      await process.output.close();

      await expectLater(
        launcher.ended,
        completion(isA<LegionControlSessionExpiredException>()),
      );
    },
  );

  test(
    'exit zero without idle expiration remains permanently unavailable',
    () async {
      final started = launcher.start();
      await process.listening.future;
      process.ready();
      await started;

      process.finish(0);

      final ended = await launcher.ended;
      expect(ended, isA<LegionControlUnavailableException>());
      expect(ended, isNot(isA<LegionControlSessionExpiredException>()));
    },
  );

  test(
    'idle expiration with non-zero exit or stderr remains unavailable',
    () async {
      for (final scenario in [
        (exitCode: 1, stderr: ''),
        (exitCode: 0, stderr: 'stopped externally'),
      ]) {
        createFixture();
        final started = launcher.start();
        await process.listening.future;
        process.ready();
        await started;

        process.line('CONTROL_IDLE_EXPIRED');
        if (scenario.stderr.isNotEmpty) {
          process.errors.add(utf8.encode(scenario.stderr));
        }
        process.finish(scenario.exitCode);

        final ended = await launcher.ended;
        expect(ended, isA<LegionControlUnavailableException>());
        expect(ended, isNot(isA<LegionControlSessionExpiredException>()));
        await launcher.close();
      }
    },
  );

  test(
    'rejects unexpected idle expiration messages as setup failures',
    () async {
      // Before readiness.
      final beforeReady = expectLater(
        launcher.start(),
        throwsA(isA<LegionControlSetupException>()),
      );
      await process.listening.future;
      process.line('SNAPSHOT_READY launcher=${process.pid} unit=$helperTestUnit');
      process.line('CONTROL_IDLE_EXPIRED');
      await beforeReady;
      expect(process.signals, [ProcessSignal.sigterm]);
      await launcher.close();

      // Repeated after readiness.
      createFixture();
      final started = launcher.start();
      await process.listening.future;
      process.ready();
      await started;
      process.line('CONTROL_IDLE_EXPIRED');
      process.line('CONTROL_IDLE_EXPIRED');
      await expectLater(
        launcher.ended,
        completion(isA<LegionControlSetupException>()),
      );
      await launcher.close();

      // Package-power session.
      final powerProcess = HelperProcessFixture();
      final powerLauncher = ControlLauncher(
        executable: '/bundle/helper',
        session: HelperSession.packagePower,
        startProcess: (
          _,
          _, {
          required environment,
          required workingDirectory,
          required includeParentEnvironment,
        }) async => powerProcess,
      );
      addTearDown(powerLauncher.close);
      final powerStart = powerLauncher.start();
      await powerProcess.listening.future;
      powerProcess.line(
        'SNAPSHOT_READY launcher=${powerProcess.pid} unit=$helperTestUnit',
      );
      powerProcess.line('START_ACKNOWLEDGED');
      powerProcess.line(
        'CONTROL_READY helper=123 unit=$helperTestUnit address=$helperTestAddress bus=:1.23',
      );
      await powerStart;
      powerProcess.line('CONTROL_IDLE_EXPIRED');
      await expectLater(
        powerLauncher.ended,
        completion(isA<LegionControlSetupException>()),
      );
    },
  );
}
