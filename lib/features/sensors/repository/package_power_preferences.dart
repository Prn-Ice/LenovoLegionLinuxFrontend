import 'package:hive_ce/hive.dart';
import 'package:riverbloc/riverbloc.dart';

final packagePowerPreferencesProvider = Provider<PackagePowerPreferences?>(
  (ref) => null,
);

class PackagePowerPreferences {
  PackagePowerPreferences(this._box);

  final Box<dynamic> _box;
  static const _enabledKey = 'packagePowerEnabled';
  static const _hidePromptKey = 'hidePackagePowerPrompt';

  bool? get enabled => switch (_box.get(_enabledKey)) {
    final bool value => value,
    _ => null,
  };

  bool get hidePrompt => _box.get(_hidePromptKey) == true;

  Future<void> saveEnabled(bool value) async {
    if (enabled != value) await _box.put(_enabledKey, value);
  }

  Future<void> dismissPrompt() => _box.put(_hidePromptKey, true);
}
