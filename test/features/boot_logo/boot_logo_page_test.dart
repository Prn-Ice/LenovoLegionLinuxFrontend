import 'dart:async';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:legion_frontend/features/boot_logo/models/boot_logo_image.dart';
import 'package:legion_frontend/features/boot_logo/bloc/boot_logo_event.dart';
import 'package:legion_frontend/features/boot_logo/models/boot_logo_snapshot.dart';
import 'package:legion_frontend/features/boot_logo/models/boot_logo_status.dart';
import 'package:legion_frontend/features/boot_logo/providers/boot_logo_provider.dart';
import 'package:legion_frontend/features/boot_logo/repository/boot_logo_repository.dart';
import 'package:legion_frontend/features/boot_logo/view/boot_logo_page.dart';
import 'package:mocktail/mocktail.dart';

class MockBootLogoRepository extends Mock implements BootLogoRepository {}

final class MockPlatformFile extends PlatformFile {
  @override
  Uri get uri => Uri.file('/tmp/logo.png');
  @override
  String get name => 'logo.png';
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class ControlledPicker extends FilePickerPlatform {
  final result = Completer<List<PlatformFile>>();
  @override
  Future<List<PlatformFile>> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) => result.future;
}

void main() {
  for (final scenario in [
    'replacement',
    'selection changed',
    'image replaced at same path',
    'disposed',
    'cancelled',
  ]) {
    testWidgets('apply confirmation handles $scenario', (tester) async {
      final first = MockBootLogoRepository();
      final replacement = MockBootLogoRepository();
      const snapshot = BootLogoSnapshot(
        status: BootLogoStatus(
          isCustomEnabled: false,
          requiredWidth: 0,
          requiredHeight: 0,
        ),
      );
      final image = BootLogoImage(Uint8List(0), 1, 1);
      for (final repository in [first, replacement]) {
        when(() => repository.readImage(any())).thenAnswer((_) async => image);
        when(repository.loadSnapshot).thenAnswer((_) async => snapshot);
        when(() => repository.enableBootLogo(any(), image))
            .thenAnswer((_) async {});
      }
      if (scenario == 'image replaced at same path') {
        when(() => replacement.readImage(any()))
            .thenAnswer((_) async => BootLogoImage(Uint8List(0), 2, 1));
      }
      final container = ProviderContainer.test(
        overrides: [bootLogoRepositoryProvider.overrideWithValue(first)],
      );
      final visible = ValueNotifier(true);
      addTearDown(visible.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: ValueListenableBuilder<bool>(
                valueListenable: visible,
                builder: (_, show, _) =>
                    show ? const BootLogoPage() : const SizedBox(),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      container
          .read(bootLogoBlocProvider.bloc)
          .add(const BootLogoFileSelected('/tmp/logo.png'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Apply Custom Logo'));
      await tester.pumpAndSettle();
      if (scenario == 'disposed') {
        visible.value = false;
        await tester.pumpAndSettle();
      } else if (scenario != 'cancelled') {
        final old = container.read(bootLogoBlocProvider.bloc);
        container.updateOverrides([
          bootLogoRepositoryProvider.overrideWithValue(replacement),
        ]);
        await tester.pumpAndSettle();
        expect(old.isClosed, isTrue);
        container
            .read(bootLogoBlocProvider.bloc)
            .add(
              BootLogoFileSelected(
                scenario == 'selection changed'
                    ? '/tmp/other.png'
                    : '/tmp/logo.png',
              ),
            );
        await tester.pumpAndSettle();
      }
      await tester.tap(
        find.text(scenario == 'cancelled' ? 'Cancel' : 'Apply').last,
      );
      await tester.pumpAndSettle();
      verifyNever(() => first.enableBootLogo(any(), image));
      if (scenario == 'image replaced at same path') {
        verifyNever(
          () => replacement.enableBootLogo(
            '/tmp/logo.png',
            container.read(bootLogoBlocProvider).image!,
          ),
        );
      } else if (scenario == 'replacement') {
        verify(() => replacement.enableBootLogo('/tmp/logo.png', image))
            .called(1);
      } else {
        verifyNever(() => replacement.enableBootLogo(any(), image));
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('clearing a pending selection keeps Apply disabled', (
    tester,
  ) async {
    final repo = MockBootLogoRepository();
    final pending = Completer<BootLogoImage>();
    when(repo.loadSnapshot).thenAnswer(
      (_) async => const BootLogoSnapshot(
        status: BootLogoStatus(
          isCustomEnabled: false,
          requiredWidth: 3,
          requiredHeight: 2,
        ),
      ),
    );
    when(() => repo.readImage('logo.png')).thenAnswer((_) => pending.future);
    final container = ProviderContainer.test(
      overrides: [bootLogoRepositoryProvider.overrideWithValue(repo)],
    );
    final bloc = container.read(bootLogoBlocProvider.bloc);
    bloc.add(const BootLogoFileSelected('logo.png'));
    await tester.pump();
    expect(bloc.state.canApply, isFalse);
    bloc.add(const BootLogoFileSelected(''));
    await tester.pump();
    pending.complete(BootLogoImage(Uint8List(0), 3, 2));
    await tester.pump();
    expect(bloc.state.image, isNull);
    expect(bloc.state.canApply, isFalse);
  });

  testWidgets('picker completion after disposal is ignored', (tester) async {
    final originalPicker = FilePickerPlatform.instance;
    final picker = ControlledPicker();
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = originalPicker);
    final repository = MockBootLogoRepository();
    when(repository.loadSnapshot).thenAnswer(
      (_) async => const BootLogoSnapshot(
        status: BootLogoStatus(
          isCustomEnabled: false,
          requiredWidth: 0,
          requiredHeight: 0,
        ),
      ),
    );
    final container = ProviderContainer.test(
      overrides: [bootLogoRepositoryProvider.overrideWithValue(repository)],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: BootLogoPage())),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Browse...'));
    await tester.pump();
    final bloc = container.read(bootLogoBlocProvider.bloc);
    await tester.pumpWidget(const SizedBox());
    container.dispose();
    expect(bloc.isClosed, isTrue);
    picker.result.complete([MockPlatformFile()]);
    await tester.pumpAndSettle();
    expect(bloc.state.selectedImagePath, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('picker result reaches replacement provider', (tester) async {
    final originalPicker = FilePickerPlatform.instance;
    final picker = ControlledPicker();
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = originalPicker);
    final first = MockBootLogoRepository();
    final replacement = MockBootLogoRepository();
    const snapshot = BootLogoSnapshot(
      status: BootLogoStatus(
        isCustomEnabled: true,
        requiredWidth: 0,
        requiredHeight: 0,
      ),
    );
    for (final repo in [first, replacement]) {
      when(repo.loadSnapshot).thenAnswer((_) async => snapshot);
    }
    when(() => replacement.readImage('/tmp/logo.png'))
        .thenAnswer((_) async => BootLogoImage(Uint8List(0), 1, 1));
    final replacementLoad = Completer<BootLogoSnapshot>();
    when(replacement.loadSnapshot).thenAnswer((_) => replacementLoad.future);
    final container = ProviderContainer.test(
      overrides: [bootLogoRepositoryProvider.overrideWithValue(first)],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: BootLogoPage())),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Browse...'));
    await tester.pump();
    final old = container.read(bootLogoBlocProvider.bloc);
    container.updateOverrides([
      bootLogoRepositoryProvider.overrideWithValue(replacement),
    ]);
    await tester.pump();
    await tester.pump();
    expect(find.text('Browse...'), findsNothing);
    replacementLoad.complete(snapshot);
    await tester.pumpAndSettle();
    expect(old.isClosed, isTrue);
    final file = MockPlatformFile();
    picker.result.complete([file]);
    await tester.pumpAndSettle();
    expect(
      container.read(bootLogoBlocProvider).selectedImagePath,
      '/tmp/logo.png',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('confirmation after page disposal does not restore', (
    tester,
  ) async {
    final repo = MockBootLogoRepository();
    const snapshot = BootLogoSnapshot(
      status: BootLogoStatus(
        isCustomEnabled: true,
        requiredWidth: 0,
        requiredHeight: 0,
      ),
    );
    when(repo.loadSnapshot).thenAnswer((_) async => snapshot);
    when(repo.restoreBootLogo).thenAnswer((_) async {});
    final visible = ValueNotifier(true);
    addTearDown(visible.dispose);
    final container = ProviderContainer.test(
      overrides: [bootLogoRepositoryProvider.overrideWithValue(repo)],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: ValueListenableBuilder<bool>(
              valueListenable: visible,
              builder: (_, show, _) =>
                  show ? const BootLogoPage() : const SizedBox(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Restore Default'));
    await tester.pumpAndSettle();
    visible.value = false;
    await tester.pumpAndSettle();
    await tester.tap(find.text('Restore').last);
    await tester.pumpAndSettle();
    verifyNever(repo.restoreBootLogo);
    expect(tester.takeException(), isNull);
  });

  testWidgets('restore confirmation targets replacement provider', (
    tester,
  ) async {
    final first = MockBootLogoRepository();
    final replacement = MockBootLogoRepository();
    const snapshot = BootLogoSnapshot(
      status: BootLogoStatus(
        isCustomEnabled: true,
        requiredWidth: 0,
        requiredHeight: 0,
      ),
    );
    for (final repository in [first, replacement]) {
      when(repository.loadSnapshot).thenAnswer((_) async => snapshot);
      when(repository.restoreBootLogo).thenAnswer((_) async {});
    }
    final container = ProviderContainer.test(
      overrides: [bootLogoRepositoryProvider.overrideWithValue(first)],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: BootLogoPage())),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Restore Default'));
    await tester.pumpAndSettle();
    final oldBloc = container.read(bootLogoBlocProvider.bloc);
    container.updateOverrides([
      bootLogoRepositoryProvider.overrideWithValue(replacement),
    ]);
    await tester.pumpAndSettle();
    expect(oldBloc.isClosed, isTrue);
    await tester.tap(find.text('Restore').last);
    await tester.pumpAndSettle();
    verifyNever(first.restoreBootLogo);
    verify(replacement.restoreBootLogo).called(1);
    expect(tester.takeException(), isNull);
  });
}
