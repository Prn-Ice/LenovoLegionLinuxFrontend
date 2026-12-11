import 'dart:async';

import 'package:dbus/dbus.dart';

import '../models/control_capabilities.dart';
import '../models/control_selectors.dart';
import '../../features/dgpu/models/graphics_mode.dart';

abstract class LegionControlTransport {
  Stream<void> get onSessionExpired => const Stream<void>.empty();
  Future<void> prepare() async {}
  Future<ControlCapabilities> getCapabilities();
  Future<void> authorize();
  Future<void> call(String method, List<Object> arguments);
  Future<void> close();
}

class LegionControlException implements Exception {
  const LegionControlException(this.message);
  final String message;
  @override
  String toString() => message;
}

class LegionControlNotSupportedException extends LegionControlException {
  const LegionControlNotSupportedException(super.message);
}

class LegionControlPermissionDeniedException extends LegionControlException {
  const LegionControlPermissionDeniedException(super.message);
}

/// Startup approval was denied before a helper was started.
class LegionControlStartupDeniedException
    extends LegionControlPermissionDeniedException {
  const LegionControlStartupDeniedException(super.message);
}

class LegionControlTimeoutException extends LegionControlException {
  const LegionControlTimeoutException(super.message);
}

class LegionControlCommandFailedException extends LegionControlException {
  const LegionControlCommandFailedException(super.message);
}

class LegionControlSetupException extends LegionControlUnavailableException {
  const LegionControlSetupException(super.message);
}

class ControlHelperSetupException extends LegionControlSetupException {
  const ControlHelperSetupException(super.message);
}

class LegionControlUnavailableException extends LegionControlException {
  const LegionControlUnavailableException(super.message);
}

/// The idle hardware-control helper exited cleanly with no active operation.
class LegionControlSessionExpiredException
    extends LegionControlUnavailableException {
  const LegionControlSessionExpiredException(super.message);
}

class LegionControlBusyException extends LegionControlException {
  const LegionControlBusyException(super.message);
}

class LegionControlGraphicsBlockedException extends LegionControlException {
  const LegionControlGraphicsBlockedException(super.message);
}

class LegionControlGraphicsPendingException extends LegionControlException {
  const LegionControlGraphicsPendingException(super.message);
}

/// Validates typed control operations against the D-Bus contract.
class LegionControlClient {
  LegionControlClient({
    required this._transport,
    this._authorizationTimeout = const Duration(minutes: 2),
    this._metadataTimeout = const Duration(seconds: 5),
  }) {
    _sessionExpiredSubscription = _transport.onSessionExpired.listen((_) {
      if (_closed) return;
      _preparing = null;
      _capabilities = null;
      _authorization = null;
    });
  }

  final LegionControlTransport _transport;
  final Duration _authorizationTimeout;
  final Duration _metadataTimeout;
  late final StreamSubscription<void> _sessionExpiredSubscription;
  Future<void>? _preparing;
  Future<ControlCapabilities>? _capabilities;
  Future<void>? _authorization;
  Future<void>? _closing;
  bool _closed = false;
  final _ending = StreamController<LegionControlException>.broadcast(
    sync: true,
  );

  void _ensureOpen() {
    if (_closed) {
      throw const LegionControlUnavailableException(
        'Control connection is closed. Restart the app to reconnect.',
      );
    }
  }

  Future<T> _whileOpen<T>(Future<T> operation) async {
    final result = Completer<T>();
    final ending = _ending.stream.listen((error) {
      if (!result.isCompleted) result.completeError(error);
    });
    // Closing DBusClient does not settle its outstanding method calls.
    operation.then(
      (value) {
        if (!result.isCompleted) result.complete(value);
      },
      onError: (Object error, StackTrace stack) {
        if (!result.isCompleted) result.completeError(error, stack);
      },
    );
    try {
      return await result.future;
    } finally {
      await ending.cancel();
    }
  }

  /// Checks the helper's protocol before API authorization.
  Future<ControlCapabilities> getCapabilities() async {
    _ensureOpen();
    final preparing = _preparing ??= _prepareConnection();
    try {
      await preparing;
    } on LegionControlStartupDeniedException {
      if (identical(_preparing, preparing)) _preparing = null;
      rethrow;
    } on LegionControlSessionExpiredException {
      if (identical(_preparing, preparing)) _preparing = null;
      rethrow;
    }
    _ensureOpen();
    final pending = _capabilities ??= _loadCapabilities();
    try {
      final capabilities = await pending;
      _ensureOpen();
      return capabilities;
    } catch (error) {
      if (identical(_capabilities, pending)) _capabilities = null;
      if (error is LegionControlSetupException) {
        await close();
        throw error is ControlHelperSetupException
            ? error
            : ControlHelperSetupException(error.message);
      }
      rethrow;
    }
  }

  Future<void> _prepareConnection() async {
    try {
      await _whileOpen(_transport.prepare())
          .timeout(const Duration(seconds: 125));
    } on TimeoutException {
      const error = LegionControlTimeoutException(
        'Control startup timed out. Start a new app session to retry.',
      );
      await _closeWith(error);
      throw error;
    } on LegionControlStartupDeniedException {
      rethrow;
    } on LegionControlSessionExpiredException {
      rethrow;
    } catch (error) {
      await close();
      if (error is LegionControlSetupException) {
        throw error is ControlHelperSetupException
            ? error
            : ControlHelperSetupException(error.message);
      }
      rethrow;
    }
  }

  /// Obtains approval before the backend command's timeout starts.
  Future<void> authorize() async {
    await getCapabilities();
    await _authorizeOnce();
  }

  Future<void> _authorizeOnce() async {
    _ensureOpen();
    if (_preparing == null || _capabilities == null) {
      await getCapabilities();
    }
    _ensureOpen();
    final authorization = _authorization ??= _transport.authorize();
    try {
      await _whileOpen(authorization).timeout(_authorizationTimeout);
      _ensureOpen();
    } on TimeoutException {
      const error = LegionControlTimeoutException(
        'Control authorization timed out. Start a new app session to retry.',
      );
      await _closeWith(error);
      throw error;
    } on DBusMethodResponseException catch (error) {
      if (identical(_authorization, authorization)) _authorization = null;
      throw _translateDbusError(error);
    } catch (_) {
      if (identical(_authorization, authorization)) _authorization = null;
      rethrow;
    }
  }

  Future<ControlCapabilities> _loadCapabilities() async {
    ControlCapabilities capabilities;
    try {
      capabilities = await _whileOpen(_transport.getCapabilities())
          .timeout(_metadataTimeout);
    } on DBusReplySignatureException {
      throw const LegionControlSetupException(
        'The control helper returned invalid compatibility information. Update the app and control helper together.',
      );
    } on DBusMethodResponseException catch (error) {
      if (error.errorName.endsWith('UnknownMethod') ||
          error.errorName.endsWith('UnknownInterface') ||
          error.errorName.endsWith('UnknownObject')) {
        throw const LegionControlSetupException(
          'The control helper cannot report compatibility. Update the app and control helper together.',
        );
      }
      throw _translateDbusError(error);
    } on TimeoutException {
      const error = LegionControlTimeoutException(
        'The control helper did not report compatibility in time. Restart the app and retry.',
      );
      await _closeWith(error);
      throw error;
    }
    if (capabilities.protocolVersion !=
        ControlCapabilities.currentProtocolVersion) {
      throw LegionControlSetupException(
        'Control protocol ${capabilities.protocolVersion} is incompatible with app protocol ${ControlCapabilities.currentProtocolVersion}. Update the app and control helper together.',
      );
    }
    if (!capabilities.supported.contains(
      ControlCapability.interactiveControl,
    )) {
      throw const LegionControlSetupException(
        'The control helper does not support interactive controls. Update the app and control helper together.',
      );
    }
    return capabilities;
  }

  Future<void> _call(
    String method,
    List<Object> arguments, {
    ControlCapability capability = ControlCapability.interactiveControl,
    bool retryAfterAuthorizationLoss = true,
  }) async {
    final capabilities = await getCapabilities();
    if (!capabilities.supported.contains(capability)) {
      throw const LegionControlNotSupportedException(
        'The app cannot manage background services or graphics changes scheduled for the next boot.',
      );
    }
    await _authorizeOnce();
    final authorization = _authorization;
    try {
      await _whileOpen(_transport.call(method, arguments));
    } on DBusMethodResponseException catch (error) {
      if (_isAuthorizationFailure(error)) {
        if (identical(_authorization, authorization)) _authorization = null;
        if (retryAfterAuthorizationLoss) {
          return _call(
            method,
            arguments,
            capability: capability,
            retryAfterAuthorizationLoss: false,
          );
        }
      }
      throw _translateDbusError(error);
    } catch (_) {
      if (identical(_authorization, authorization)) _authorization = null;
      rethrow;
    }
  }

  Future<void> setFeature(ControlFeature feature, String value) {
    _validateFeature(feature, value);
    return _call('SetFeature', [feature.wireValue, value]);
  }

  Future<void> setToggle(ControlToggle toggle, bool enabled) {
    return _call('SetToggle', [toggle.wireValue, enabled]);
  }

  Future<void> setGraphicsMode(GraphicsMode mode) {
    if (mode == GraphicsMode.hybridAuto) {
      _unsupported('Unsupported graphics mode.');
    }
    return _call('SetGraphicsMode', [mode.wireValue]);
  }

  Future<void> switchIntegratedLive() =>
      _call('SwitchIntegratedLive', const []);

  Future<void> setGraphicsBootSupport(bool enabled) =>
      _call('SetGraphicsBootSupport', [enabled]);

  Future<void> setAlwaysStartIntegrated(bool enabled) =>
      _call('SetAlwaysStartIntegrated', [enabled]);

  Future<void> applyFanPreset(ControlFanPreset preset) {
    return _call('ApplyFanPreset', [preset.wireValue]);
  }

  Future<void> applyCurrentFanPreset() =>
      _call('ApplyCurrentFanPreset', const []);
  Future<void> applyFanCurve(List<int> bytes) {
    _validateBytes(bytes, 64 * 1024, 'fan curve');
    return _call('ApplyFanCurve', [bytes]);
  }

  Future<void> applyCustomConservation(int lower, int upper) {
    if (lower < 0 || upper < 0 || lower > 100 || upper > 100 || lower > upper) {
      _unsupported('Malformed conservation limits.');
    }
    return _call('ApplyCustomConservation', [lower, upper]);
  }

  Future<void> setBootLogo(List<int> bytes) {
    _validateBytes(bytes, 16 * 1024 * 1024, 'boot logo');
    return _call('SetBootLogo', [bytes]);
  }

  Future<void> restoreBootLogo() => _call('RestoreBootLogo', const []);
  Future<void> _closeWith(LegionControlException error) {
    if (!_closed) {
      _closed = true;
      _ending.add(error);
      unawaited(_ending.close());
    }
    return _closing ??= _closeTransport();
  }

  Future<void> _closeTransport() async {
    await _sessionExpiredSubscription.cancel();
    await _transport.close();
  }

  Future<void> close() => _closeWith(
    const LegionControlUnavailableException(
      'Control connection is closed. Restart the app to reconnect.',
    ),
  );

  void _validateFeature(ControlFeature feature, String value) {
    final valid = feature == ControlFeature.platformProfile
        ? const {
            'quiet',
            'low-power',
            'power-saver',
            'balanced',
            'performance',
            'balanced-performance',
            'custom',
            'max-power',
          }.contains(value)
        : {
            ControlFeature.overdrive,
            ControlFeature.winKey,
            ControlFeature.cpuOverclock,
            ControlFeature.gpuOverclock,
            ControlFeature.yLogoLight,
            ControlFeature.ioPortLight,
          }.contains(feature)
        ? value == '0' || value == '1'
        : _integerRanges[feature]?.contains(int.tryParse(value), value) ??
              false;
    if (!valid) _unsupported('Unsupported or malformed feature value.');
  }

  static const _integerRanges = <ControlFeature, _IntRange>{
    ControlFeature.cpuLongtermPowerLimit: _IntRange(5, 200),
    ControlFeature.cpuShorttermPowerLimit: _IntRange(5, 200),
    ControlFeature.cpuPeakPowerLimit: _IntRange(1, 200),
    ControlFeature.cpuCrossLoadingPowerLimit: _IntRange(1, 100),
    ControlFeature.cpuApuSpptPowerLimit: _IntRange(1, 100),
    ControlFeature.gpuCtgpPowerLimit: _IntRange(1, 200),
    ControlFeature.gpuPpabPowerLimit: _IntRange(1, 200),
    ControlFeature.gpuBoostClock: _IntRange(1, 10000),
    ControlFeature.gpuTemperatureLimit: _IntRange(1, 120),
  };

  void _validateBytes(List<int> bytes, int max, String label) {
    if (bytes.isEmpty ||
        bytes.length > max ||
        bytes.any((byte) => byte < 0 || byte > 255)) {
      _unsupported('Invalid $label payload.');
    }
  }

  Never _unsupported(String message) =>
      throw LegionControlNotSupportedException(message);

  LegionControlException _translateDbusError(
    DBusMethodResponseException error,
  ) {
    final name = error.errorName;
    final message = error.toString();
    if (name.endsWith('AccessDenied') || name.endsWith('AuthFailed')) {
      return LegionControlPermissionDeniedException(message);
    }
    if (name.endsWith('ServiceUnknown') ||
        name.endsWith('UnknownObject') ||
        name.endsWith('UnknownInterface') ||
        name.endsWith('UnknownMethod')) {
      return ControlHelperSetupException(message);
    }
    if (name.endsWith('Error.Authorization')) {
      return ControlHelperSetupException(message);
    }
    if (name.endsWith('InvalidArgs') || name.endsWith('NotSupported')) {
      return LegionControlNotSupportedException(message);
    }
    if (name.endsWith('Error.Unavailable')) {
      return LegionControlUnavailableException(message);
    }
    if (name.endsWith('Error.GraphicsBlocked')) {
      return LegionControlGraphicsBlockedException(message);
    }
    if (name.endsWith('Error.GraphicsPending')) {
      return LegionControlGraphicsPendingException(message);
    }
    if (name.endsWith('Busy')) return LegionControlBusyException(message);
    if (name.endsWith('Timeout') || name.endsWith('TimedOut')) {
      return LegionControlTimeoutException(message);
    }
    return LegionControlCommandFailedException(message);
  }

  bool _isAuthorizationFailure(DBusMethodResponseException error) {
    final name = error.errorName;
    return name.endsWith('AccessDenied') || name.endsWith('AuthFailed');
  }
}

class _IntRange {
  const _IntRange(this.min, this.max);
  final int min;
  final int max;
  bool contains(int? value, String raw) =>
      value != null &&
      RegExp(r'^(0|[1-9][0-9]*)$').hasMatch(raw) &&
      value >= min &&
      value <= max;
}
