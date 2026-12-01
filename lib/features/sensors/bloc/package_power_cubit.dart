import 'package:riverbloc/riverbloc.dart';

import '../../../core/models/app_failure.dart';
import '../../../core/providers/system_services_provider.dart';
import '../../../core/services/legion_control_client.dart';
import '../../../core/services/package_power_telemetry_service.dart';
import '../repository/package_power_preferences.dart';

enum PackagePowerState { off, enabling, on, disabling }

final packagePowerProvider = BlocProvider<PackagePowerCubit, PackagePowerState>(
  (ref) => PackagePowerCubit(
    ref.watch(packagePowerTelemetryClientProvider),
    ref.watch(packagePowerPreferencesProvider),
  ),
);

class PackagePowerCubit extends Cubit<PackagePowerState> {
  PackagePowerCubit(this._client, [this._preferences])
    : super(PackagePowerState.off);

  final PackagePowerTelemetryClient _client;
  final PackagePowerPreferences? _preferences;

  Future<void> setEnabled(bool enabled) async {
    final expected = enabled ? PackagePowerState.off : PackagePowerState.on;
    if (state != expected || isClosed) return;

    emit(enabled ? PackagePowerState.enabling : PackagePowerState.disabling);
    AppFailure? failure;
    try {
      if (enabled) {
        await _client.enable();
      } else {
        await _client.disable();
      }
    } catch (error) {
      final message = switch (error) {
        LegionControlStartupDeniedException() => 'CPU power readings are off. To try again, turn them on in Settings and approve the authentication prompt.',
        _ when enabled => 'Could not enable CPU power readings. Reopen the app before trying again.',
        _ => 'CPU power readings stopped. Reopen the app to make sure the helper has closed.',
      };
      failure = AppFailure(message, details: error.toString());
    }

    if (isClosed) return;
    final active = enabled && failure == null;
    try {
      // A failed restart leaves readings off until the user tries again.
      if (active || !enabled || _preferences?.enabled == true) {
        await _preferences?.saveEnabled(active);
      }
    } catch (error) {
      final message = active
          ? 'CPU power readings are on for this launch. Could not save your choice for the next launch.'
          : 'CPU power readings are off. Could not save your choice for the next launch.';
      failure = AppFailure(
        failure == null ? message : '${failure.message}\n\n$message',
        details: [failure?.details, error.toString()].nonNulls.join('\n'),
      );
    }

    if (isClosed) return;
    emit(active ? PackagePowerState.on : PackagePowerState.off);
    if (failure != null) throw failure;
  }
}
