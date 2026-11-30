import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_ce/hive.dart';
import 'package:legion_frontend/core/providers/system_services_provider.dart';
import 'package:legion_frontend/features/analytics/models/sensor_record.dart';
import 'package:legion_frontend/features/analytics/providers/analytics_provider.dart';
import 'package:legion_frontend/features/sensors/bloc/nvidia_telemetry_bloc.dart';
import 'package:legion_frontend/features/sensors/providers/live_sensor_provider.dart';
import 'package:legion_frontend/features/sensors/providers/nvidia_telemetry_provider.dart';
import 'package:legion_frontend/features/sensors/repository/nvidia_telemetry_store.dart';
import 'package:mocktail/mocktail.dart';

class _MockNvidiaTelemetryStore extends Mock implements NvidiaTelemetryStore {}

void main() {
  group('saved live NVIDIA telemetry preference', () {
    late Directory directory;
    late Box<dynamic> preferences;
    late Box<SensorRecord> records;

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('nvidia-telemetry-');
      addTearDown(() => directory.delete(recursive: true));
      addTearDown(Hive.close);
      Hive.init(directory.path);
      if (!Hive.isAdapterRegistered(1)) {
        Hive.registerAdapter(SensorRecordAdapter());
      }
      preferences = await Hive.openBox<dynamic>('preferences');
      records = await Hive.openBox<SensorRecord>('sensor_records');
    });

    test(
      'defaults off, persists opt-in, and keeps sensor Blocs alive',
      () async {
        await preferences.put('appearance', {'themeMode': 'dark'});
        await preferences.put('dashboardHiddenMetrics', ['systemTemperature']);

        final container = ProviderContainer(
          overrides: [
            nvidiaTelemetryStoreProvider.overrideWithValue(
              NvidiaTelemetryStore(preferences),
            ),
            sensorRecordBoxProvider.overrideWithValue(records),
          ],
        );
        final subscription = container.listen(
          nvidiaTelemetryProvider,
          (_, _) {},
        );
        final analyticsSub = container.listen(analyticsBlocProvider, (_, _) {});
        final liveSensorSub = container.listen(
          liveSensorBlocProvider,
          (_, _) {},
        );
        final smi = container.read(nvidiaSmiServiceProvider);
        final analyticsBloc = container.read(analyticsBlocProvider.bloc);
        final liveSensorBloc = container.read(liveSensorBlocProvider.bloc);

        expect(container.read(nvidiaTelemetryProvider).enabled, isFalse);
        expect(smi.isEnabled, isFalse);
        expect(await smi.readSnapshot(), isNull);

        final bloc = container.read(nvidiaTelemetryProvider.bloc);
        final enabledState = bloc.stream.firstWhere((state) => state.enabled);
        bloc.add(const NvidiaTelemetryChanged(true));
        await enabledState;
        await container.pump();

        expect(container.read(nvidiaTelemetryProvider).enabled, isTrue);
        expect(smi.isEnabled, isTrue);
        expect(container.read(nvidiaSmiServiceProvider), same(smi));
        expect(container.read(analyticsBlocProvider.bloc), same(analyticsBloc));
        expect(analyticsBloc.isClosed, isFalse);
        expect(
          container.read(liveSensorBlocProvider.bloc),
          same(liveSensorBloc),
        );
        expect(liveSensorBloc.isClosed, isFalse);

        final closed = bloc.stream.drain<void>();
        liveSensorSub.close();
        analyticsSub.close();
        subscription.close();
        container.dispose();
        await closed;
        expect(bloc.isClosed, isTrue);

        await preferences.close();
        preferences = await Hive.openBox<dynamic>('preferences');
        expect(NvidiaTelemetryStore(preferences).load(), isTrue);
        expect(preferences.get('appearance'), {'themeMode': 'dark'});
        expect(preferences.get('dashboardHiddenMetrics'), [
          'systemTemperature',
        ]);
      },
    );

    test('missing and non-boolean values default to disabled', () async {
      final store = NvidiaTelemetryStore(preferences);
      expect(store.load(), isFalse);
      for (final invalid in ['true', 1, null, const <String>[]]) {
        await preferences.put(NvidiaTelemetryStore.key, invalid);
        expect(store.load(), isFalse);
      }
      await preferences.put(NvidiaTelemetryStore.key, true);
      expect(store.load(), isTrue);
    });

    test(
      'replacing the store recreates the Bloc and updates NvidiaSmiService',
      () async {
        final firstStore = _MockNvidiaTelemetryStore();
        final nextStore = _MockNvidiaTelemetryStore();
        when(firstStore.load).thenReturn(false);
        when(nextStore.load).thenReturn(true);

        final container = ProviderContainer.test(
          overrides: [
            nvidiaTelemetryStoreProvider.overrideWithValue(firstStore),
          ],
        );
        container.listen(nvidiaTelemetryProvider, (_, _) {});
        final firstBloc = container.read(nvidiaTelemetryProvider.bloc);
        final firstSmi = container.read(nvidiaSmiServiceProvider);
        expect(firstSmi.isEnabled, isFalse);

        final firstClosed = firstBloc.stream.drain<void>();
        container.updateOverrides([
          nvidiaTelemetryStoreProvider.overrideWithValue(nextStore),
        ]);
        await container.pump();
        await firstClosed;

        final nextBloc = container.read(nvidiaTelemetryProvider.bloc);
        final nextSmi = container.read(nvidiaSmiServiceProvider);
        expect(nextBloc, isNot(same(firstBloc)));
        expect(firstBloc.isClosed, isTrue);
        expect(firstSmi.isEnabled, isFalse);
        expect(nextSmi, isNot(same(firstSmi)));
        expect(nextSmi.isEnabled, isTrue);
        expect(container.read(nvidiaTelemetryProvider).enabled, isTrue);
      },
    );
  });

  test('defaults off without a store and surfaces storage load errors', () {
    final container = ProviderContainer.test();
    expect(container.read(nvidiaTelemetryProvider).enabled, isFalse);
    expect(container.read(nvidiaSmiServiceProvider).isEnabled, isFalse);

    final store = _MockNvidiaTelemetryStore();
    when(store.load).thenThrow(StateError('unreadable preferences'));
    final bloc = NvidiaTelemetryBloc(store: store);
    addTearDown(bloc.close);
    expect(bloc.state.enabled, isFalse);
    expect(
      bloc.state.errorMessage,
      contains('Live NVIDIA readings remain off so the GPU can sleep.'),
    );
  });

  test('serializes rapid toggles in order', () async {
    final store = _MockNvidiaTelemetryStore();
    when(store.load).thenReturn(false);
    final firstStarted = Completer<void>();
    final releaseFirst = Completer<void>();
    final writes = <bool>[];
    when(() => store.save(any())).thenAnswer((invocation) async {
      final value = invocation.positionalArguments.single as bool;
      writes.add(value);
      if (writes.length == 1) {
        firstStarted.complete();
        await releaseFirst.future;
      }
    });

    final bloc = NvidiaTelemetryBloc(store: store);
    addTearDown(bloc.close);
    bloc.add(const NvidiaTelemetryChanged(true));
    bloc.add(const NvidiaTelemetryChanged(false));
    await firstStarted.future;
    expect(writes, [true]);
    expect(bloc.state.enabled, isFalse);

    final settled = bloc.stream.skip(1).first;
    releaseFirst.complete();
    await settled;
    expect(writes, [true, false]);
    expect(bloc.state.enabled, isFalse);
  });

  test('failed save preserves previous choice and allows retry', () async {
    final store = _MockNvidiaTelemetryStore();
    when(store.load).thenReturn(false);
    when(() => store.save(any())).thenThrow(StateError('disk full'));
    final bloc = NvidiaTelemetryBloc(store: store);
    addTearDown(bloc.close);

    final failed = bloc.stream.firstWhere(
      (state) => state.errorMessage != null,
    );
    bloc.add(const NvidiaTelemetryChanged(true));
    await failed;
    expect(bloc.state.enabled, isFalse);
    expect(
      bloc.state.errorMessage,
      contains('Your previous setting is unchanged'),
    );

    when(() => store.save(any())).thenAnswer((_) async {});
    final saved = bloc.stream.firstWhere((state) => state.enabled);
    bloc.add(const NvidiaTelemetryChanged(true));
    await saved;
    expect(bloc.state.errorMessage, isNull);
  });
}
