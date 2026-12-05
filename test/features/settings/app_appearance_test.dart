import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:legion_frontend/app/app.dart';
import 'package:legion_frontend/core/providers/platform_profile_provider.dart';
import 'package:legion_frontend/core/theme/legion_accent.dart';
import 'package:legion_frontend/features/settings/bloc/settings_bloc.dart';
import 'package:legion_frontend/features/settings/bloc/settings_event.dart';
import 'package:legion_frontend/features/settings/bloc/settings_state.dart';
import 'package:legion_frontend/features/settings/providers/settings_provider.dart';
import 'package:yaru/yaru.dart';

class _Settings extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

void main() {
  testWidgets(
    'real app follows every power mode despite a legacy manual preference',
    (tester) async {
      var currentProfile = 'quiet';
      final settings = _Settings();
      final preferences = StreamController<SettingsState>();
      final manual = SettingsState.initial().copyWith(
        yaruVariant: YaruVariant.blue,
      );
      final follow = manual.copyWith(accentFollowsPowerMode: true);

      whenListen(settings, preferences.stream, initialState: follow);
      final container = ProviderContainer(
        overrides: [
          platformProfileProvider.overrideWith((ref) async => currentProfile),
          settingsBlocProvider.overrideWith((ref) => settings),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          // Isolate the real app/theme boundary from unrelated shell hardware I/O.
          child: const LegionFrontendApp(home: SizedBox()),
        ),
      );
      await tester.pumpAndSettle();
      void expectAccent(Color color) {
        final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
        for (final theme in [app.theme!, app.darkTheme!]) {
          expect(theme.colorScheme.primary, color);
          expect(
            theme.textSelectionTheme.selectionColor,
            color.withValues(alpha: 0.4),
          );
        }
      }

      Future<void> setProfile(String profile) async {
        currentProfile = profile;
        container.invalidate(platformProfileProvider);
        await tester.pumpAndSettle();
      }

      expectAccent(LegionAccent.quiet.color);
      await setProfile('performance');
      expectAccent(LegionAccent.performance.color);
      await setProfile('unavailable');
      expectAccent(YaruVariant.blue.color);
      preferences.add(manual);
      await tester.pumpAndSettle();
      await setProfile('balanced');
      final balancedApp = tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(balancedApp.theme!.colorScheme.primary, const Color(0xFF555555));
      expect(
        balancedApp.darkTheme!.colorScheme.primary,
        const Color(0xFFFAFAFA),
      );
      await setProfile('custom');
      expectAccent(LegionAccent.custom.color);
      await tester.pumpWidget(const SizedBox());
      container.dispose();
      await preferences.close();
      await tester.pump();
    },
  );
}
