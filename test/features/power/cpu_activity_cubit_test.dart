import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:legion_frontend/core/services/cpu_activity_service.dart';
import 'package:legion_frontend/features/power/bloc/cpu_activity_cubit.dart';
import 'package:mocktail/mocktail.dart';

class _Service extends Mock implements CpuActivityService {}

void main() {
  testWidgets('polling retries after failure and stops when Power closes', (
    tester,
  ) async {
    final service = _Service();
    final cubit = CpuActivityCubit(service);
    final pending = Completer<CpuActivity?>();
    when(service.sample).thenAnswer((_) => pending.future);
    final first = cubit.refresh();
    await cubit.refresh();
    verify(service.sample).called(1);
    pending.completeError(const FormatException('Unreadable CPU counters'));
    await first;
    expect(cubit.state.hasError, isTrue);

    const idle = CpuActivity(busyPercent: 0, processes: []);
    when(service.sample).thenAnswer((_) async => idle);
    await tester.pump(const Duration(seconds: 3));
    expect(cubit.state.requireValue, idle);

    final last = Completer<CpuActivity?>();
    when(service.sample).thenAnswer((_) => last.future);
    final refresh = cubit.refresh();
    await cubit.close();
    last.complete(null);
    await refresh;
    clearInteractions(service);
    await tester.pump(const Duration(seconds: 6));
    verifyNever(service.sample);
  });
}
