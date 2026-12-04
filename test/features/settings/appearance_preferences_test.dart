import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_ce/hive.dart';
import 'package:legion_frontend/core/theme/legion_accent.dart';
import 'package:legion_frontend/features/settings/bloc/settings_bloc.dart';
import 'package:legion_frontend/features/settings/bloc/settings_event.dart';
import 'package:legion_frontend/features/settings/bloc/settings_state.dart';
import 'package:legion_frontend/features/settings/models/appearance_theme.dart';
import 'package:legion_frontend/features/settings/models/fan_visual_style.dart';
import 'package:legion_frontend/features/settings/repository/appearance_store.dart';
import 'package:legion_frontend/features/settings/providers/settings_provider.dart';
import 'package:mocktail/mocktail.dart';
import 'package:yaru/yaru.dart';

class MockStore extends Mock implements AppearanceStore {}

void main() {
  setUpAll(() => registerFallbackValue(SettingsState.initial()));

  group('Hive appearance preferences', () {
    late Directory directory;
    late Box<dynamic> box;

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('appearance-');
      addTearDown(() => directory.delete(recursive: true));
      addTearDown(Hive.close);
      Hive.init(directory.path);
      box = await Hive.openBox<dynamic>('preferences');
    });

    test('round-trips all choices through a closed and reopened box', () async {
      final saved = SettingsState.initial().copyWith(
        themeMode: ThemeMode.dark,
        yaruVariant: YaruVariant.blue,
        fanVisualStyle: FanVisualStyle.machined,
        accentFollowsPowerMode: true,
      );
      await AppearanceStore(box).save(saved);
      await box.close();
      box = await Hive.openBox<dynamic>('preferences');
      expect(AppearanceStore(box).load(), saved);
    });

    test('legacy authorization choice does not affect appearance or other preferences', () async {
      await box.put('controlMode', 'installedService');
      await box.put('unrelatedPreference', 'keep me');
      final saved = SettingsState.initial().copyWith(themeMode: ThemeMode.dark);
      await AppearanceStore(box).save(saved);
      final container = ProviderContainer.test(
        overrides: [
          appearanceStoreProvider.overrideWithValue(AppearanceStore(box)),
        ],
      );
      container.listen(settingsBlocProvider, (_, _) {});
      expect(container.read(settingsBlocProvider), saved);
      expect(box.get('controlMode'), 'installedService');
      expect(box.get('unrelatedPreference'), 'keep me');
    });

    test(
      'production provider hydrates preferences and rehydrates after disposal',
      () async {
        final saved = SettingsState.initial().copyWith(
          themeMode: ThemeMode.dark,
          yaruVariant: YaruVariant.purple,
          accentFollowsPowerMode: true,
        );
        final store = AppearanceStore(box);
        await store.save(saved);
        for (var launch = 0; launch < 2; launch++) {
          final container = ProviderContainer(
            overrides: [appearanceStoreProvider.overrideWithValue(store)],
          );
          final subscription = container.listen(
            settingsBlocProvider,
            (_, _) {},
          );
          final bloc = container.read(settingsBlocProvider.bloc);
          expect(container.read(settingsBlocProvider), saved);
          expect(bloc.state.themeMode, ThemeMode.dark);
          subscription.close();
          final closed = bloc.stream.drain<void>();
          container.dispose();
          await closed;
          expect(bloc.isClosed, isTrue);
        }
      },
    );

    test(
      'missing and malformed values preserve backward-compatible defaults',
      () async {
        expect(AppearanceStore(box).load(), SettingsState.initial());
        await box.put(AppearanceStore.key, {
          'themeMode': 'future-theme',
          'yaruVariant': 42,
          'fanVisualStyle': 'hologram',
          'accentFollowsPowerMode': 'true',
        });
        expect(AppearanceStore(box).load(), SettingsState.initial());
        await box.put(AppearanceStore.key, {
          'themeMode': 'light',
          'yaruVariant': 'purple',
        });
        final migrated = AppearanceStore(box).load();
        expect(migrated.themeMode, ThemeMode.light);
        expect(migrated.yaruVariant, YaruVariant.purple);
        expect(migrated.fanVisualStyle, FanVisualStyle.flat);
        expect(migrated.accentFollowsPowerMode, isFalse);
      },
    );

    test(
      'closed storage failures are surfaced, not silently discarded',
      () async {
        final store = AppearanceStore(box);
        await box.close();
        expect(store.load, throwsA(isA<HiveError>()));
        await expectLater(
          store.save(SettingsState.initial()),
          throwsA(isA<HiveError>()),
        );
      },
    );
  });

  test(
    'hydrates immediately and serializes edits across appearance fields',
    () async {
      final store = MockStore();
      final initial = SettingsState.initial().copyWith(
        yaruVariant: YaruVariant.blue,
      );
      when(store.load).thenReturn(initial);
      final firstSave = Completer<void>();
      final writes = <SettingsState>[];
      final firstStarted = Completer<void>();
      when(() => store.save(any())).thenAnswer((invocation) async {
        writes.add(invocation.positionalArguments.single as SettingsState);
        if (writes.length == 1) {
          firstStarted.complete();
          await firstSave.future;
        }
      });
      final bloc = SettingsBloc(appearanceStore: store);
      addTearDown(bloc.close);
      expect(bloc.state.yaruVariant, YaruVariant.blue);
      bloc.add(const ThemeModeChanged(ThemeMode.dark));
      bloc.add(const AccentFollowsPowerModeChanged(true));
      await firstStarted.future;
      expect(writes, hasLength(1));
      final followed = bloc.stream.firstWhere((s) => s.accentFollowsPowerMode);
      firstSave.complete();
      await followed;
      expect(writes.last.themeMode, ThemeMode.dark);
      expect(writes.last.yaruVariant, YaruVariant.blue);
      final restored = bloc.stream.firstWhere((s) => !s.accentFollowsPowerMode);
      bloc.add(const AccentFollowsPowerModeChanged(false));
      await restored;
      final machined = bloc.stream.firstWhere(
        (s) => s.fanVisualStyle == FanVisualStyle.machined,
      );
      bloc.add(const FanVisualStyleChanged(FanVisualStyle.machined));
      await machined;
      expect(bloc.state.yaruVariant, YaruVariant.blue);
      expect(bloc.state.themeMode, ThemeMode.dark);
      expect(bloc.state.fanVisualStyle, FanVisualStyle.machined);
    },
  );

  test(
    'failed save leaves previous choices intact and can be retried',
    () async {
      final store = MockStore();
      when(store.load).thenReturn(SettingsState.initial());
      when(() => store.save(any())).thenThrow(StateError('disk full'));
      final bloc = SettingsBloc(appearanceStore: store);
      addTearDown(bloc.close);
      final failure = bloc.stream.firstWhere(
        (s) => s.appearanceErrorMessage != null,
      );
      bloc.add(const ThemeModeChanged(ThemeMode.dark));
      await failure;
      expect(bloc.state.themeMode, ThemeMode.system);
      expect(
        bloc.state.appearanceErrorMessage,
        contains('previous appearance is unchanged'),
      );
      when(() => store.save(any())).thenAnswer((_) async {});
      final retry = bloc.stream.firstWhere(
        (s) => s.themeMode == ThemeMode.dark,
      );
      bloc.add(const ThemeModeChanged(ThemeMode.dark));
      await retry;
      expect(bloc.state.appearanceErrorMessage, isNull);
    },
  );

  test(
    'read errors preserve defaults and allow a later appearance save',
    () async {
      final store = MockStore();
      when(store.load).thenThrow(StateError('unreadable preferences'));
      when(() => store.save(any())).thenAnswer((_) async {});
      final bloc = SettingsBloc(appearanceStore: store);
      addTearDown(bloc.close);
      expect(
        bloc.state.appearanceErrorMessage,
        contains('Could not load appearance'),
      );
      expect(bloc.state.themeMode, ThemeMode.system);
      final saved = bloc.stream.firstWhere(
        (s) => s.themeMode == ThemeMode.dark,
      );
      bloc.add(const ThemeModeChanged(ThemeMode.dark));
      await saved;
      expect(bloc.state.appearanceErrorMessage, isNull);
    },
  );

  test('power accent precedence covers all known and unavailable modes', () {
    for (final entry in {
      'quiet': LegionAccent.quiet,
      'balanced': LegionAccent.balanced,
      'performance': LegionAccent.performance,
      'balanced-performance': LegionAccent.custom,
    }.entries) {
      final themes = appearanceThemes(
        entry.key,
        const YaruThemeData(variant: YaruVariant.blue),
      );
      // App theme resolution generates component subthemes, not just primary.
      for (final (theme, color) in [
        (
          themes.theme,
          entry.value == LegionAccent.balanced
              ? const Color(0xFF555555)
              : entry.value.color,
        ),
        (
          themes.darkTheme,
          entry.value == LegionAccent.balanced
              ? const Color(0xFFFAFAFA)
              : entry.value.color,
        ),
      ]) {
        expect(theme.colorScheme.primary, color);
        expect(
          theme.textSelectionTheme.selectionColor,
          color.withValues(alpha: 0.4),
        );
      }
    }
    for (final unknown in [null, '', 'unsupported']) {
      final themes = appearanceThemes(
        unknown,
        const YaruThemeData(variant: YaruVariant.blue),
      );
      expect(themes.theme.colorScheme.primary, YaruVariant.blue.color);
      expect(themes.darkTheme.colorScheme.primary, YaruVariant.blue.color);
    }
  });

  test('Balanced keeps normal Yaru chrome in both themes', () {
    final themes = appearanceThemes('balanced', const YaruThemeData());
    for (final theme in [themes.theme, themes.darkTheme]) {
      expect(theme.colorScheme.isHighContrast, isFalse);
      expect(theme.dividerColor, isNot(Colors.white));
    }
  });
}
