import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yaru/yaru.dart';

import '../../core/providers/platform_profile_provider.dart';
import '../../features/navigation/view/navigation_shell.dart';
import '../../features/settings/providers/settings_provider.dart';
import '../../features/settings/models/appearance_theme.dart';
import 'app_window_frame.dart';

class LegionFrontendApp extends ConsumerWidget {
  const LegionFrontendApp({super.key, this.home = const NavigationShell()});

  final Widget home;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsBlocProvider);
    final mode = ref.watch(platformProfileProvider).value;
    return YaruTheme(
      data: settings.yaruVariant != null
          ? YaruThemeData(variant: settings.yaruVariant)
          : const YaruThemeData(),
      builder: (context, yaru, child) {
        final themes = appearanceThemes(mode, yaru);
        return MaterialApp(
          debugShowCheckedModeBanner: false,
          title: 'Lenovo Legion Linux',
          themeMode: settings.themeMode,
          theme: themes.theme,
          darkTheme: themes.darkTheme,
          builder: (context, child) => AppWindowFrame(child: child!),
          home: home,
        );
      },
    );
  }
}
