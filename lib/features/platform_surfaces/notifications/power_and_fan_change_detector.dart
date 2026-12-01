import '../../fans/bloc/fans_state.dart';
import '../../power/bloc/power_state.dart';
import '../../power/models/power_mode.dart';
import '../models/platform_event.dart';

/// Returns an event when a reading shows that power mode or fan boost changed.
///
/// It saves each setting's first known value for comparison. An unknown value
/// clears that setting's saved reading. It skips loading, applying, and error
/// states.
class PowerAndFanChangeDetector {
  PowerMode? _powerMode;
  bool? _fanBoost;

  PowerModeChanged? observePower(PowerState state) {
    if (state.isLoading || state.isApplying || state.errorMessage != null) {
      return null;
    }
    final mode = state.currentMode;
    final previous = _powerMode;
    _powerMode = mode;
    if (previous == null || mode == null || previous == mode) return null;
    return PowerModeChanged(label: mode.label, powerModeValue: mode.value);
  }

  FanBoostChanged? observeFans(FansState state) {
    if (state.isLoading || state.isApplying || state.errorMessage != null) {
      return null;
    }
    final enabled = state.maximumFanSpeedEnabled;
    final previous = _fanBoost;
    _fanBoost = enabled;
    if (previous == null || enabled == null || previous == enabled) return null;
    return FanBoostChanged(
      enabled: enabled,
      powerModeValue: state.platformProfile,
    );
  }
}
