import 'dart:io';
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:legion_frontend/core/models/control_capabilities.dart';
import 'package:legion_frontend/core/models/control_selectors.dart';
import 'package:legion_frontend/core/services/legion_control_client.dart';
import 'package:legion_frontend/core/services/control_launcher.dart';
import 'package:legion_frontend/core/services/helper_control_transport.dart';

import '../../support/helper_process.dart';

class _Peer extends LegionControlTransport {
  final calls = <String>[];
  var closes = 0;
  var version = 1;
  Object? metadataFailure;
  Completer<void>? pendingCall;
  Completer<void>? callStarted;
  Completer<void>? pendingClose;
  Object? closeFailure;
  @override
  Future<ControlCapabilities> getCapabilities() async {
    calls.add('metadata');
    if (metadataFailure != null) throw metadataFailure!;
    return ControlCapabilities(
      protocolVersion: version,
      supported: const [ControlCapability.interactiveControl],
    );
  }

  @override
  Future<void> authorize() async {
    calls.add('authorize');
  }

  @override
  Future<void> call(String method, List<Object> arguments) async {
    calls.add(method);
    if (callStarted != null && !callStarted!.isCompleted) {
      callStarted!.complete();
    }
    if (pendingCall != null) {
      await pendingCall!.future;
    }
  }

  @override
  Future<void> close() async {
    closes++;
    if (pendingClose != null) {
      await pendingClose!.future;
    }
    if (closeFailure != null) throw closeFailure!;
  }
}

void main() {
  late HelperProcessFixture process;
  late ControlLauncher launcher;
  late _Peer peer;
  late LegionControlClient client;
  var connections = 0;
  setUp(() {
    process = HelperProcessFixture();
    peer = _Peer();
    connections = 0;
    launcher = ControlLauncher(
      executable: '/bundle/helper',
      startProcess: (
        _,
        _, {
        required environment,
        required workingDirectory,
        required includeParentEnvironment,
      }) async => process,
    );
    client = LegionControlClient(
      transport: HelperControlTransport(
        createLauncher: () => launcher,
        resolveCliPath: () async => helperTestCli,
        connect: (endpoint) {
          connections++;
          expect(endpoint.address, helperTestAddress);
          return peer;
        },
      ),
    );
  });
  tearDown(() => client.close());

  test('missing bundled helper reports setup failure without connecting or writing', () async {
    var starts = 0;
    client = LegionControlClient(
      transport: HelperControlTransport(
        resolveCliPath: () async => helperTestCli,
        createLauncher: () => ControlLauncher(
          executable: '/bundle/libexec/legion-control-helper',
          startProcess:
              (
                executable,
                arguments, {
                required environment,
                required workingDirectory,
                required includeParentEnvironment,
              }) async {
                starts++;
                throw ProcessException(executable, arguments, 'No such file');
              },
        ),
        connect: (_) {
          connections++;
          return peer;
        },
      ),
    );
    await expectLater(
      client.setToggle(ControlToggle.batteryConservation, true),
      throwsA(
        isA<ControlHelperSetupException>().having(
          (error) => error.message,
          'recovery',
          contains('Reinstall a complete app build'),
        ),
      ),
    );
    expect(starts, 1);
    expect(connections, 0);
    expect(peer.calls, isEmpty);
  });

  for (final closeDuringRetry in [false, true]) {
    test(
      closeDuringRetry
          ? 'disposal during approval retry prevents a late helper launch'
          : 'denied startup allows a fresh explicit approval and typed write',
      () async {
        final retry = HelperProcessFixture();
        final retryPath = Completer<String>();
        final discoveringRetry = Completer<void>();
        var discoveries = 0;
        var starts = 0;
        client = LegionControlClient(
          transport: HelperControlTransport(
            resolveCliPath: () async {
              if (++discoveries == 1) return helperTestCli;
              discoveringRetry.complete();
              return retryPath.future;
            },
            createLauncher: () => ControlLauncher(
              executable: '/bundle/helper',
              startProcess: (
                _,
                _, {
                required environment,
                required workingDirectory,
                required includeParentEnvironment,
              }) async => ++starts == 1 ? process : retry,
            ),
            connect: (_) {
              connections++;
              return peer;
            },
          ),
        );
        final denied = expectLater(
          Future.wait([
            client.setToggle(ControlToggle.batteryConservation, true),
            client.setToggle(ControlToggle.rapidCharging, false),
          ]),
          throwsA(isA<LegionControlStartupDeniedException>()),
        );
        await process.listening.future;
        process.line(
          'SNAPSHOT_READY launcher=${process.pid} unit=$helperTestUnit',
        );
        process.errors.add(
          utf8.encode(
            'GDBus.Error:org.freedesktop.DBus.Error.AccessDenied: cancelled',
          ),
        );
        process.finish(1);
        await denied;
        expect(starts, 1);
        expect(connections, 0);
        expect(peer.calls, isEmpty);

        final writing = Future.wait([
          client.setToggle(ControlToggle.batteryConservation, true),
          client.setToggle(ControlToggle.rapidCharging, false),
        ]);
        if (closeDuringRetry) {
          final rejected = expectLater(
            writing,
            throwsA(isA<LegionControlUnavailableException>()),
          );
          await discoveringRetry.future;
          await client.close();
          retryPath.complete(helperTestCli);
          await rejected;
          await Future<void>.delayed(Duration.zero);
          expect(starts, 1);
          expect(connections, 0);
          expect(peer.calls, isEmpty);
          return;
        }
        retryPath.complete(helperTestCli);
        await retry.listening.future;
        expect(starts, 2);
        retry.ready();
        await writing;
        expect(connections, 1);
        expect(peer.calls, ['metadata', 'authorize', 'SetToggle', 'SetToggle']);
        await client.close();
        expect(retry.signals, [ProcessSignal.sigterm]);
        expect(peer.closes, 1);
      },
    );
  }

  test(
    'CLI mismatch closes startup before creating or authorizing a peer',
    () async {
      client = LegionControlClient(
        transport: HelperControlTransport(
          createLauncher: () => launcher,
          resolveCliPath: () async => '/other/version/legion_cli',
          connect: (_) {
            connections++;
            return peer;
          },
        ),
      );
      final rejected = expectLater(
        client.getCapabilities(),
        throwsA(isA<ControlHelperSetupException>()),
      );
      await process.listening.future;
      process.ready();
      await rejected;
      expect(connections, 0);
      expect(peer.calls, isEmpty);
      expect(process.signals, [ProcessSignal.sigterm]);
    },
  );

  test('closing during CLI discovery prevents late helper startup', () async {
    final path = Completer<String>();
    var starts = 0;
    final owner = ControlLauncher(
      executable: "/bundle/helper",
      startProcess:
          (
            _,
            _, {
            required environment,
            required workingDirectory,
            required includeParentEnvironment,
          }) async {
            starts++;
            return process;
          },
    );
    client = LegionControlClient(
      transport: HelperControlTransport(
        createLauncher: () => owner,
        resolveCliPath: () => path.future,
        connect: (_) => peer,
      ),
    );
    final rejected = expectLater(
      client.getCapabilities(),
      throwsA(isA<LegionControlUnavailableException>()),
    );
    await client.close();
    await rejected;
    path.complete(helperTestCli);
    await Future<void>.delayed(Duration.zero);
    expect(starts, 0);
    expect(peer.calls, isEmpty);
  });
  test('starts one launcher before metadata and typed writes', () async {
    final writing = Future.wait([
      client.setToggle(ControlToggle.batteryConservation, true),
      client.setToggle(ControlToggle.rapidCharging, false),
    ]);
    await process.listening.future;
    expect(connections, 0);
    process.ready();
    await writing;
    expect(connections, 1);
    expect(peer.calls, ['metadata', 'authorize', 'SetToggle', 'SetToggle']);
    await client.close();
    expect(process.signals, [ProcessSignal.sigterm]);
    expect(peer.closes, 1);
  });

  test('closing before readiness prevents creating a peer', () async {
    final rejected = expectLater(
      client.setToggle(ControlToggle.batteryConservation, true),
      throwsA(isA<LegionControlUnavailableException>()),
    );
    await process.listening.future;
    await client.close();
    await rejected;
    expect(connections, 0);
    expect(process.signals, [ProcessSignal.sigterm]);
  });

  test('helper exit after readiness closes the existing peer', () async {
    final metadata = client.getCapabilities();
    await process.listening.future;
    process.ready();
    await metadata;
    process.finish(1);
    await launcher.ended;
    await Future<void>.delayed(Duration.zero);
    await expectLater(
      client.setToggle(ControlToggle.batteryConservation, true),
      throwsA(isA<LegionControlUnavailableException>()),
    );
    expect(peer.closes, 1);
    expect(peer.calls, ['metadata']);
  });

  test(
    'incompatible helper protocol stops the child before authorization',
    () async {
      peer.version = 2;
      final rejected = expectLater(
        client.setToggle(ControlToggle.batteryConservation, true),
        throwsA(isA<LegionControlSetupException>()),
      );
      await process.listening.future;
      process.ready();
      await rejected;
      expect(peer.calls, ['metadata']);
      expect(peer.closes, 1);
      expect(process.signals, [ProcessSignal.sigterm]);
    },
  );

  test('metadata failure closes both owned resources', () async {
    peer.metadataFailure = const LegionControlUnavailableException(
      'connection failed',
    );
    final rejected = expectLater(
      client.getCapabilities(),
      throwsA(isA<LegionControlUnavailableException>()),
    );
    await process.listening.future;
    process.ready();
    await rejected;
    expect(peer.closes, 1);
    expect(process.signals, [ProcessSignal.sigterm]);
  });

  test('supervises a real ordinary-user child that ignores SIGTERM', () async {
    Process? child;
    final owner = ControlLauncher(
      executable: '/bundle/helper',
      stopTimeout: const Duration(milliseconds: 50),
      startProcess:
          (
            _,
            _, {
            required environment,
            required workingDirectory,
            required includeParentEnvironment,
          }) async {
            return child = await Process.start(
              '/bin/sh',
              [File('test/fixtures/helper_launcher.sh').absolute.path],
              environment: environment,
              workingDirectory: workingDirectory,
              includeParentEnvironment: includeParentEnvironment,
            );
          },
    );
    addTearDown(owner.close);
    final endpoint = await owner.start();
    expect(endpoint.unit, helperTestUnit);
    await owner.close();
    expect(await child!.exitCode, -ProcessSignal.sigkill.signalNumber);
  });

  test(
    'clean idle expiration closes the expired peer and allows a fresh session',
    () async {
      final firstProcess = HelperProcessFixture();
      final secondProcess = HelperProcessFixture();
      final firstPeer = _Peer();
      final secondPeer = _Peer();
      var starts = 0;
      var connections = 0;
      final firstLauncher = ControlLauncher(
        executable: '/bundle/helper',
        startProcess: (
          _,
          _, {
          required environment,
          required workingDirectory,
          required includeParentEnvironment,
        }) async {
          starts++;
          return firstProcess;
        },
      );
      final secondLauncher = ControlLauncher(
        executable: '/bundle/helper',
        startProcess: (
          _,
          _, {
          required environment,
          required workingDirectory,
          required includeParentEnvironment,
        }) async {
          starts++;
          return secondProcess;
        },
      );
      client = LegionControlClient(
        transport: HelperControlTransport(
          createLauncher: () => starts == 0 ? firstLauncher : secondLauncher,
          resolveCliPath: () async => helperTestCli,
          connect: (_) {
            connections++;
            return connections == 1 ? firstPeer : secondPeer;
          },
        ),
      );

      final firstWrite = client.setToggle(
        ControlToggle.batteryConservation,
        true,
      );
      await firstProcess.listening.future;
      firstProcess.ready();
      await firstWrite;
      expect(firstPeer.calls, ['metadata', 'authorize', 'SetToggle']);

      firstProcess.line('CONTROL_IDLE_EXPIRED');
      firstProcess.finish(0);
      await firstLauncher.ended;
      await Future<void>.delayed(Duration.zero);
      expect(firstPeer.closes, 1);

      final secondWrites = Future.wait([
        client.setToggle(ControlToggle.batteryConservation, false),
        client.setToggle(ControlToggle.rapidCharging, true),
      ]);
      await secondProcess.listening.future;
      secondProcess.ready();
      await secondWrites;

      expect(starts, 2);
      expect(connections, 2);
      expect(secondPeer.calls, [
        'metadata',
        'authorize',
        'SetToggle',
        'SetToggle',
      ]);
    },
  );

  test(
    'replacement helper waits until expired peer cleanup completes',
    () async {
      final firstProcess = HelperProcessFixture();
      final secondProcess = HelperProcessFixture();
      final firstPeer = _Peer()..pendingClose = Completer<void>();
      final secondPeer = _Peer();
      var starts = 0;
      var connections = 0;
      final firstLauncher = ControlLauncher(
        executable: '/bundle/helper',
        startProcess: (
          _,
          _, {
          required environment,
          required workingDirectory,
          required includeParentEnvironment,
        }) async {
          starts++;
          return firstProcess;
        },
      );
      final secondLauncher = ControlLauncher(
        executable: '/bundle/helper',
        startProcess: (
          _,
          _, {
          required environment,
          required workingDirectory,
          required includeParentEnvironment,
        }) async {
          starts++;
          return secondProcess;
        },
      );
      client = LegionControlClient(
        transport: HelperControlTransport(
          createLauncher: () => starts == 0 ? firstLauncher : secondLauncher,
          resolveCliPath: () async => helperTestCli,
          connect: (_) {
            connections++;
            return connections == 1 ? firstPeer : secondPeer;
          },
        ),
      );

      final firstWrite = client.setToggle(
        ControlToggle.batteryConservation,
        true,
      );
      await firstProcess.listening.future;
      firstProcess.ready();
      await firstWrite;

      firstProcess.line('CONTROL_IDLE_EXPIRED');
      firstProcess.finish(0);
      await firstLauncher.ended;
      await Future<void>.delayed(Duration.zero);

      final secondWrite = client.setToggle(
        ControlToggle.batteryConservation,
        false,
      );
      await Future<void>.delayed(Duration.zero);
      expect(starts, 1);
      expect(connections, 1);

      firstPeer.pendingClose!.complete();
      await secondProcess.listening.future;
      secondProcess.ready();
      await secondWrite;

      expect(starts, 2);
      expect(connections, 2);
      expect(secondPeer.calls, ['metadata', 'authorize', 'SetToggle']);
    },
  );

  test(
    'failed expired peer cleanup permanently closes control access',
    () async {
      final firstProcess = HelperProcessFixture();
      final firstPeer = _Peer()..closeFailure = StateError('close failed');
      var starts = 0;
      var connections = 0;
      final firstLauncher = ControlLauncher(
        executable: '/bundle/helper',
        startProcess: (
          _,
          _, {
          required environment,
          required workingDirectory,
          required includeParentEnvironment,
        }) async {
          starts++;
          return firstProcess;
        },
      );
      client = LegionControlClient(
        transport: HelperControlTransport(
          createLauncher: () => firstLauncher,
          resolveCliPath: () async => helperTestCli,
          connect: (_) {
            connections++;
            return firstPeer;
          },
        ),
      );

      final firstWrite = client.setToggle(
        ControlToggle.batteryConservation,
        true,
      );
      await firstProcess.listening.future;
      firstProcess.ready();
      await firstWrite;

      firstProcess.line('CONTROL_IDLE_EXPIRED');
      firstProcess.finish(0);
      await firstLauncher.ended;
      await Future<void>.delayed(Duration.zero);

      await expectLater(
        client.setToggle(ControlToggle.batteryConservation, false),
        throwsA(isA<LegionControlUnavailableException>()),
      );
      expect(starts, 1);
      expect(connections, 1);
    },
  );

  test(
    'closing during expired session cleanup prevents a replacement helper',
    () async {
      final firstProcess = HelperProcessFixture();
      final firstPeer = _Peer()..pendingClose = Completer<void>();
      var starts = 0;
      var connections = 0;
      final firstLauncher = ControlLauncher(
        executable: '/bundle/helper',
        startProcess: (
          _,
          _, {
          required environment,
          required workingDirectory,
          required includeParentEnvironment,
        }) async {
          starts++;
          return firstProcess;
        },
      );
      client = LegionControlClient(
        transport: HelperControlTransport(
          createLauncher: () => firstLauncher,
          resolveCliPath: () async => helperTestCli,
          connect: (_) {
            connections++;
            return firstPeer;
          },
        ),
      );

      final firstWrite = client.setToggle(
        ControlToggle.batteryConservation,
        true,
      );
      await firstProcess.listening.future;
      firstProcess.ready();
      await firstWrite;

      firstProcess.line('CONTROL_IDLE_EXPIRED');
      firstProcess.finish(0);
      await firstLauncher.ended;
      await Future<void>.delayed(Duration.zero);

      final rejected = expectLater(
        client.setToggle(ControlToggle.batteryConservation, false),
        throwsA(isA<LegionControlUnavailableException>()),
      );
      await Future<void>.delayed(Duration.zero);

      var closeDone = false;
      final closing = client.close().then((_) {
        closeDone = true;
      });
      await Future<void>.delayed(Duration.zero);
      expect(closeDone, isFalse);
      expect(starts, 1);

      firstPeer.pendingClose!.complete();
      await closing;
      await rejected;
      expect(starts, 1);
      expect(connections, 1);
    },
  );

  test(
    'denied startup after idle expiration can still be retried',
    () async {
      final processes = [
        HelperProcessFixture(),
        HelperProcessFixture(),
        HelperProcessFixture(),
      ];
      final peers = [_Peer(), _Peer()];
      var starts = 0;
      var connections = 0;
      late ControlLauncher firstLauncher;
      client = LegionControlClient(
        transport: HelperControlTransport(
          createLauncher: () {
            final process = processes[starts++];
            final created = ControlLauncher(
              executable: '/bundle/helper',
              startProcess: (
                _,
                _, {
                required environment,
                required workingDirectory,
                required includeParentEnvironment,
              }) async => process,
            );
            if (starts == 1) firstLauncher = created;
            return created;
          },
          resolveCliPath: () async => helperTestCli,
          connect: (_) => peers[connections++],
        ),
      );

      final firstWrite = client.setToggle(
        ControlToggle.batteryConservation,
        true,
      );
      await processes[0].listening.future;
      processes[0].ready();
      await firstWrite;

      processes[0].line('CONTROL_IDLE_EXPIRED');
      processes[0].finish(0);
      await firstLauncher.ended;
      await Future<void>.delayed(Duration.zero);

      final denied = expectLater(
        client.setToggle(ControlToggle.batteryConservation, false),
        throwsA(isA<LegionControlStartupDeniedException>()),
      );
      await processes[1].listening.future;
      processes[1].line(
        'SNAPSHOT_READY launcher=${processes[1].pid} unit=$helperTestUnit',
      );
      processes[1].errors.add(
        utf8.encode(
          'GDBus.Error:org.freedesktop.DBus.Error.AccessDenied: cancelled',
        ),
      );
      processes[1].finish(1);
      await denied;

      final retryWrite = client.setToggle(
        ControlToggle.batteryConservation,
        false,
      );
      await processes[2].listening.future;
      processes[2].ready();
      await retryWrite;

      expect(starts, 3);
      expect(connections, 2);
      expect(peers[1].calls, ['metadata', 'authorize', 'SetToggle']);
    },
  );

  test(
    'in-flight write racing with idle expiration fails cleanly and allows retry',
    () async {
      final firstProcess = HelperProcessFixture();
      final secondProcess = HelperProcessFixture();
      final firstPeer = _Peer();
      final secondPeer = _Peer();
      var starts = 0;
      var connections = 0;
      final firstLauncher = ControlLauncher(
        executable: '/bundle/helper',
        startProcess: (
          _,
          _, {
          required environment,
          required workingDirectory,
          required includeParentEnvironment,
        }) async {
          starts++;
          return firstProcess;
        },
      );
      final secondLauncher = ControlLauncher(
        executable: '/bundle/helper',
        startProcess: (
          _,
          _, {
          required environment,
          required workingDirectory,
          required includeParentEnvironment,
        }) async {
          starts++;
          return secondProcess;
        },
      );
      client = LegionControlClient(
        transport: HelperControlTransport(
          createLauncher: () => starts == 0 ? firstLauncher : secondLauncher,
          resolveCliPath: () async => helperTestCli,
          connect: (_) {
            connections++;
            return connections == 1 ? firstPeer : secondPeer;
          },
        ),
      );

      final firstWrite = client.setToggle(
        ControlToggle.batteryConservation,
        true,
      );
      await firstProcess.listening.future;
      firstProcess.ready();
      await firstWrite;

      firstPeer.callStarted = Completer<void>();
      firstPeer.pendingCall = Completer<void>();
      final racingWrite = expectLater(
        client.setToggle(ControlToggle.batteryConservation, false),
        throwsA(isA<LegionControlSessionExpiredException>()),
      );
      await firstPeer.callStarted!.future;

      firstProcess.line('CONTROL_IDLE_EXPIRED');
      firstProcess.finish(0);
      await firstLauncher.ended;
      await Future<void>.delayed(Duration.zero);
      expect(firstPeer.closes, 1);

      firstPeer.pendingCall!.completeError(
        const LegionControlUnavailableException('socket closed'),
      );
      await racingWrite;
      expect(starts, 1);

      final retryWrite = client.setToggle(
        ControlToggle.batteryConservation,
        false,
      );
      await secondProcess.listening.future;
      secondProcess.ready();
      await retryWrite;

      expect(starts, 2);
      expect(connections, 2);
      expect(secondPeer.calls, ['metadata', 'authorize', 'SetToggle']);
    },
  );

  test(
    'unexpected exit zero without idle signal still closes permanently',
    () async {
      final metadata = client.getCapabilities();
      await process.listening.future;
      process.ready();
      await metadata;

      process.finish(0);
      await launcher.ended;
      await Future<void>.delayed(Duration.zero);

      final rejected = expectLater(
        client.setToggle(ControlToggle.batteryConservation, true),
        throwsA(
          isA<LegionControlUnavailableException>().having(
            (error) => error,
            'not idle expired',
            isNot(isA<LegionControlSessionExpiredException>()),
          ),
        ),
      );
      await rejected;
      expect(peer.closes, 1);
    },
  );
}
