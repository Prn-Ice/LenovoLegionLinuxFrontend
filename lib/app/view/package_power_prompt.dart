import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yaru/yaru.dart';

import '../../core/models/app_failure.dart';
import '../../core/widgets/app_shell_components.dart';
import '../../core/widgets/privileged_action_notice.dart';
import '../../features/sensors/repository/package_power_preferences.dart';
import '../../features/sensors/view/package_power_access.dart';

Future<void> requestPackagePowerAccess(
  BuildContext context,
  WidgetRef ref,
) async {
  final preferences = ref.read(packagePowerPreferencesProvider);
  final enabled = preferences?.enabled;
  if (enabled == true) {
    await setPackagePowerEnabled(context, ref, true);
    return;
  }
  if (enabled == false || preferences?.hidePrompt == true) return;

  var hidePrompt = false;
  final decision = await showDialog<({bool approved, bool hidePrompt})>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setState) => PrivilegedActionDialog(
        title: 'Show CPU power usage?',
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Show CPU power in watts using your CPU’s energy counter. The app asks for administrator access each time it opens while readings are enabled. You can change this in Settings.',
            ),
            const SizedBox(height: 12),
            YaruCheckButton(
              contentPadding: EdgeInsets.zero,
              title: const Text('Don’t show again'),
              value: hidePrompt,
              onChanged: (checked) =>
                  setState(() => hidePrompt = checked ?? false),
            ),
          ],
        ),
        confirmLabel: 'Allow',
        cancelLabel: 'Skip',
        onDecision: (approved) =>
            Navigator.of(dialogContext)
                .pop((approved: approved, hidePrompt: hidePrompt)),
      ),
    ),
  );
  if (decision == null || !context.mounted) return;

  if (decision.hidePrompt) {
    try {
      await preferences?.dismissPrompt();
    } catch (error) {
      if (!context.mounted) return;
      await showAppErrorDialog(
        context,
        AppFailure(
          'Could not save your choice to hide the CPU power prompt.',
          details: error.toString(),
        ),
      );
    }
  }

  if (!decision.approved || !context.mounted) return;
  await setPackagePowerEnabled(context, ref, true);
}
