import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:equatable/equatable.dart';

import '../../features/dashboard/models/system_status.dart';
import '../../features/dgpu/models/graphics_mode.dart';
import '../../features/fans/models/fan_curve.dart';
import '../../features/power/models/power_mode.dart';
import '../models/cpu_policy_snapshot.dart';
import '../models/sysfs_probe.dart';
import '../models/hardware_check.dart';

enum _ProbeValue { text, boolean, integer }

typedef _PlatformProfileCandidate = ({
  String profilePath,
  String choicesPath,
  String? namePath,
  String? fallbackProviderName,
});

typedef _PowerLimitAttribute = ({
  String legionAttribute,
  String? firmwareAttribute,
});

/// Reading and optional firmware bounds returned for a power or thermal limit.
class PowerLimitSysfsReading extends Equatable {
  const PowerLimitSysfsReading({
    required this.value,
    this.minValue,
    this.maxValue,
    this.scalarIncrement,
    this.provider,
  });

  final int value;
  final int? minValue;
  final int? maxValue;
  final int? scalarIncrement;
  final String? provider;

  @override
  List<Object?> get props => [
    value,
    minValue,
    maxValue,
    scalarIncrement,
    provider,
  ];
}

class LegionSysfsService {
  static const List<String> _defaultLegionPlatformRoots = [
    '/sys/module/legion_laptop/drivers/platform:legion/legion',
    '/sys/module/legion_laptop/drivers/platform:legion/PNP0C09:00',
  ];

  // Canonical mapping between legacy legion_laptop sysfs attributes and
  // mainline Linux 6.17+ lenovo-wmi-other firmware-attributes names.
  static const Map<HardwareCheck, _PowerLimitAttribute> _powerLimitAttributes =
      {
        HardwareCheck.cpuLongterm: (
          legionAttribute: 'cpu_longterm_powerlimit',
          firmwareAttribute: 'ppt_pl1_spl',
        ),
        HardwareCheck.cpuShortterm: (
          legionAttribute: 'cpu_shortterm_powerlimit',
          firmwareAttribute: 'ppt_pl2_sppt',
        ),
        HardwareCheck.cpuPeak: (
          legionAttribute: 'cpu_peak_powerlimit',
          firmwareAttribute: 'ppt_pl3_fppt',
        ),
        HardwareCheck.cpuCrossLoading: (
          legionAttribute: 'cpu_cross_loading_powerlimit',
          firmwareAttribute: 'ppt_cpu_cl',
        ),
        HardwareCheck.cpuTemperature: (
          legionAttribute: 'cpu_temperature_limit',
          firmwareAttribute: 'cpu_temp',
        ),
        HardwareCheck.cpuApuSppt: (
          legionAttribute: 'cpu_apu_sppt_powerlimit',
          firmwareAttribute: 'ppt_pl1_apu_spl',
        ),
        HardwareCheck.cpuDefault: (
          legionAttribute: 'cpu_default_powerlimit',
          firmwareAttribute: null,
        ),
        HardwareCheck.gpuCtgp: (
          legionAttribute: 'gpu_ctgp_powerlimit',
          firmwareAttribute: 'gpu_nv_ctgp',
        ),
        HardwareCheck.gpuPowerTargetOffset: (
          legionAttribute: 'gpu_power_target_offset',
          firmwareAttribute: 'gpu_nv_ac_offset',
        ),
        HardwareCheck.gpuPpab: (
          legionAttribute: 'gpu_ppab_powerlimit',
          firmwareAttribute: 'gpu_nv_ppab',
        ),
        HardwareCheck.gpuBoostClock: (
          legionAttribute: 'gpu_boost_clock',
          firmwareAttribute: 'dgpu_boost_clk',
        ),
        HardwareCheck.gpuTemperature: (
          legionAttribute: 'gpu_temperature_limit',
          firmwareAttribute: 'gpu_temp',
        ),
      };

  /// Tests can supply filesystem roots or a byte reader. Production uses the
  /// kernel paths directly.
  final String _hwmonRoot;
  final List<String> _legionPlatformRoots;
  final List<String> _fanHwmonRoots;
  final String _cpuPolicyRoot;
  final String _amdPstateRoot;
  final String _cpuFreqRoot;
  final String _sysRoot;
  final String _procRoot;
  final Future<List<int>> Function(String path)? _fileBytesReader;

  LegionSysfsService({
    String? hwmonRoot,
    List<String>? legionPlatformRoots,
    String? fanHwmonRoot,
    String? cpuPolicyRoot,
    String? amdPstateRoot,
    String? cpuFreqRoot,
    String sysRoot = '/sys',
    this._procRoot = '/proc',
    this._fileBytesReader,
  }) : _hwmonRoot = hwmonRoot ?? '$sysRoot/class/hwmon',
       _legionPlatformRoots = legionPlatformRoots ?? _platformRoots(sysRoot),
       _fanHwmonRoots = fanHwmonRoot == null
           ? [
               for (final root
                   in legionPlatformRoots ?? _platformRoots(sysRoot))
                 '$root/hwmon',
             ]
           : [fanHwmonRoot],
       _cpuPolicyRoot =
           cpuPolicyRoot ?? '$sysRoot/devices/system/cpu/cpufreq/policy0',
       _amdPstateRoot =
           amdPstateRoot ?? '$sysRoot/devices/system/cpu/amd_pstate',
       _cpuFreqRoot = cpuFreqRoot ?? '$sysRoot/devices/system/cpu/cpufreq',
       _sysRoot = sysRoot;

  String _sys(String path) => path.replaceFirst('/sys', _sysRoot);
  static List<String> _platformRoots(String sysRoot) => [
    for (final root in _defaultLegionPlatformRoots)
      root.replaceFirst('/sys', sysRoot),
  ];
  String _proc(String path) => path.replaceFirst('/proc', _procRoot);

  /// Convert hwmon millidegrees Celsius to degrees Celsius.
  static double milliDegreesToC(int milliDegrees) => milliDegrees / 1000.0;

  static const String _platformProfilePath =
      '/sys/firmware/acpi/platform_profile';
  static const String _platformProfileChoicesPath =
      '/sys/firmware/acpi/platform_profile_choices';
  static const String _batteryConservationPath =
      '/sys/bus/platform/drivers/ideapad_acpi/VPC2004:00/conservation_mode';
  static const String _alwaysOnUsbChargingPath =
      '/sys/bus/platform/drivers/ideapad_acpi/VPC2004:00/usb_charging';
  static const String _touchpadIdeapadPath =
      '/sys/bus/platform/drivers/ideapad_acpi/VPC2004:00/touchpad';
  static const String _cameraPowerPath =
      '/sys/bus/platform/drivers/ideapad_acpi/VPC2004:00/camera_power';
  static const String _fnLockPath =
      '/sys/bus/platform/drivers/ideapad_acpi/VPC2004:00/fn_lock';
  static const String _whiteKeyboardBacklightPath =
      '/sys/class/leds/platform::kbd_backlight/brightness';
  static const String _yLogoLightPath =
      '/sys/class/leds/platform::ylogo/brightness';
  static const String _ioPortLightPath =
      '/sys/class/leds/platform::ioport/brightness';
  static const String _onPowerSupplyAdp0Path =
      '/sys/class/power_supply/ADP0/online';
  static const String _onPowerSupplyAcPath =
      '/sys/class/power_supply/AC/online';

  static const String _legacyBatteryPath = '/sys/class/power_supply/BAT0';

  static final RegExp _cpuDirPattern = RegExp(r'^cpu\d+$');
  static final RegExp _platformProfileDirPattern = RegExp(
    r'^platform-profile-(\d+)$',
  );
  static final RegExp _lenovoWmiOtherIndexPattern = RegExp(r'-(\d+)$');

  final Map<String, String?> _powerSupplyDirCache = {};
  final Map<String, String> _staticTextCache = {};
  final Map<String, String?> _hwmonTempPathCache = {};
  double? _batteryDesignCapacityWhCache;
  bool _fanHwmonDirCached = false;
  String? _fanHwmonDir;
  List<String>? _yogafanHwmonDirs;
  List<String>? _ideapadDirsCache;
  List<String>? _cpuFreqPathsCache;
  final _profileReadings = <String, Future<String?>>{};
  StreamSubscription<FileSystemEvent>? _profileWatch;
  String? _watchedProfilePath;
  final _profileChanges = StreamController<void>.broadcast();

  bool _closed = false;
  static const String _dmiPath = '/sys/class/dmi/id';

  /// Reads the hardware files included in diagnostics. DMI probes include only
  /// model and BIOS fields, not serial numbers or UUIDs.
  Future<HardwareFileResults> readHardwareProbes() async {
    final probes = <HardwareCheck, SysfsProbe>{};
    for (final entry in {
      HardwareCheck.productFamily: 'product_family',
      HardwareCheck.productName: 'product_name',
      HardwareCheck.biosVersion: 'bios_version',
    }.entries) {
      probes[entry.key] = await _probePaths([
        '${_sys(_dmiPath)}/${entry.value}',
      ]);
    }
    probes[HardwareCheck.kernelVersion] = await _probePaths([
      _proc('/proc/sys/kernel/osrelease'),
    ]);
    probes[HardwareCheck.moduleVersion] = await _probePaths([
      _sys('/sys/module/legion_laptop/version'),
    ]);
    final profileCandidates = await _platformProfileCandidates();
    final profileProbe = await _probePaths([
      for (final candidate in profileCandidates) candidate.profilePath,
    ]);
    probes[HardwareCheck.platformProfile] = profileProbe;
    probes[HardwareCheck.platformProfileProvider] =
        await _probePlatformProfileProvider(profileCandidates, profileProbe);
    probes[HardwareCheck.platformProfileChoices] = await _probePaths([
      for (final candidate in profileCandidates) candidate.choicesPath,
    ]);
    for (final entry in {
      HardwareCheck.hybridMode: 'gsync',
      HardwareCheck.overdrive: 'overdrive',
      HardwareCheck.rapidCharge: 'rapidcharge',
      HardwareCheck.winKey: 'winkey',
      HardwareCheck.lockFanController: 'lockfancontroller',
      HardwareCheck.fanFullspeed: 'fan_fullspeed',
      HardwareCheck.cpuOverclock: 'cpu_oc',
      HardwareCheck.gpuOverclock: 'gpu_oc',
    }.entries) {
      probes[entry.key] = await _probePaths(
        _legionPaths(entry.value),
        kind: _ProbeValue.boolean,
      );
    }
    for (final entry in {
      HardwareCheck.batteryConservation: _batteryConservationPath,
      HardwareCheck.alwaysOnUsb: _alwaysOnUsbChargingPath,
      HardwareCheck.touchpad: _touchpadIdeapadPath,
      HardwareCheck.cameraPower: _cameraPowerPath,
      HardwareCheck.fnLock: _fnLockPath,
    }.entries) {
      probes[entry.key] = await _probePaths([
        ...await _ideapadPaths(entry.value),
        if (entry.key == HardwareCheck.batteryConservation)
          ..._legionPaths('battery_conservation'),
        if (entry.key == HardwareCheck.touchpad) ..._legionPaths('touchpad'),
        if (entry.key == HardwareCheck.fnLock) ..._legionPaths('fn_lock'),
      ], kind: _ProbeValue.boolean);
    }
    for (final entry in {
      HardwareCheck.keyboardBacklight: _whiteKeyboardBacklightPath,
      HardwareCheck.yLogo: _yLogoLightPath,
      HardwareCheck.ioPortLight: _ioPortLightPath,
    }.entries) {
      probes[entry.key] = await _probePaths(
        await _ledPaths(entry.value),
        kind: _ProbeValue.integer,
      );
    }
    // PowerRepository displays these attributes.
    // Prefer mainline lenovo-wmi-other firmware-attributes before falling back
    // to legion_laptop sysfs attributes.
    final wmiOtherDirs = await _lenovoWmiOtherDirs();
    String? firstWmiPowerPath;
    String? firstLegionPowerPath;
    for (final entry in _powerLimitAttributes.entries) {
      final fwAttr = entry.value.firmwareAttribute;
      final probe = await _probePaths([
        if (fwAttr != null)
          for (final dir in wmiOtherDirs)
            '$dir/attributes/$fwAttr/current_value',
        ..._legionPaths(entry.value.legionAttribute),
      ], kind: _ProbeValue.integer);
      probes[entry.key] = probe;
      final selectedPath = probe.selectedRead?.path;
      if (selectedPath == null) continue;
      if (selectedPath.startsWith(
        '/sys/class/firmware-attributes/lenovo-wmi-other',
      )) {
        firstWmiPowerPath ??= selectedPath;
      } else {
        firstLegionPowerPath ??= selectedPath;
      }
    }
    probes[HardwareCheck.powerLimitsProvider] = _buildPowerLimitsProviderProbe(
      wmiOtherDirs: wmiOtherDirs,
      firstWmiPath: firstWmiPowerPath,
      firstLegionPath: firstLegionPowerPath,
    );
    final mains = await _powerSupplyDirOfType('Mains');
    final mainsProbe = await _probePaths([
      if (mains != null) '$mains/online',
    ], kind: _ProbeValue.integer);
    final legacyMainsProbe = mainsProbe.selectedRead != null
        ? const SysfsProbe([])
        : await _probePaths([
            _sys(_onPowerSupplyAdp0Path),
            _sys(_onPowerSupplyAcPath),
          ], kind: _ProbeValue.boolean);
    probes[HardwareCheck.acOnline] = SysfsProbe(
      List.unmodifiable([...mainsProbe.reads, ...legacyMainsProbe.reads]),
    );
    final controller = await _findFanHwmonDir();
    probes[HardwareCheck.miniFanCurve] = await _probePaths([
      if (controller != null) '${controller}minifancurve',
    ], kind: _ProbeValue.boolean);
    for (final fan in [1, 2, 3]) {
      final candidates = (await _fanRpmPaths(fan)).toSet().toList();
      final probe = await _probePaths(candidates, kind: _ProbeValue.integer);
      probes[fan == 1
              ? HardwareCheck.fan1Rpm
              : fan == 2
              ? HardwareCheck.fan2Rpm
              : HardwareCheck.fan3Rpm] =
          probe;
      final selectedIndex = probe.reads.indexWhere(
        (read) => read.outcome == SysfsReadOutcome.readable,
      );
      final selectedFile = selectedIndex < 0
          ? null
          : File(candidates[selectedIndex]);
      probes[fan == 1
          ? HardwareCheck.fan1Provider
          : fan == 2
          ? HardwareCheck.fan2Provider
          : HardwareCheck.fan3Provider] = await _probePaths([
        if (selectedFile != null) '${selectedFile.parent.path}/name',
      ]);
    }
    // Driver names help identify layouts the app does not yet recognize.
    // Reading a driver name does not establish that it provides fan readings.
    final providers = await _sortedDirectories(_hwmonRoot);
    final sensorProviders = <SysfsProbe>[];
    for (var index = 0; index < providers.length && index < 32; index++) {
      sensorProviders.add(await _probePaths(['${providers[index].path}/name']));
    }
    // Report directory access failures separately from missing hardware files.
    for (final entry in {
      HardwareCheck.hwmonDiscovery: _hwmonRoot,
      HardwareCheck.ideapadDiscovery: _sys(
        '/sys/bus/platform/drivers/ideapad_acpi',
      ),
      HardwareCheck.ledDiscovery: _sys('/sys/class/leds'),
    }.entries) {
      try {
        await Directory(entry.value).list().drain<void>();
        probes[entry.key] = SysfsProbe([
          SysfsRead(
            path: _reportPath(entry.value),
            outcome: SysfsReadOutcome.readable,
            value: 'Directory readable',
          ),
        ]);
      } on FileSystemException catch (error) {
        probes[entry.key] = SysfsProbe([
          SysfsRead(
            path: _reportPath(entry.value),
            outcome: _readFailure(error),
          ),
        ]);
      }
    }
    return HardwareFileResults(
      checks: Map.unmodifiable(probes),
      sensorProviders: List.unmodifiable(sensorProviders),
    );
  }

  Future<SysfsProbe> _probePlatformProfileProvider(
    List<_PlatformProfileCandidate> candidates,
    SysfsProbe profileProbe,
  ) async {
    final selectedRead = profileProbe.selectedRead;
    if (selectedRead == null) return const SysfsProbe([]);
    _PlatformProfileCandidate? selected;
    for (final candidate in candidates) {
      if (_reportPath(candidate.profilePath) == selectedRead.path) {
        selected = candidate;
        break;
      }
    }
    if (selected == null) return const SysfsProbe([]);
    if (selected.namePath != null) {
      final nameProbe = await _probePaths([selected.namePath!]);
      if (nameProbe.selectedRead != null) return nameProbe;
    }
    final fallbackName = selected.fallbackProviderName;
    if (fallbackName == null || fallbackName.isEmpty) {
      return const SysfsProbe([]);
    }
    return SysfsProbe([
      SysfsRead(
        path: selectedRead.path,
        outcome: SysfsReadOutcome.readable,
        value: fallbackName,
      ),
    ]);
  }

  SysfsProbe _buildPowerLimitsProviderProbe({
    required List<String> wmiOtherDirs,
    required String? firstWmiPath,
    required String? firstLegionPath,
  }) {
    if (firstWmiPath != null && firstLegionPath != null) {
      return SysfsProbe([
        SysfsRead(
          path: firstWmiPath,
          outcome: SysfsReadOutcome.readable,
          value: 'lenovo-wmi-other, legion_laptop',
        ),
      ]);
    }
    if (firstWmiPath != null) {
      return SysfsProbe([
        SysfsRead(
          path: firstWmiPath,
          outcome: SysfsReadOutcome.readable,
          value: 'lenovo-wmi-other',
        ),
      ]);
    }
    if (firstLegionPath != null) {
      return SysfsProbe([
        SysfsRead(
          path: firstLegionPath,
          outcome: SysfsReadOutcome.readable,
          value: 'legion_laptop',
        ),
      ]);
    }
    if (wmiOtherDirs.isNotEmpty) {
      // Mainline lenovo-wmi-other returns -EINVAL for current_value outside
      // Custom mode; report the present driver so diagnostics stay accurate.
      return SysfsProbe([
        SysfsRead(
          path: _reportPath(wmiOtherDirs.first),
          outcome: SysfsReadOutcome.readable,
          value: 'lenovo-wmi-other',
        ),
      ]);
    }
    return const SysfsProbe([]);
  }

  Future<SysfsProbe> _probePaths(
    List<String> paths, {
    _ProbeValue kind = _ProbeValue.text,
  }) async {
    final reads = <SysfsRead>[];
    for (final path in paths.toSet()) {
      SysfsReadOutcome outcome;
      String? value;
      var stopOnMalformed = true;
      try {
        final raw = utf8.decode(await _readBytes(path)).trim();
        // Report empty files as invalid, then try the next file as readers do.
        stopOnMalformed = raw.isNotEmpty;
        final valid =
            raw.isNotEmpty &&
            raw.length <= 256 &&
            !raw.contains(RegExp(r'[\x00-\x1f\x7f]')) &&
            switch (kind) {
              _ProbeValue.text => true,
              _ProbeValue.boolean => const [
                '0',
                '1',
                'true',
                'false',
              ].contains(raw.toLowerCase()),
              _ProbeValue.integer => int.tryParse(raw) != null,
            };
        outcome = valid
            ? SysfsReadOutcome.readable
            : SysfsReadOutcome.malformed;
        if (valid) value = raw;
      } on FormatException {
        outcome = SysfsReadOutcome.malformed;
        stopOnMalformed = false;
      } on FileSystemException catch (error) {
        outcome = _readFailure(error);
      }
      reads.add(
        SysfsRead(path: _reportPath(path), outcome: outcome, value: value),
      );
      if (outcome == SysfsReadOutcome.readable) break;
      // Existing bool readers throw on malformed input rather than selecting a
      // later provider. Integer readers return null and continue discovery.
      if (kind == _ProbeValue.boolean &&
          outcome == SysfsReadOutcome.malformed &&
          stopOnMalformed) {
        break;
      }
    }
    return SysfsProbe(List.unmodifiable(reads));
  }

  static SysfsReadOutcome _readFailure(FileSystemException error) =>
      switch (error.osError?.errorCode) {
        2 || 20 => SysfsReadOutcome.missing, // ENOENT, ENOTDIR
        1 ||
        13 ||
        21 ||
        22 => SysfsReadOutcome.unreadable, // EPERM, EACCES, EISDIR, EINVAL
        _ => SysfsReadOutcome.unknown,
      };

  String _reportPath(String path) {
    if (path == _sysRoot || path.startsWith('$_sysRoot/')) {
      return '/sys${path.substring(_sysRoot.length)}';
    }
    if (path == _procRoot || path.startsWith('$_procRoot/')) {
      return '/proc${path.substring(_procRoot.length)}';
    }
    // Narrow injected roots can live outside sysRoot; do not export their
    // temporary or personal directory names.
    return '<custom-root>/${path.split('/').last}';
  }

  Future<SystemStatus> readSystemStatus() async {
    try {
      final powerProfile = await readPlatformProfile(forDisplay: true);
      return SystemStatus(
        updatedAt: DateTime.now(),
        powerProfile: powerProfile,
        error: powerProfile == null
            ? 'platform_profile is not available on this system.'
            : null,
      );
    } catch (error) {
      return SystemStatus(
        updatedAt: DateTime.now(),
        error: 'Failed to read system status: $error',
      );
    }
  }

  Stream<void> get platformProfileChanges => _profileChanges.stream;
  bool get isWatchingPlatformProfile => _profileWatch != null;
  String? get watchedPlatformProfilePath => _watchedProfilePath;

  Future<List<_PlatformProfileCandidate>> _platformProfileCandidates() async {
    final classDirs = await _sortedPlatformProfileDirs(
      _sys('/sys/class/platform-profile'),
    );
    final gamezone = <_PlatformProfileCandidate>[];
    final classLegion = <_PlatformProfileCandidate>[];
    final otherClass = <_PlatformProfileCandidate>[];
    for (final dir in classDirs) {
      final name = await _readTrimmedFile('${dir.path}/name');
      final candidate = (
        profilePath: '${dir.path}/profile',
        choicesPath: '${dir.path}/choices',
        namePath: '${dir.path}/name',
        fallbackProviderName: name,
      );
      if (name == 'lenovo-wmi-gamezone') {
        gamezone.add(candidate);
      } else if (name == 'lenovo-legion') {
        classLegion.add(candidate);
      } else {
        otherClass.add(candidate);
      }
    }
    final legionDevice = <_PlatformProfileCandidate>[];
    for (final root in _legionPlatformRoots) {
      for (final dir in await _sortedPlatformProfileDirs(
        '$root/platform-profile',
      )) {
        legionDevice.add((
          profilePath: '${dir.path}/profile',
          choicesPath: '${dir.path}/choices',
          namePath: '${dir.path}/name',
          fallbackProviderName: 'lenovo-legion',
        ));
      }
    }
    return [
      ...gamezone,
      ...classLegion,
      ...legionDevice,
      ...otherClass,
      (
        profilePath: _sys(_platformProfilePath),
        choicesPath: _sys(_platformProfileChoicesPath),
        namePath: null,
        fallbackProviderName: 'acpi_platform_profile',
      ),
    ];
  }

  Future<String?> _resolvePlatformProfilePath() async {
    for (final candidate in await _platformProfileCandidates()) {
      final value = await _readTrimmedFile(candidate.profilePath);
      if (value != null) return candidate.profilePath;
    }
    return null;
  }

  Future<String?> readPlatformProfile({bool forDisplay = false}) async {
    if (!forDisplay) {
      for (final candidate in await _platformProfileCandidates()) {
        final value = await _readTrimmedFile(candidate.profilePath);
        if (value != null) return value;
      }
      return null;
    }
    final path = await _resolvePlatformProfilePath();
    if (path == null) return null;
    return _readProfileSetting(path, watchPath: path);
  }

  /// Linux notifies the active platform profile file when the profile changes,
  /// including changes from the firmware hotkey. Fan limits depend on it.
  Future<String?> _readProfileSetting(String path, {String? watchPath}) async {
    if (_closed) return null;
    final targetWatch =
        watchPath ?? _watchedProfilePath ?? await _resolvePlatformProfilePath();
    if (targetWatch == null) return _readTrimmedFile(path);
    if (_closed) return null;
    if (_profileWatch != null && _watchedProfilePath != targetWatch) {
      final previous = _profileWatch;
      _profileWatch = null;
      _watchedProfilePath = null;
      await previous?.cancel();
      if (_closed) return null;
    }
    if (_profileWatch == null) {
      final profile = File(targetWatch);
      if (!profile.existsSync()) return _readTrimmedFile(path);
      try {
        _profileWatch = profile.watch().listen(
          (_) => invalidateProfileReadings(),
          onError: (Object error) => _forgetProfileWatch(),
          onDone: _forgetProfileWatch,
          cancelOnError: true,
        );
        _watchedProfilePath = targetWatch;
      } on FileSystemException {
        return _readTrimmedFile(path);
      }
    }
    final pending = _profileReadings[path] ??= _readTrimmedFile(path);
    final value = await pending;
    if (value == null && identical(_profileReadings[path], pending)) {
      _profileReadings.remove(path);
    }
    return value;
  }

  void invalidateProfileReadings() {
    _profileReadings.clear();
    if (!_closed) _profileChanges.add(null);
  }

  void _forgetProfileWatch() {
    _profileWatch = null;
    _watchedProfilePath = null;
    invalidateProfileReadings();
  }

  Future<void> close() async {
    _closed = true;
    await _profileWatch?.cancel();
    await _profileChanges.close();
    _forgetProfileWatch();
  }

  Future<List<String>> readPlatformProfileChoices() async {
    for (final candidate in await _platformProfileCandidates()) {
      final raw = await _readTrimmedFile(candidate.choicesPath);
      if (raw == null || raw.isEmpty) continue;

      final values = <String>[];
      for (final token in raw.split(RegExp(r'\s+'))) {
        final cleaned = token.replaceAll('[', '').replaceAll(']', '').trim();
        if (cleaned.isEmpty || values.contains(cleaned)) {
          continue;
        }
        values.add(cleaned);
      }
      if (values.isNotEmpty) return values;
    }
    return const [];
  }

  Future<bool?> readHybridMode() async {
    return _readLegionBoolFile('gsync');
  }

  static const String _defaultGraphicsStateDir = '/var/lib/legion-graphics';
  static const String _defaultLocalUnitsDir = '/etc/systemd/system.attached';
  static const List<String> _defaultSystemUnitsDirs = [
    '/etc/systemd/system',
    '/usr/local/lib/systemd/system',
    '/usr/lib/systemd/system',
    '/lib/systemd/system',
  ];
  static const String _defaultSystemdRuntimeDir = '/run/systemd/system';
  static const String _defaultBootPath =
      '/run/current-system/sw/bin:/usr/local/bin:/usr/bin:/bin';
  static const String _graphicsUnitName = 'legion-graphics.service';
  static const List<String> _graphicsUnitOwners = [
    '# Managed by legion-control-helper graphics boot-support.',
    '# Managed by legion_cli graphics-mode boot-support.',
    '# Installed by legion_cli for AppImage graphics boot support.',
  ];

  /// Reads graphics-mode state, PCI dGPU topology, boot-support unit links,
  /// and pending/default policies from sysfs and `/var/lib/legion-graphics`.
  ///
  /// Returns `null` when the firmware exposes neither `gsync` nor `igpumode`.
  /// Throws [FormatException] when an advertised `igpumode` value is invalid so
  /// callers fail closed.
  Future<GraphicsModeStatus?> readGraphicsModeStatus({
    String stateDir = _defaultGraphicsStateDir,
    String localUnitsDir = _defaultLocalUnitsDir,
    List<String> systemUnitsDirs = _defaultSystemUnitsDirs,
    String systemdRuntimeDir = _defaultSystemdRuntimeDir,
    String bootPath = _defaultBootPath,
  }) async {
    final mux = await _supportsLegionAttribute('gsync');
    final policy = await _supportsLegionAttribute('igpumode');
    final availableModes = <GraphicsMode>[
      if (policy) ...[
        GraphicsMode.hybrid,
        GraphicsMode.hybridIgpuOnly,
        GraphicsMode.hybridAuto,
      ] else if (mux)
        GraphicsMode.hybrid,
      if (mux) GraphicsMode.discrete,
    ];
    if (availableModes.isEmpty) return null;

    GraphicsMode selectedMode;
    final gsync = mux ? await _readLegionAttribute('gsync') : null;
    if (availableModes.contains(GraphicsMode.discrete) && gsync == '0') {
      selectedMode = GraphicsMode.discrete;
    } else if (!availableModes.contains(GraphicsMode.hybridIgpuOnly)) {
      selectedMode = GraphicsMode.hybrid;
    } else {
      final rawIgpuMode = await _readLegionAttribute('igpumode');
      final parsed = rawIgpuMode == null ? null : int.tryParse(rawIgpuMode);
      selectedMode = switch (parsed) {
        0 => GraphicsMode.hybrid,
        1 => GraphicsMode.hybridIgpuOnly,
        2 => GraphicsMode.hybridAuto,
        _ => throw FormatException(
          'Unknown firmware iGPU mode: ${rawIgpuMode ?? '(missing)'}',
        ),
      };
    }

    final effectiveState = await _readNvidiaDgpuTopology();
    final expectedState = selectedMode == GraphicsMode.hybridIgpuOnly
        ? DgpuTopology.detached
        : DgpuTopology.attached;

    final productName = await _readTrimmedFile(
      '${_sys(_dmiPath)}/product_name',
    );
    final biosVersion = await _readTrimmedFile(
      '${_sys(_dmiPath)}/bios_version',
    );
    final supportsIgpuDisconnect =
        productName == '82Y4' &&
        biosVersion != null &&
        biosVersion.startsWith('M1CN') &&
        policy;

    final pendingFile = File('$stateDir/igpu-only-request');
    final pendingMode =
        await pendingFile.exists() ? GraphicsMode.hybridIgpuOnly : null;
    final bootDefault = await _readTrimmedFile('$stateDir/boot-default');
    final alwaysStartIgpuOnly =
        bootDefault == GraphicsMode.hybridIgpuOnly.wireValue;

    final enabledUnitLinks = await _enabledGraphicsUnitLinks(
      systemUnitsDirs: systemUnitsDirs,
      localUnitsDir: localUnitsDir,
    );
    final localUnitPath = '$localUnitsDir/$_graphicsUnitName';
    final localWantsLink =
        '$localUnitsDir/display-manager.service.wants/$_graphicsUnitName';
    final appImageEnabled =
        await _hasGraphicsUnitOwner(localUnitPath) &&
        await _isEnabledUnitLink(localWantsLink);

    final hasSystemd = await Directory(systemdRuntimeDir).exists();
    final hasLsof = await _graphicsBootHasLsof(
      enabledUnitLinks: enabledUnitLinks,
      bootPath: bootPath,
    );
    final setupUnavailable = !supportsIgpuDisconnect
        ? GraphicsBootSetupUnavailable.unsupportedModel
        : !hasSystemd
        ? GraphicsBootSetupUnavailable.missingSystemd
        : !hasLsof
        ? GraphicsBootSetupUnavailable.missingLsof
        : null;

    return GraphicsModeStatus(
      selectedMode: selectedMode,
      effectiveState: effectiveState,
      expectedState: expectedState,
      reconciliation: effectiveState == expectedState
          ? GraphicsReconciliation.settled
          : GraphicsReconciliation.needed,
      clientInspectionComplete: false,
      activeClients: const [],
      availableModes: List.unmodifiable(availableModes),
      reconciliationAttempts: null,
      pendingMode: pendingMode,
      supportsLiveSwitch: supportsIgpuDisconnect,
      bootSupport: GraphicsBootSupport(
        enabled: supportsIgpuDisconnect && hasSystemd && enabledUnitLinks.isNotEmpty,
        appImageEnabled: appImageEnabled,
        setupUnavailable: setupUnavailable,
        alwaysStartIgpuOnly: alwaysStartIgpuOnly,
      ),
    );
  }

  Future<bool> _supportsLegionAttribute(String attribute) async {
    for (final root in _legionPlatformRoots) {
      final raw = await _readTrimmedFile('$root/issupport$attribute');
      if (raw == null) continue;
      final flag = int.tryParse(raw);
      if (flag == null || flag <= 0) return false;
      return await File('$root/$attribute').exists();
    }
    return false;
  }

  Future<String?> _readLegionAttribute(String attribute) async {
    for (final path in _legionPaths(attribute)) {
      final value = await _readTrimmedFile(path);
      if (value != null) return value;
    }
    return null;
  }

  Future<DgpuTopology> _readNvidiaDgpuTopology() async {
    final devicesDir = Directory(_sys('/sys/bus/pci/devices'));
    if (!await devicesDir.exists()) return DgpuTopology.detached;
    final functions = <Directory>[];
    try {
      await for (final entity in devicesDir.list(followLinks: false)) {
        final vendor = await _readTrimmedFile('${entity.path}/vendor');
        if (vendor == '0x10de') {
          functions.add(Directory(entity.path));
        }
      }
    } on FileSystemException {
      return DgpuTopology.unknown;
    }
    if (functions.isEmpty) return DgpuTopology.detached;
    var hasDisplay = false;
    var allBound = true;
    for (final device in functions) {
      final devClass = await _readTrimmedFile('${device.path}/class');
      if (devClass != null && devClass.startsWith('0x03')) {
        hasDisplay = true;
      }
      final driverType = await FileSystemEntity.type(
        '${device.path}/driver',
        followLinks: false,
      );
      if (driverType != FileSystemEntityType.link) {
        allBound = false;
      }
    }
    return hasDisplay && allBound
        ? DgpuTopology.attached
        : DgpuTopology.partial;
  }

  Future<List<String>> _enabledGraphicsUnitLinks({
    required List<String> systemUnitsDirs,
    required String localUnitsDir,
  }) async {
    final links = <String>[];
    for (final dir in [...systemUnitsDirs, localUnitsDir]) {
      final link = '$dir/display-manager.service.wants/$_graphicsUnitName';
      if (await _isEnabledUnitLink(link)) links.add(link);
    }
    return links;
  }

  Future<bool> _isEnabledUnitLink(String path) async {
    final linkType = await FileSystemEntity.type(path, followLinks: false);
    if (linkType != FileSystemEntityType.link) return false;
    final targetType = await FileSystemEntity.type(path, followLinks: true);
    return targetType == FileSystemEntityType.file;
  }

  Future<bool> _hasGraphicsUnitOwner(String path) async {
    final type = await FileSystemEntity.type(path, followLinks: false);
    if (type != FileSystemEntityType.file) return false;
    try {
      final text = await File(path).readAsString();
      final firstLine = text.split('\n').first.trimRight();
      return _graphicsUnitOwners.contains(firstLine);
    } on FileSystemException {
      return false;
    }
  }

  Future<bool> _graphicsBootHasLsof({
    required List<String> enabledUnitLinks,
    required String bootPath,
  }) async {
    if (enabledUnitLinks.isEmpty) {
      return _hasExecutableInPath('lsof', bootPath);
    }
    for (final link in enabledUnitLinks) {
      final unitPath = await _parseGraphicsUnitPath(link, bootPath);
      if (await _hasExecutableInPath('lsof', unitPath)) return true;
    }
    return false;
  }

  Future<String> _parseGraphicsUnitPath(
    String unitFile,
    String fallback,
  ) async {
    String text;
    try {
      text = await File(unitFile).readAsString();
    } on FileSystemException {
      return fallback;
    }
    var inService = false;
    String? configured;
    for (final rawLine in text.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#') || line.startsWith(';')) continue;
      if (line.startsWith('[') && line.endsWith(']')) {
        inService = line == '[Service]';
        continue;
      }
      if (!inService || !line.startsWith('Environment=')) continue;
      final value = line.substring('Environment='.length).trim();
      if (value.isEmpty) {
        configured = null;
        continue;
      }
      for (final token in _splitUnitEnvironment(value)) {
        if (token.startsWith('PATH=')) {
          configured = token.substring('PATH='.length);
        }
      }
    }
    return configured == null || configured.isEmpty ? fallback : configured;
  }

  static List<String> _splitUnitEnvironment(String value) {
    final tokens = <String>[];
    final current = StringBuffer();
    String? quote;
    for (var i = 0; i < value.length; i++) {
      final ch = value[i];
      if (ch == r'\' && quote != "'" && i + 1 < value.length) {
        current.write(value[++i]);
      } else if (quote != null) {
        if (ch == quote) {
          quote = null;
        } else {
          current.write(ch);
        }
      } else if (ch == '"' || ch == "'") {
        quote = ch;
      } else if (ch.trim().isEmpty) {
        if (current.isNotEmpty) {
          tokens.add(current.toString());
          current.clear();
        }
      } else {
        current.write(ch);
      }
    }
    if (current.isNotEmpty) tokens.add(current.toString());
    return tokens;
  }

  Future<bool> _hasExecutableInPath(String name, String searchPath) async {
    const executeBits = 0x49;
    for (final dir in searchPath.split(':')) {
      if (dir.isEmpty) continue;
      final candidate = '$dir/$name';
      try {
        final stat = await FileStat.stat(candidate);
        if (stat.type == FileSystemEntityType.file &&
            (stat.mode & executeBits) != 0) {
          return true;
        }
      } on FileSystemException {
        continue;
      }
    }
    return false;
  }

  Future<bool?> readOverdriveMode() async {
    return _readLegionBoolFile('overdrive');
  }

  Future<bool?> readBatteryConservationMode() async {
    return await _readIdeapadBool(_batteryConservationPath) ??
        await _readLegionBoolFile('battery_conservation');
  }

  Future<bool?> readRapidChargingMode() async {
    return _readLegionBoolFile('rapidcharge');
  }

  Future<bool?> readAlwaysOnUsbChargingMode() async {
    return _readIdeapadBool(_alwaysOnUsbChargingPath);
  }

  Future<bool?> readTouchpadMode() async {
    return await _readIdeapadBool(_touchpadIdeapadPath) ??
        await _readLegionBoolFile('touchpad');
  }

  Future<bool?> readWinKeyMode() async {
    return _readLegionBoolFile('winkey');
  }

  Future<bool?> readCameraPowerMode() async {
    return _readIdeapadBool(_cameraPowerPath);
  }

  Future<bool?> readFnLockMode() async {
    return await _readIdeapadBool(_fnLockPath) ??
        await _readLegionBoolFile('fn_lock');
  }

  Future<bool?> readWhiteKeyboardBacklightMode() async {
    return _readLedBrightness(_whiteKeyboardBacklightPath);
  }

  Future<bool?> readYLogoLightMode() async {
    return _readLedBrightness(_yLogoLightPath);
  }

  Future<bool?> readIoPortLightMode() async {
    return _readLedBrightness(_ioPortLightPath);
  }

  Future<bool?> readOnPowerSupplyMode() async {
    final acDir = await _powerSupplyDirOfType('Mains');
    if (acDir != null) {
      final online = await readIntFile('$acDir/online');
      if (online != null) return online == 1;
    }
    return _readBoolFromPaths([
      _sys(_onPowerSupplyAdp0Path),
      _sys(_onPowerSupplyAcPath),
    ]);
  }

  /// Battery charge percentage (0–100) from the discovered battery supply.
  Future<int?> readBatteryPercent() async =>
      readIntFile('${await _batteryBase()}/capacity');

  /// Battery charge status (e.g. 'Charging', 'Discharging', 'Full').
  Future<String?> readBatteryStatus() async =>
      _readTrimmedFile('${await _batteryBase()}/status');

  /// Base dir of the first Battery-type power supply (BAT0, BAT1, …), falling
  /// back to the legacy fixed path when discovery finds nothing.
  Future<String> _batteryBase() async =>
      (await _powerSupplyDirOfType('Battery')) ?? _sys(_legacyBatteryPath);

  /// First `/sys/class/power_supply/*` whose `type` equals [type] (e.g.
  /// 'Battery', 'Mains'). Cached per type so the directory scan runs once.
  Future<String?> _powerSupplyDirOfType(String type) async {
    if (_powerSupplyDirCache.containsKey(type)) {
      return _powerSupplyDirCache[type];
    }
    String? found;
    try {
      final root = Directory(_sys('/sys/class/power_supply'));
      if (root.existsSync()) {
        for (final entry in await _sortedDirectories(root.path)) {
          if (await _readTrimmedFile('${entry.path}/type') == type) {
            found = entry.path;
            break;
          }
        }
      }
    } catch (_) {}
    _powerSupplyDirCache[type] = found;
    return found;
  }

  Future<bool?> readLockFanControllerMode() async {
    return _readLegionBoolFile('lockfancontroller');
  }

  Future<bool?> readMaximumFanSpeedMode() async {
    return _readLegionBoolFile('fan_fullspeed');
  }

  Future<bool?> readMiniFanCurveMode() async {
    final hwmonPath = await _findFanHwmonDir();
    if (hwmonPath == null) {
      return null;
    }

    return _readBoolFile('${hwmonPath}minifancurve');
  }

  Future<FanCurve?> readFanCurve({bool forDisplay = false}) async {
    final hwmonPath = await _findFanHwmonDir();
    if (hwmonPath == null) {
      return null;
    }

    final rawUnit = await _readFirstLegionAttribute('fancurve_speed_unit');
    final unit = _parseFanSpeedUnit(rawUnit);
    final pointCountRaw = await _readTrimmedFile(
      '${hwmonPath}auto_points_size',
    );
    final pointCount = pointCountRaw == null
        ? null
        : int.tryParse(pointCountRaw);
    if (pointCountRaw != null &&
        (pointCount == null || pointCount <= 0 || pointCount > 10)) {
      return null;
    }
    final count = pointCount ?? 10;

    // Speed-only WMI tables share one PWM value across the fans. Decode the
    // advertised unit before looking up each fan's nominal firmware RPM.
    if (unit == FanSpeedUnit.level ||
        (await File('${hwmonPath}pwm1_auto_point1_pwm').exists() &&
            !await File('${hwmonPath}pwm1_auto_point1_temp').exists())) {
      final fan1Raw = await _readFirstLegionAttribute(
        'fan1_level_rpm_table',
        cacheForProfile: forDisplay,
      );
      final fan2Raw = await _readFirstLegionAttribute(
        'fan2_level_rpm_table',
        cacheForProfile: forDisplay,
      );
      final fan1Table = _readLevelRpmTableValue(fan1Raw ?? '');
      final fan2Table = _readLevelRpmTableValue(fan2Raw ?? '');
      final fan1Max = await _fanMaximum(hwmonPath, 1, forDisplay: forDisplay);
      final points = <FanCurvePoint>[];
      for (var i = 1; i <= count; i++) {
        final value = await readIntFile('${hwmonPath}pwm1_auto_point${i}_pwm');
        if (value == null || value < 0 || value > 255) return null;
        final level = unit == FanSpeedUnit.level
            ? (value * 10 + 127) ~/ 255
            : null;
        points.add(
          FanCurvePoint(
            fan1Level: level,
            fan1Pwm: value,
            fan1Rpm: level != null
                ? _rpmForLevel(level, fan1Table)
                : unit == FanSpeedUnit.rpm && fan1Max != null && fan1Max > 0
                ? _pwmToRpm(value, fan1Max, FanSpeedUnit.rpm)
                : null,
            fan2Rpm: level == null ? null : _rpmForLevel(level, fan2Table),
          ),
        );
      }
      if (points.isEmpty) return null;
      return FanCurve(
        name: 'custom',
        points: List.unmodifiable(points),
        schema: FanCurveSchema.speedOnly,
        speedUnit: unit,
        activePointCount: count,
        fan1LevelRpmTable: fan1Table,
        fan2LevelRpmTable: fan2Table,
        writeStatus: unit == FanSpeedUnit.level
            ? await _levelCurveWriteStatus(
                fan1Max: fan1Max,
                fan1Table: fan1Table,
                forDisplay: forDisplay,
              )
            : FanCurveWriteStatus.unsupported,
      );
    }

    final resolvedUnit = rawUnit == null ? FanSpeedUnit.rpm : unit;
    final fan1Max = await _fanMaximum(hwmonPath, 1, forDisplay: forDisplay);
    final fan2Max = await _fanMaximum(hwmonPath, 2, forDisplay: forDisplay);

    if (fan1Max == null || fan1Max <= 0 || fan2Max == null || fan2Max <= 0) {
      return null;
    }

    final points = <FanCurvePoint>[];
    for (var i = 1; i <= count; i++) {
      final values = await Future.wait([
        readIntFile('${hwmonPath}pwm1_auto_point${i}_pwm'),
        readIntFile('${hwmonPath}pwm2_auto_point${i}_pwm'),
        readIntFile('${hwmonPath}pwm1_auto_point${i}_temp_hyst'),
        readIntFile('${hwmonPath}pwm1_auto_point${i}_temp'),
        readIntFile('${hwmonPath}pwm2_auto_point${i}_temp_hyst'),
        readIntFile('${hwmonPath}pwm2_auto_point${i}_temp'),
        readIntFile('${hwmonPath}pwm3_auto_point${i}_temp_hyst'),
        readIntFile('${hwmonPath}pwm3_auto_point${i}_temp'),
        readIntFile('${hwmonPath}pwm1_auto_point${i}_accel'),
        readIntFile('${hwmonPath}pwm1_auto_point${i}_decel'),
      ]);
      if (values.any((value) => value == null)) return null;
      final [
        pwm1!,
        pwm2!,
        cpuLower!,
        cpuUpper!,
        gpuLower!,
        gpuUpper!,
        icLower!,
        icUpper!,
        accel!,
        decel!,
      ] = values;
      if (!_validPwm(pwm1) ||
          !_validPwm(pwm2) ||
          !_validTemperatureRange(cpuLower, cpuUpper) ||
          !_validTemperatureRange(gpuLower, gpuUpper) ||
          !_validTemperatureRange(icLower, icUpper)) {
        return null;
      }

      points.add(
        FanCurvePoint(
          fan1Rpm: _pwmToRpm(pwm1, fan1Max, resolvedUnit),
          fan2Rpm: _pwmToRpm(pwm2, fan2Max, resolvedUnit),
          cpuLowerTemp: cpuLower,
          cpuUpperTemp: cpuUpper,
          gpuLowerTemp: gpuLower,
          gpuUpperTemp: gpuUpper,
          icLowerTemp: icLower,
          icUpperTemp: icUpper,
          accel: accel,
          decel: decel,
        ),
      );
    }

    if (pointCount == null) {
      while (points.isNotEmpty && _isEmptyFullPoint(points.last)) {
        points.removeLast();
      }
    }

    if (!_usableFanCurve(points)) return null;
    final miniFanCurve = await _readOptionalBoolFile(
      '${hwmonPath}minifancurve',
    );
    return FanCurve(
      name: 'custom',
      points: List.unmodifiable(points),
      enableMiniFanCurve: miniFanCurve ?? true,
      fan1MaxRpm: fan1Max,
      fan2MaxRpm: fan2Max,
      speedUnit: resolvedUnit,
      activePointCount: points.length,
      // Preserve the existing full-schema editor. In the reviewed backend all
      // unvalidated-write model configurations use speed-only tables above.
      // Supported here describes the app contract, not hardware qualification.
      writeStatus: rawUnit != null && unit == FanSpeedUnit.unknown
          ? FanCurveWriteStatus.unsupported
          : FanCurveWriteStatus.supported,
    );
  }

  Future<String?> _readFirstLegionAttribute(
    String attribute, {
    bool cacheForProfile = false,
  }) async {
    for (final path in _legionPaths(attribute)) {
      final value = cacheForProfile
          ? await _readProfileSetting(path)
          : await _readTrimmedFile(path);
      if (value != null) return value;
    }
    return null;
  }

  static FanSpeedUnit _parseFanSpeedUnit(String? value) => switch (value) {
    'rpm' => FanSpeedUnit.rpm,
    'percent' => FanSpeedUnit.percent,
    'level' => FanSpeedUnit.level,
    _ => FanSpeedUnit.unknown,
  };

  static List<int>? _readLevelRpmTableValue(String raw) {
    if (raw.trim().isEmpty) return null;
    final values = raw.trim().split(RegExp(r'\s+')).map(int.tryParse).toList();
    if (values.length > 10 ||
        values.any((value) => value == null || value < 0)) {
      return null;
    }
    final ladder = values.cast<int>();
    if (ladder.last <= 0) return null;
    for (var i = 1; i < ladder.length; i++) {
      if (ladder[i] < ladder[i - 1]) return null;
    }
    return List.unmodifiable(ladder);
  }

  // Upstream's ladder entry zero describes level 1; level 0 is fan stop.
  static int? _rpmForLevel(int level, List<int>? ladder) => level == 0
      ? 0
      : ladder != null && level <= ladder.length
      ? ladder[level - 1]
      : null;

  Future<bool?> readCpuOverclockMode() async {
    return _readLegionBoolFile('cpu_oc');
  }

  Future<bool?> readGpuOverclockMode() async {
    return _readLegionBoolFile('gpu_oc');
  }

  /// Current CPU fan speed in RPM. Returns null if unavailable.
  Future<int?> readFan1Rpm() async {
    return _readFanRpm(1);
  }

  /// Current GPU fan speed in RPM. Returns null if unavailable.
  Future<int?> readFan2Rpm() async {
    return _readFanRpm(2);
  }

  /// Optional third fan speed in RPM. Returns null when the model does not
  /// expose firmware fan 4 as a hwmon fan3 input.
  Future<int?> readFan3Rpm() async {
    return _readFanRpm(3);
  }

  Future<int?> readFan1MaxRpm() => _readFanMaxRpm(1);

  Future<int?> readFan2MaxRpm() => _readFanMaxRpm(2);

  Future<int?> readFan3MaxRpm() => _readFanMaxRpm(3);

  /// CPU package temperature in °C. Returns null if unavailable.
  Future<double?> readCpuTempC() async {
    // legion_hwmon's labeled CPU sensor is the controller's dedicated CPU
    // reading and avoids presenting the same ACPI temperature as the system.
    return await _readHwmonTempC(
          driverNames: const {'legion_hwmon'},
          label: 'CPU Temperature',
        ) ??
        // Prefer the dedicated CPU sensor (Intel coretemp / AMD k10temp).
        await _readHwmonTempC(
          driverNames: const {'coretemp', 'k10temp'},
          label: 'Package id 0',
          fallbackIndex: 1,
        );
  }

  /// AMD GPU temperature for history when the attributed readers have no value.
  Future<double?> readGpuTempC() => _readHwmonTempC(
    driverNames: const {'amdgpu', 'radeon'},
    fallbackIndex: 1,
  );

  // ── CPU utilisation ──────────────────────────────────────────────────────

  /// CPU utilization percentage (0–100) from /proc/stat deltas, or null when
  /// /proc/stat is unreadable.
  Future<double?> readCpuUtilisationPercent() async {
    try {
      final line1 = await _readFirstCpuStatLine();
      if (line1 == null) return null;
      await Future.delayed(const Duration(milliseconds: 200));
      final line2 = await _readFirstCpuStatLine();
      if (line2 == null) return null;

      final fields1 = line1
          .split(RegExp(r'\s+'))
          .skip(1)
          .map(int.parse)
          .toList();
      final fields2 = line2
          .split(RegExp(r'\s+'))
          .skip(1)
          .map(int.parse)
          .toList();

      final idle1 = fields1.length > 3 ? fields1[3] : 0;
      final idle2 = fields2.length > 3 ? fields2[3] : 0;
      final total1 = fields1.fold(0, (a, b) => a + b);
      final total2 = fields2.fold(0, (a, b) => a + b);

      final totalDelta = total2 - total1;
      final idleDelta = idle2 - idle1;

      if (totalDelta <= 0) return null;

      return (1.0 - idleDelta / totalDelta) * 100.0;
    } catch (_) {
      return null;
    }
  }

  // ── CPU clock ─────────────────────────────────────────────────────────────

  /// Policy readings from the configured CPU frequency domain (policy0 by default).
  Future<CpuPolicySnapshot?> readCpuPolicySnapshot() async {
    final driver = await _readTrimmedFile('$_cpuPolicyRoot/scaling_driver');
    final pstateStatus = await _readTrimmedFile('$_amdPstateRoot/status');
    final governor = await _readTrimmedFile('$_cpuPolicyRoot/scaling_governor');
    final energyPreference = await _readTrimmedFile(
      '$_cpuPolicyRoot/energy_performance_preference',
    );
    final policyBoost = await _readOptionalBoolFile('$_cpuPolicyRoot/boost');
    final globalBoost =
        policyBoost ?? await _readOptionalBoolFile('$_cpuFreqRoot/boost');
    final minimumFrequency = await readIntFile(
      '$_cpuPolicyRoot/scaling_min_freq',
    );
    final maximumFrequency = await readIntFile(
      '$_cpuPolicyRoot/scaling_max_freq',
    );

    final snapshot = CpuPolicySnapshot(
      driver: driver,
      pstateStatus: pstateStatus,
      governor: governor,
      energyPerformancePreference: energyPreference,
      boostEnabled: globalBoost,
      minimumFrequencyKhz: minimumFrequency,
      maximumFrequencyKhz: maximumFrequency,
    );
    return snapshot.hasData ? snapshot : null;
  }

  /// Average clock speed across all online CPUs in GHz.
  Future<double?> readAverageCpuClockGhz() async {
    try {
      var paths = _cpuFreqPathsCache;
      if (paths == null) {
        final cpuDir = Directory(_sys('/sys/devices/system/cpu'));
        if (!await cpuDir.exists()) return null;
        final discovered = <String>[];
        await for (final entity in cpuDir.list()) {
          if (entity is! Directory) continue;
          final name = entity.path.split('/').last;
          if (!_cpuDirPattern.hasMatch(name)) continue;
          discovered.add('${entity.path}/cpufreq/scaling_cur_freq');
        }
        if (discovered.isEmpty) return null;
        paths = List.unmodifiable(discovered);
        _cpuFreqPathsCache = paths;
      }

      final clocks = <int>[];
      for (final freqPath in paths) {
        final val = await readIntFile(freqPath);
        if (val != null && val > 0) clocks.add(val);
      }
      if (clocks.isEmpty) return null;
      final avgKhz = clocks.fold(0, (a, b) => a + b) / clocks.length;
      return avgKhz / 1e6; // kHz → GHz
    } catch (_) {
      return null;
    }
  }

  // ── Battery detail ────────────────────────────────────────────────────────

  /// Cycle count from the discovered battery's `cycle_count` file.
  Future<int?> readBatteryCycleCount() async {
    return readIntFile('${await _batteryBase()}/cycle_count');
  }

  /// Battery full charge capacity in Wh.
  Future<double?> readBatteryFullCapacityWh() async {
    final energyFull = await readIntFile('${await _batteryBase()}/energy_full');
    if (energyFull != null) return energyFull / 1e6;
    final chargeFull = await readIntFile('${await _batteryBase()}/charge_full');
    final voltageNow = await readIntFile('${await _batteryBase()}/voltage_now');
    if (chargeFull != null && voltageNow != null) {
      return (chargeFull / 1e6) * (voltageNow / 1e6);
    }
    return null;
  }

  /// Battery design capacity in Wh.
  Future<double?> readBatteryDesignCapacityWh() async {
    if (_batteryDesignCapacityWhCache case final cached?) return cached;
    final energyDesign = await readIntFile(
      '${await _batteryBase()}/energy_full_design',
    );
    if (energyDesign != null) {
      return _batteryDesignCapacityWhCache = energyDesign / 1e6;
    }
    final chargeDesign = await readIntFile(
      '${await _batteryBase()}/charge_full_design',
    );
    final voltageNow = await readIntFile('${await _batteryBase()}/voltage_now');
    if (chargeDesign != null && voltageNow != null) {
      return _batteryDesignCapacityWhCache =
          (chargeDesign / 1e6) * (voltageNow / 1e6);
    }
    return null;
  }

  /// Battery current capacity in Wh.
  Future<double?> readBatteryCurrentCapacityWh() async {
    final energyNow = await readIntFile('${await _batteryBase()}/energy_now');
    if (energyNow != null) return energyNow / 1e6;
    final chargeNow = await readIntFile('${await _batteryBase()}/charge_now');
    final voltageNow = await readIntFile('${await _batteryBase()}/voltage_now');
    if (chargeNow != null && voltageNow != null) {
      return (chargeNow / 1e6) * (voltageNow / 1e6);
    }
    return null;
  }

  /// Battery power draw in watts (positive = discharging, negative = charging).
  Future<double?> readBatteryPowerDrawW() async {
    final powerNow = await readIntFile('${await _batteryBase()}/power_now');
    if (powerNow != null) {
      final status = await _readTrimmedFile('${await _batteryBase()}/status');
      final sign = status == 'Charging' ? -1.0 : 1.0;
      return sign * powerNow / 1e6;
    }
    final currentNow = await readIntFile('${await _batteryBase()}/current_now');
    final voltageNow = await readIntFile('${await _batteryBase()}/voltage_now');
    if (currentNow != null && voltageNow != null) {
      final status = await _readTrimmedFile('${await _batteryBase()}/status');
      final sign = status == 'Charging' ? -1.0 : 1.0;
      return sign * (currentNow / 1e6) * (voltageNow / 1e6);
    }
    return null;
  }

  /// Battery temperature in °C (from power_supply temp file, tenths of °C).
  Future<double?> readBatteryTempC() async {
    final raw = await readIntFile('${await _batteryBase()}/temp');
    if (raw != null) return raw / 10.0;
    return null;
  }

  Future<double?> readBatteryVoltageV() async {
    final raw = await readIntFile('${await _batteryBase()}/voltage_now');
    return raw == null ? null : raw / 1e6;
  }

  Future<String?> readBatteryManufacturer() => _readCachedText(
    'battery:manufacturer',
    () async => _readTrimmedFile('${await _batteryBase()}/manufacturer'),
  );

  Future<String?> readBatteryModelName() => _readCachedText(
    'battery:model_name',
    () async => _readTrimmedFile('${await _batteryBase()}/model_name'),
  );

  Future<String?> readBatterySerialNumber() => _readCachedText(
    'battery:serial_number',
    () async => _readTrimmedFile('${await _batteryBase()}/serial_number'),
  );

  // ── Board / disk temperatures ─────────────────────────────────────────────

  /// Motherboard temperature in °C via hwmon (e.g. acpitz, it87, nct6775).
  Future<double?> readMotherboardTempC() => _readHwmonTempC(
    driverNames: const {'acpitz', 'it87', 'nct6775', 'nct6776', 'nct6779'},
    fallbackIndex: 1,
  );

  /// Primary disk temperature in °C via hwmon (NVMe or SATA).
  Future<double?> readDiskTempC() => _readHwmonTempC(
    driverNames: const {'nvme', 'drivetemp'},
    fallbackIndex: 1,
  );

  // ── Device identity (DMI) ─────────────────────────────────────────────────

  Future<String?> readDeviceProductFamily() => _readCachedText(
    'dmi:product_family',
    () => _readTrimmedFile('${_sys(_dmiPath)}/product_family'),
  );

  Future<String?> readDeviceProductName() => _readCachedText(
    'dmi:product_name',
    () => _readTrimmedFile('${_sys(_dmiPath)}/product_name'),
  );

  Future<String?> readDeviceSerial() => _readCachedText(
    'dmi:product_serial',
    () => _readTrimmedFile('${_sys(_dmiPath)}/product_serial'),
  );

  Future<String?> readBiosVersion() => _readCachedText(
    'dmi:bios_version',
    () => _readTrimmedFile('${_sys(_dmiPath)}/bios_version'),
  );

  // ── CPU identity ──────────────────────────────────────────────────────────

  /// CPU model name from /proc/cpuinfo.
  Future<String?> readCpuName() =>
      _readCachedText('proc:cpuinfo_model', () async {
        try {
          final file = File(_proc('/proc/cpuinfo'));
          if (!await file.exists()) return null;
          await for (final line
              in file
                  .openRead()
                  .transform(utf8.decoder)
                  .transform(const LineSplitter())) {
            if (line.startsWith('model name')) {
              final parts = line.split(':');
              if (parts.length >= 2) return parts.sublist(1).join(':').trim();
            }
          }
        } catch (_) {
          return null;
        }
        return null;
      });

  /// Kernel release string, e.g. `7.0.12`.
  Future<String?> readKernelRelease() => _readCachedText(
    'proc:osrelease',
    () => _readTrimmedFile(_proc('/proc/sys/kernel/osrelease')),
  );

  /// legion_laptop module version, or null when the module is absent.
  Future<String?> readLegionModuleVersion() async =>
      _readTrimmedFile(_sys('/sys/module/legion_laptop/version'));

  /// System uptime in seconds, or null if unreadable.
  Future<int?> readUptimeSeconds() async {
    final raw = await _readTrimmedFile(_proc('/proc/uptime'));
    if (raw == null) return null;
    final first = raw.split(RegExp(r'\s+')).first;
    return double.tryParse(first)?.round();
  }

  Future<String?> _readCachedText(
    String key,
    Future<String?> Function() reader,
  ) async {
    final cached = _staticTextCache[key];
    if (cached != null) return cached;
    final value = await reader();
    if (value != null) _staticTextCache[key] = value;
    return value;
  }

  Future<double?> _readHwmonTempC({
    required Set<String> driverNames,
    String? label,
    int fallbackIndex = 1,
  }) async {
    final sorted = driverNames.toList()..sort();
    final key = '${sorted.join(',')}|${label ?? ''}|$fallbackIndex';
    final cached = _hwmonTempPathCache.containsKey(key);
    var path = cached
        ? _hwmonTempPathCache[key]
        : await _findHwmonTempInput(
            driverNames: driverNames,
            label: label,
            fallbackIndex: fallbackIndex,
          );
    _hwmonTempPathCache[key] = path;
    var raw = path == null ? null : await readIntFile(path);
    if (cached && path != null && raw == null) {
      _hwmonTempPathCache.remove(key);
      path = await _findHwmonTempInput(
        driverNames: driverNames,
        label: label,
        fallbackIndex: fallbackIndex,
      );
      _hwmonTempPathCache[key] = path;
      raw = path == null ? null : await readIntFile(path);
    }
    return raw == null ? null : milliDegreesToC(raw);
  }

  Future<String?> _findHwmonTempInput({
    required Set<String> driverNames,
    String? label,
    int fallbackIndex = 1,
  }) async {
    final dir = Directory(_hwmonRoot);
    if (!await dir.exists()) return null;
    try {
      await for (final entity in dir.list(followLinks: true)) {
        if (entity is! Directory) continue;
        final nameFile = File('${entity.path}/name');
        if (!await nameFile.exists()) continue;
        final name = (await nameFile.readAsString()).trim().toLowerCase();
        if (!driverNames.contains(name)) continue;
        if (label != null) {
          for (var i = 1; i <= 32; i++) {
            final lf = File('${entity.path}/temp${i}_label');
            if (!await lf.exists()) continue;
            if ((await lf.readAsString()).trim() == label) {
              return '${entity.path}/temp${i}_input';
            }
          }
        }
        final fb = '${entity.path}/temp${fallbackIndex}_input';
        if (await File(fb).exists()) return fb;
      }
    } catch (_) {}
    return null;
  }

  Future<String?> _findFanHwmonDir() async {
    if (_fanHwmonDirCached) return _fanHwmonDir;
    for (final root in _fanHwmonRoots) {
      final hwmonDir = Directory(root);
      if (!await hwmonDir.exists()) {
        continue;
      }

      try {
        // The legion driver's hwmon entries are commonly symlinks into
        // /sys/class/hwmon. Follow them instead of discarding them as Links.
        for (final entity in await _sortedDirectories(hwmonDir.path)) {
          final name = entity.path.split('/').last;
          if (name.startsWith('hwmon')) {
            _fanHwmonDirCached = true;
            return _fanHwmonDir = '${entity.path}/';
          }
        }
      } catch (_) {
        continue;
      }
    }

    _fanHwmonDirCached = true;
    return _fanHwmonDir = null;
  }

  List<String> _legionPaths(String attribute) => [
    for (final root in _legionPlatformRoots) '$root/$attribute',
  ];

  Future<bool?> _readLegionBoolFile(String attribute) =>
      _readBoolFromPaths(_legionPaths(attribute));

  /// Reads a power or thermal limit, preferring mainline `lenovo-wmi-other`
  /// firmware-attributes before falling back to `legion_laptop` sysfs.
  ///
  /// When a mainline attribute returns `-EINVAL` for `current_value` (such as
  /// outside Custom mode), keeps its dynamic min/max/step metadata when the
  /// `legion_laptop` fallback supplies the current value.
  Future<PowerLimitSysfsReading?> readPowerLimit({
    required String legionAttribute,
    String? firmwareAttribute,
  }) async {
    ({int? minValue, int? maxValue, int? scalarIncrement})? fallbackBounds;
    if (firmwareAttribute != null) {
      for (final dir in await _lenovoWmiOtherDirs()) {
        final attrDir = '$dir/attributes/$firmwareAttribute';
        final current = await readIntFile('$attrDir/current_value');
        final minValue = await readIntFile('$attrDir/min_value');
        final maxValue = await readIntFile('$attrDir/max_value');
        final scalarIncrement = await readIntFile('$attrDir/scalar_increment');
        if (current != null) {
          return PowerLimitSysfsReading(
            value: current,
            minValue: minValue,
            maxValue: maxValue,
            scalarIncrement: scalarIncrement,
            provider: dir.split('/').last,
          );
        }
        if (fallbackBounds == null && minValue != null && maxValue != null) {
          fallbackBounds = (
            minValue: minValue,
            maxValue: maxValue,
            scalarIncrement: scalarIncrement,
          );
        }
      }
    }
    final legacyValue = await readLegionIntFile(legionAttribute);
    if (legacyValue == null) return null;
    return PowerLimitSysfsReading(
      value: legacyValue,
      minValue: fallbackBounds?.minValue,
      maxValue: fallbackBounds?.maxValue,
      scalarIncrement: fallbackBounds?.scalarIncrement,
      provider: 'legion_laptop',
    );
  }

  Future<List<String>> _lenovoWmiOtherDirs() async {
    final dirs = [
      for (final dir in await _sortedDirectories(
        _sys('/sys/class/firmware-attributes'),
      ))
        if (dir.path.split('/').last.startsWith('lenovo-wmi-other')) dir.path,
    ];
    dirs.sort((a, b) {
      final aIndex = _trailingIndex(
        a.split('/').last,
        _lenovoWmiOtherIndexPattern,
      );
      final bIndex = _trailingIndex(
        b.split('/').last,
        _lenovoWmiOtherIndexPattern,
      );
      final byIndex = aIndex.compareTo(bIndex);
      return byIndex != 0 ? byIndex : a.compareTo(b);
    });
    return dirs;
  }

  Future<List<Directory>> _sortedPlatformProfileDirs(String root) async {
    final dirs = [
      for (final dir in await _sortedDirectories(root))
        if (_platformProfileDirPattern.hasMatch(dir.path.split('/').last)) dir,
    ];
    dirs.sort((a, b) {
      final aIndex = _trailingIndex(
        a.path.split('/').last,
        _platformProfileDirPattern,
      );
      final bIndex = _trailingIndex(
        b.path.split('/').last,
        _platformProfileDirPattern,
      );
      final byIndex = aIndex.compareTo(bIndex);
      return byIndex != 0 ? byIndex : a.path.compareTo(b.path);
    });
    return dirs;
  }

  static int _trailingIndex(String name, RegExp pattern) {
    final match = pattern.firstMatch(name);
    if (match == null) return 0x7fffffff;
    return int.tryParse(match.group(1) ?? '') ?? 0x7fffffff;
  }

  Future<int?> readLegionIntFile(String attribute) async {
    for (final path in _legionPaths(attribute)) {
      final value = await readIntFile(path);
      if (value != null) return value;
    }
    return null;
  }

  Future<int?> _readFanRpm(int fanNumber) async {
    for (final path in await _fanRpmPaths(fanNumber)) {
      final rpm = await readIntFile(path);
      if (rpm != null) return rpm;
    }
    return null;
  }

  Future<List<String>> _fanRpmPaths(int fanNumber) async {
    // Prefer the Legion controller because it also owns fan-curve control.
    // Fall back to separate hwmon providers such as yogafan when needed.
    final controller = await _findFanHwmonDir();
    final paths = <String>[
      if (controller != null) '${controller}fan${fanNumber}_input',
    ];
    // Only the Legion controller is authoritative for firmware fan 4/fan3.
    // Other hwmon providers may expose unrelated fan3 channels.
    if (fanNumber == 3) return paths;
    var yogafanDirs = _yogafanHwmonDirs;
    if (yogafanDirs == null) {
      final discovered = <String>[];
      for (final entity in await _sortedDirectories(_hwmonRoot)) {
        final name = await _readTrimmedFile('${entity.path}/name');
        if (name?.toLowerCase() == 'yogafan') {
          discovered.add(entity.path);
        }
      }
      yogafanDirs = List.unmodifiable(discovered);
      _yogafanHwmonDirs = yogafanDirs;
    }
    for (final dirPath in yogafanDirs) {
      paths.add('$dirPath/fan${fanNumber}_input');
    }
    return paths;
  }

  // Stock legion_laptop defaults fan1_max to MAX_RPM (10000) when a model does
  // not read its per-mode maximum from LENOVO_FAN_TABLE_DATA.
  static const int _uncalibratedDriverMaxRpm = 10000;

  /// Resolves whether a shared-level fan table can be edited.
  ///
  /// Uses `fancurve_write_status` when the loaded driver provides it. Otherwise
  /// evaluates the model, BIOS, AC adapter, and Custom-mode rules that upstream
  /// `legion_laptop` enforces on the qualified Legion Slim 7 16APH8 (`82Y4`,
  /// `M1CN48WW`). Upstream enables M1CN fan-table maxima and live thermal-mode
  /// writes together, so a `fan1_max` reading below 10000 RPM confirms a
  /// write-capable driver is loaded.
  Future<FanCurveWriteStatus> _levelCurveWriteStatus({
    required int? fan1Max,
    required List<int>? fan1Table,
    required bool forDisplay,
  }) async {
    final explicit = await _readFirstLegionAttribute('fancurve_write_status');
    if (explicit != null) {
      return switch (explicit) {
        'supported' => FanCurveWriteStatus.supported,
        'requires-ac' => FanCurveWriteStatus.requiresAc,
        'requires-custom' => FanCurveWriteStatus.requiresCustom,
        'read-only' => FanCurveWriteStatus.readOnly,
        'unvalidated' => FanCurveWriteStatus.unvalidated,
        _ => FanCurveWriteStatus.unsupported,
      };
    }

    final productName = await _readTrimmedFile(
      '${_sys(_dmiPath)}/product_name',
    );
    final biosVersion = await _readTrimmedFile(
      '${_sys(_dmiPath)}/bios_version',
    );
    final hasCalibratedMax =
        fan1Max != null && fan1Max > 0 && fan1Max < _uncalibratedDriverMaxRpm;
    if (productName == '82Y4' &&
        biosVersion != null &&
        biosVersion.startsWith('M1CN') &&
        fan1Table != null &&
        hasCalibratedMax) {
      if (biosVersion != 'M1CN48WW') {
        return FanCurveWriteStatus.unvalidated;
      }
      final onAc = await readOnPowerSupplyMode();
      if (onAc == null) return FanCurveWriteStatus.unsupported;
      if (!onAc) return FanCurveWriteStatus.requiresAc;
      final profile = await readPlatformProfile(forDisplay: forDisplay);
      if (profile == null) return FanCurveWriteStatus.unsupported;
      return PowerMode.fromRaw(profile).isCustom
          ? FanCurveWriteStatus.supported
          : FanCurveWriteStatus.requiresCustom;
    }

    return FanCurveWriteStatus.unsupported;
  }

  Future<int?> _readFanMaxRpm(int fanNumber) async {
    final controller = await _findFanHwmonDir();
    if (controller == null) return null;
    final hwmonMax = await _fanMaximum(controller, fanNumber, forDisplay: true);
    if (hwmonMax != null) return hwmonMax;
    // Speed-only WMI drivers hide hwmon fan2_max while publishing the per-mode
    // GPU fan RPM ladder on the platform device.
    if (fanNumber == 2) {
      final raw = await _readFirstLegionAttribute(
        'fan2_level_rpm_table',
        cacheForProfile: true,
      );
      return _readLevelRpmTableValue(raw ?? '')?.last;
    }
    return null;
  }

  Future<int?> _fanMaximum(
    String controller,
    int fanNumber, {
    required bool forDisplay,
  }) async {
    final path = '${controller}fan${fanNumber}_max';
    final value = forDisplay
        ? int.tryParse(await _readProfileSetting(path) ?? '')
        : await readIntFile(path);
    return value == null || value <= 0 ? null : value;
  }

  Future<String?> _readFirstCpuStatLine() async {
    try {
      final file = File(_proc('/proc/stat'));
      if (!await file.exists()) return null;
      await for (final line
          in file
              .openRead()
              .transform(utf8.decoder)
              .transform(const LineSplitter())) {
        if (line.startsWith('cpu ')) return line;
      }
      return '';
    } catch (_) {
      return null;
    }
  }

  static int _pwmToRpm(int pwm, int maxRpm, FanSpeedUnit unit) {
    if (unit == FanSpeedUnit.percent) {
      final percent = (pwm * 100 + 254) ~/ 255;
      return (percent * maxRpm / 100).round();
    }
    // EC full-curve tables store speeds in 100-RPM steps, matching
    // legion-laptop.c's FAN_SPEED_UNIT_RPM_HUNDRED and legion.py.
    return ((pwm * maxRpm + 25499) ~/ 25500) * 100;
  }

  static bool _isEmptyFullPoint(FanCurvePoint point) =>
      point.fan1Rpm == 0 &&
      point.fan2Rpm == 0 &&
      point.cpuLowerTemp == 0 &&
      point.cpuUpperTemp == 0 &&
      point.gpuLowerTemp == 0 &&
      point.gpuUpperTemp == 0 &&
      point.icLowerTemp == 0 &&
      point.icUpperTemp == 0;

  static bool _validPwm(int value) => value >= 0 && value <= 255;

  static bool _validTemperatureRange(int lower, int upper) =>
      lower >= 0 && upper >= lower && upper <= FanCurve.maxTemperatureC;

  static bool _usableFanCurve(List<FanCurvePoint> points) {
    if (points.isEmpty ||
        points.every((point) => point.cpuUpperTemp == 0) ||
        points.every((point) => point.gpuUpperTemp == 0) ||
        points.every((point) => point.fan1Rpm == 0) ||
        points.every((point) => point.fan2Rpm == 0)) {
      return false;
    }
    // Each channel must be nondecreasing after the checks above reject empty
    // and all-zero temperature or speed data.
    for (var i = 1; i < points.length; i++) {
      final previous = points[i - 1];
      final current = points[i];
      if (current.cpuUpperTemp! < previous.cpuUpperTemp! ||
          current.gpuUpperTemp! < previous.gpuUpperTemp! ||
          current.fan1Rpm! < previous.fan1Rpm! ||
          current.fan2Rpm! < previous.fan2Rpm!) {
        return false;
      }
    }
    return true;
  }

  Future<int?> readIntFile(String path) async {
    try {
      final raw = await _readTrimmedFile(path);
      if (raw == null) {
        return null;
      }

      return int.tryParse(raw);
    } catch (_) {
      return null;
    }
  }

  Future<bool?> _readBoolFromPaths(List<String> paths) async {
    for (final path in paths) {
      final value = await _readBoolFile(path);
      if (value != null) {
        return value;
      }
    }
    return null;
  }

  Future<bool?> _readBoolFile(String path) async {
    final raw = await _readTrimmedFile(path);
    if (raw == null) {
      return null;
    }

    final normalized = raw.trim().toLowerCase();
    if (normalized == '1' || normalized == 'true') {
      return true;
    }
    if (normalized == '0' || normalized == 'false') {
      return false;
    }

    throw FormatException('Unexpected bool value "$raw" at $path');
  }

  Future<bool?> _readOptionalBoolFile(String path) async {
    try {
      return await _readBoolFile(path);
    } on FormatException {
      return null;
    }
  }

  // Preserve the established node first, then scan bound devices in stable order.
  Future<bool?> _readIdeapadBool(String legacyPath) async {
    return _readBoolFromPaths(await _ideapadPaths(legacyPath));
  }

  Future<List<String>> _ideapadPaths(String legacyPath) async {
    final attribute = legacyPath.split('/').last;
    final dirs = _ideapadDirsCache ??= List.unmodifiable([
      for (final directory in await _sortedDirectories(
        _sys('/sys/bus/platform/drivers/ideapad_acpi'),
      ))
        directory.path,
    ]);
    return [
      _sys(legacyPath),
      for (final dirPath in dirs) '$dirPath/$attribute',
    ];
  }

  Future<bool?> _readLedBrightness(String legacyPath) async {
    for (final path in await _ledPaths(legacyPath)) {
      final value = await _readEnabledFromBrightnessFile(path);
      if (value != null) return value;
    }
    return null;
  }

  Future<List<String>> _ledPaths(String legacyPath) async {
    final function = legacyPath
        .split('/')
        .reversed
        .elementAt(1)
        .split(':')
        .last;
    return [
      _sys(legacyPath),
      for (final directory in await _sortedDirectories(_sys('/sys/class/leds')))
        if (directory.path.split('/').last.endsWith(':$function'))
          '${directory.path}/brightness',
    ];
  }

  Future<List<Directory>> _sortedDirectories(String path) async {
    try {
      final entries = await Directory(path).list(followLinks: true).toList();
      return entries.whereType<Directory>().toList()
        ..sort((a, b) => a.path.compareTo(b.path));
    } on FileSystemException {
      return [];
    }
  }

  Future<bool?> _readEnabledFromBrightnessFile(String path) async {
    final value = await readIntFile(path);
    if (value == null) {
      return null;
    }

    return value > 0;
  }

  Future<List<int>> _readBytes(String path) => _fileBytesReader != null
      ? _fileBytesReader(path)
      : File(path).readAsBytes();

  Future<String?> _readTrimmedFile(String path) async {
    try {
      final bytes = _fileBytesReader != null
          ? await _fileBytesReader(path)
          : await _readFileBytesIfExists(path);
      if (bytes == null) return null;

      final value = utf8.decode(bytes).trim();
      return value.isEmpty ? null : value;
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }

  Future<List<int>?> _readFileBytesIfExists(String path) async {
    final file = File(path);
    if (!await file.exists()) return null;
    return file.readAsBytes();
  }
}
