import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:legion_frontend/core/models/control_capabilities.dart';
import 'package:legion_frontend/core/models/hardware_check.dart';
import 'package:legion_frontend/core/models/power_profiles_daemon_snapshot.dart';
import 'package:legion_frontend/core/models/sysfs_probe.dart';
import 'package:legion_frontend/core/providers/platform_profile_provider.dart';
import 'package:legion_frontend/core/providers/system_services_provider.dart';
import 'package:legion_frontend/core/services/legion_cli_service.dart';
import 'package:legion_frontend/core/services/legion_control_client.dart';
import 'package:legion_frontend/core/services/legion_frontend_bridge_service.dart';
import 'package:legion_frontend/core/services/legion_sysfs_service.dart';
import 'package:legion_frontend/core/services/power_profile_service.dart';
import 'package:legion_frontend/features/about/repository/about_repository.dart';
import 'package:legion_frontend/features/lighting/services/spectrum_hid_service.dart';
import 'package:legion_frontend/features/power/models/power_limit.dart';
import 'package:legion_frontend/features/power/models/power_mode.dart';
import 'package:legion_frontend/features/power/repository/power_repository.dart';

class _FakeDaemonClient implements PowerProfilesDaemonClient {
  _FakeDaemonClient({required this.activeProfile});

  String activeProfile;
  void Function(String profile)? onSet;
  final List<String> setCalls = [];

  @override
  Future<PowerProfilesDaemonSnapshot?> loadSnapshot() async =>
      PowerProfilesDaemonSnapshot(
        activeProfile: activeProfile,
        profiles: const [
          PowerProfileDescriptor(
            profile: 'power-saver',
            cpuDriver: 'amd_pstate',
            platformDriver: 'platform_profile',
          ),
          PowerProfileDescriptor(
            profile: 'balanced',
            cpuDriver: 'amd_pstate',
            platformDriver: 'platform_profile',
          ),
          PowerProfileDescriptor(
            profile: 'performance',
            cpuDriver: 'amd_pstate',
            platformDriver: 'platform_profile',
          ),
        ],
        batteryAware: true,
        version: '0.30',
        performanceDegraded: '',
      );

  @override
  Future<void> setActiveProfile(String profile) async {
    setCalls.add(profile);
    activeProfile = profile;
    onSet?.call(profile);
  }
}

class _MutatingControlTransport extends LegionControlTransport {
  _MutatingControlTransport(this.onSetFeature);

  final void Function(String feature, String value) onSetFeature;
  final List<(String, List<Object>)> calls = [];

  @override
  Future<ControlCapabilities> getCapabilities() async => ControlCapabilities(
    protocolVersion: ControlCapabilities.currentProtocolVersion,
    supported: ControlCapability.values,
  );

  @override
  Future<void> authorize() async {}

  @override
  Future<void> call(String method, List<Object> arguments) async {
    calls.add((method, arguments));
    if (method == 'SetFeature') {
      onSetFeature(arguments[0] as String, arguments[1] as String);
    }
  }

  @override
  Future<void> close() async {}
}

void main() {
  late Directory root;

  void write(String path, Object value) {
    final file = File('${root.path}/$path');
    file.parent.createSync(recursive: true);
    file.writeAsStringSync('$value\n');
  }

  String read(String path) => File('${root.path}/$path').readAsStringSync().trim();

  void linkDir(String linkPath, String targetPath) {
    final link = Link('${root.path}/$linkPath');
    link.parent.createSync(recursive: true);
    Directory('${root.path}/$targetPath').createSync(recursive: true);
    link.createSync('${root.path}/$targetPath');
  }

  Future<List<int>> Function(String path) einvalReader(
    Set<String> failingRelativePaths,
  ) {
    final failing = {
      for (final rel in failingRelativePaths) '${root.path}/$rel',
    };
    return (String path) async {
      if (failing.contains(path)) {
        throw FileSystemException(
          'Read failed',
          path,
          const OSError('Invalid argument', 22),
        );
      }
      return File(path).readAsBytes();
    };
  }

  void writeWmiOtherLimit(
    String attr, {
    String? currentValue,
    int? minValue,
    int? maxValue,
    int? scalarIncrement,
    String dirName = 'lenovo-wmi-other-0',
  }) {
    final base = 'sys/class/firmware-attributes/$dirName/attributes/$attr';
    Directory('${root.path}/$base').createSync(recursive: true);
    if (currentValue != null) write('$base/current_value', currentValue);
    if (minValue != null) write('$base/min_value', minValue);
    if (maxValue != null) write('$base/max_value', maxValue);
    if (scalarIncrement != null) write('$base/scalar_increment', scalarIncrement);
  }

  LegionSysfsService makeSysfs({
    Future<List<int>> Function(String path)? fileBytesReader,
  }) {
    final service = LegionSysfsService(
      sysRoot: '${root.path}/sys',
      procRoot: '${root.path}/proc',
      fileBytesReader: fileBytesReader,
    );
    addTearDown(service.close);
    return service;
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('legion-mainline-wmi-');
  });

  tearDown(() async {
    if (root.existsSync()) await root.delete(recursive: true);
  });

  group('platform-profile 5-tier discovery and reactive watching', () {
    test('prefers gamezone > class lenovo-legion > device > other > legacy acpi', () async {
      // Tier 5: legacy ACPI
      write('sys/firmware/acpi/platform_profile', 'quiet');
      write('sys/firmware/acpi/platform_profile_choices', 'quiet balanced');
      expect(await makeSysfs().readPlatformProfile(), 'quiet');
      expect(await makeSysfs().readPlatformProfileChoices(), [
        'quiet',
        'balanced',
      ]);

      // Tier 4: other /sys/class/platform-profile/platform-profile-*
      write('sys/devices/other-pp/name', 'ideapad-laptop');
      write('sys/devices/other-pp/profile', 'balanced');
      write('sys/devices/other-pp/choices', 'low-power balanced performance');
      linkDir(
        'sys/class/platform-profile/platform-profile-10',
        'sys/devices/other-pp',
      );
      expect(await makeSysfs().readPlatformProfile(), 'balanced');

      // Tier 3: legion_laptop device platform-profile/platform-profile-*
      const legionPp =
          'sys/module/legion_laptop/drivers/platform:legion/legion/platform-profile';
      write('$legionPp/platform-profile-2/profile', 'performance');
      write(
        '$legionPp/platform-profile-2/choices',
        'low-power balanced performance custom',
      );
      expect(await makeSysfs().readPlatformProfile(), 'performance');
      expect(await makeSysfs().readPlatformProfileChoices(), [
        'low-power',
        'balanced',
        'performance',
        'custom',
      ]);

      // Tier 2: /sys/class/platform-profile named lenovo-legion
      write('sys/devices/legion-pp/name', 'lenovo-legion');
      write('sys/devices/legion-pp/profile', 'max-power');
      write(
        'sys/devices/legion-pp/choices',
        'low-power balanced performance custom max-power',
      );
      linkDir(
        'sys/class/platform-profile/platform-profile-2',
        'sys/devices/legion-pp',
      );
      expect(await makeSysfs().readPlatformProfile(), 'max-power');

      // Tier 1: /sys/class/platform-profile named lenovo-wmi-gamezone
      // (higher index 12 still wins by provider name precedence)
      write('sys/devices/gamezone-pp/name', 'lenovo-wmi-gamezone');
      write('sys/devices/gamezone-pp/profile', 'custom');
      write(
        'sys/devices/gamezone-pp/choices',
        'low-power balanced performance custom max-power',
      );
      linkDir(
        'sys/class/platform-profile/platform-profile-12',
        'sys/devices/gamezone-pp',
      );
      final sysfs = makeSysfs();
      expect(await sysfs.readPlatformProfile(), 'custom');
      expect(await sysfs.readPlatformProfileChoices(), [
        'low-power',
        'balanced',
        'performance',
        'custom',
        'max-power',
      ]);
      final probes = (await sysfs.readHardwareProbes()).checks;
      expect(
        probes[HardwareCheck.platformProfile]?.selectedRead?.path,
        '/sys/class/platform-profile/platform-profile-12/profile',
      );
      expect(
        probes[HardwareCheck.platformProfileProvider]?.selectedRead?.value,
        'lenovo-wmi-gamezone',
      );
    });

    test('sorts platform-profile-* numerically (2 before 10)', () async {
      write('sys/class/platform-profile/platform-profile-10/name', 'vendor-b');
      write('sys/class/platform-profile/platform-profile-10/profile', 'balanced');
      write('sys/class/platform-profile/platform-profile-2/name', 'vendor-a');
      write('sys/class/platform-profile/platform-profile-2/profile', 'custom');

      final sysfs = makeSysfs();
      expect(await sysfs.readPlatformProfile(), 'custom');
      final probes = (await sysfs.readHardwareProbes()).checks;
      expect(
        probes[HardwareCheck.platformProfileProvider]?.selectedRead?.value,
        'vendor-a',
      );
    });

    test('watches resolved lenovo-wmi-gamezone file and updates provider & fan limits', () async {
      const gamezoneProfile = 'sys/class/platform-profile/platform-profile-0/profile';
      const fanMax =
          'sys/module/legion_laptop/drivers/platform:legion/legion/hwmon/hwmon0/fan1_max';
      write('sys/class/platform-profile/platform-profile-0/name', 'lenovo-wmi-gamezone');
      write(gamezoneProfile, 'balanced');
      write('sys/firmware/acpi/platform_profile', 'quiet');
      write(fanMax, '4500');

      final sysfs = makeSysfs();
      final container = ProviderContainer(
        overrides: [legionSysfsServiceProvider.overrideWithValue(sysfs)],
      );
      addTearDown(container.dispose);

      final firstLoaded = Completer<String?>();
      final switchedToCustom = Completer<String?>();
      final sub = container.listen(platformProfileProvider, (_, next) {
        if (!firstLoaded.isCompleted && next.value == 'balanced') {
          firstLoaded.complete(next.value);
        }
        if (firstLoaded.isCompleted &&
            !switchedToCustom.isCompleted &&
            next.value == 'custom') {
          switchedToCustom.complete(next.value);
        }
      }, fireImmediately: true);
      addTearDown(sub.close);

      expect(await firstLoaded.future, 'balanced');
      expect(
        sysfs.watchedPlatformProfilePath,
        '${root.path}/$gamezoneProfile',
      );
      expect(await sysfs.readFan1MaxRpm(), 4500);

      write(fanMax, '5200');
      expect(await sysfs.readFan1MaxRpm(), 4500);

      // Updating legacy ACPI does not replace the watched gamezone value.
      write('sys/firmware/acpi/platform_profile', 'performance');
      write(gamezoneProfile, 'custom');

      expect(await switchedToCustom.future, 'custom');
      expect(await sysfs.readFan1MaxRpm(), 5200);
    });
  });

  group('lenovo-wmi-other power limits and fallbacks', () {
    test('reads all 11 mapped firmware attributes with dynamic bounds', () async {
      final mapping = <String, (String, int, int, int, int)>{
        'cpu_longterm_powerlimit': ('ppt_pl1_spl', 54, 30, 85, 1),
        'cpu_shortterm_powerlimit': ('ppt_pl2_sppt', 54, 40, 100, 1),
        'cpu_peak_powerlimit': ('ppt_pl3_fppt', 65, 30, 125, 1),
        'cpu_apu_sppt_powerlimit': ('ppt_pl1_apu_spl', 45, 20, 75, 5),
        'cpu_cross_loading_powerlimit': ('ppt_cpu_cl', 45, 10, 85, 1),
        'cpu_temperature_limit': ('cpu_temp', 100, 85, 100, 1),
        'gpu_boost_clock': ('dgpu_boost_clk', 1500, 100, 2100, 10),
        'gpu_ctgp_powerlimit': ('gpu_nv_ctgp', 60, 60, 115, 0),
        'gpu_power_target_offset': ('gpu_nv_ac_offset', 45, 10, 110, 1),
        'gpu_ppab_powerlimit': ('gpu_nv_ppab', 20, 0, 25, 1),
        'gpu_temperature_limit': ('gpu_temp', 87, 75, 87, 1),
      };
      for (final entry in mapping.entries) {
        final (fwAttr, current, min, max, inc) = entry.value;
        writeWmiOtherLimit(
          fwAttr,
          currentValue: '$current',
          minValue: min,
          maxValue: max,
          scalarIncrement: inc,
        );
      }

      final sysfs = makeSysfs();
      for (final entry in mapping.entries) {
        final (fwAttr, current, min, max, inc) = entry.value;
        final reading = await sysfs.readPowerLimit(
          legionAttribute: entry.key,
          firmwareAttribute: fwAttr,
        );
        expect(
          reading,
          PowerLimitSysfsReading(
            value: current,
            minValue: min,
            maxValue: max,
            scalarIncrement: inc,
            provider: 'lenovo-wmi-other-0',
          ),
          reason: '$fwAttr -> ${entry.key}',
        );
      }
    });

    test('falls back to legion_laptop on -EINVAL while keeping firmware bounds', () async {
      const legionBase = 'sys/module/legion_laptop/drivers/platform:legion/legion';
      writeWmiOtherLimit(
        'ppt_pl1_spl',
        currentValue: '0',
        minValue: 30,
        maxValue: 85,
        scalarIncrement: 5,
      );
      write('$legionBase/cpu_longterm_powerlimit', '55');
      write('$legionBase/cpu_shortterm_powerlimit', '70');

      final sysfs = makeSysfs(
        fileBytesReader: einvalReader({
          'sys/class/firmware-attributes/lenovo-wmi-other-0/attributes/ppt_pl1_spl/current_value',
        }),
      );

      final pl1 = await sysfs.readPowerLimit(
        legionAttribute: 'cpu_longterm_powerlimit',
        firmwareAttribute: 'ppt_pl1_spl',
      );
      expect(
        pl1,
        const PowerLimitSysfsReading(
          value: 55,
          minValue: 30,
          maxValue: 85,
          scalarIncrement: 5,
          provider: 'legion_laptop',
        ),
      );

      final pl2 = await sysfs.readPowerLimit(
        legionAttribute: 'cpu_shortterm_powerlimit',
        firmwareAttribute: 'ppt_pl2_sppt',
      );
      expect(
        pl2,
        const PowerLimitSysfsReading(value: 70, provider: 'legion_laptop'),
      );
    });

    test('prefers ideapad_acpi and falls back to legion_laptop for conservation and fn_lock', () async {
      const ideapad = 'sys/bus/platform/drivers/ideapad_acpi/VPC2004:00';
      const legion = 'sys/module/legion_laptop/drivers/platform:legion/legion';
      write('$legion/battery_conservation', '1');
      write('$legion/fn_lock', '0');

      final fallbackSysfs = makeSysfs();
      expect(await fallbackSysfs.readBatteryConservationMode(), isTrue);
      expect(await fallbackSysfs.readFnLockMode(), isFalse);
      final fallbackProbes = (await fallbackSysfs.readHardwareProbes()).checks;
      expect(
        fallbackProbes[HardwareCheck.batteryConservation]?.selectedRead?.path,
        '/$legion/battery_conservation',
      );
      expect(
        fallbackProbes[HardwareCheck.fnLock]?.selectedRead?.path,
        '/$legion/fn_lock',
      );

      write('$ideapad/conservation_mode', '0');
      write('$ideapad/fn_lock', '1');
      final preferredSysfs = makeSysfs();
      expect(await preferredSysfs.readBatteryConservationMode(), isFalse);
      expect(await preferredSysfs.readFnLockMode(), isTrue);
      final preferredProbes = (await preferredSysfs.readHardwareProbes()).checks;
      expect(
        preferredProbes[HardwareCheck.batteryConservation]?.selectedRead?.path,
        '/$ideapad/conservation_mode',
      );
      expect(
        preferredProbes[HardwareCheck.fnLock]?.selectedRead?.path,
        '/$ideapad/fn_lock',
      );
    });
  });

  group('diagnostics and AboutRepository across all 3 topologies', () {
    Future<Map<String, Map<String, Object?>>> loadDiagnostics(
      LegionSysfsService sysfs,
    ) async {
      final cli = LegionCliService(
        cliPath: '${root.path}/legion_cli',
        processRunner: (_, _) async => ProcessResult(0, 0, 'help', ''),
      );
      final about = AboutRepository(
        sysfs: sysfs,
        cli: cli,
        bridge: LegionFrontendBridgeService(cliService: cli),
        spectrumHid: SpectrumHidService(
          sysfsHidrawRoot: '${root.path}/sys/class/hidraw',
          devRoot: '${root.path}/dev',
        ),
        processRunner: (_, _) async => ProcessResult(0, 0, '', ''),
      );
      final report =
          jsonDecode(jsonEncode((await about.loadSnapshot()).toJson()))
              as Map<String, dynamic>;
      return {
        for (final item in report['diagnostics'] as List)
          (item as Map<String, Object?>)['id'] as String: item,
      };
    }

    test('mainline-only topology reports gamezone and lenovo-wmi-other (readable and -EINVAL)', () async {
      write('sys/class/platform-profile/platform-profile-0/name', 'lenovo-wmi-gamezone');
      write('sys/class/platform-profile/platform-profile-0/profile', 'custom');
      write(
        'sys/class/platform-profile/platform-profile-0/choices',
        'low-power balanced performance custom',
      );
      writeWmiOtherLimit(
        'ppt_pl1_spl',
        currentValue: '54',
        minValue: 30,
        maxValue: 85,
        scalarIncrement: 1,
      );

      final readable = await loadDiagnostics(makeSysfs());
      expect(readable['platform_profile_provider']!['value'], 'lenovo-wmi-gamezone');
      expect(readable['power_limits_provider']!['value'], 'lenovo-wmi-other');
      expect(
        (readable['cpu_longterm']!['read'] as Map)['selected_path'],
        '/sys/class/firmware-attributes/lenovo-wmi-other-0/attributes/ppt_pl1_spl/current_value',
      );

      // Simulate non-Custom mode where mainline returns -EINVAL.
      final einval = await loadDiagnostics(
        makeSysfs(
          fileBytesReader: einvalReader({
            'sys/class/firmware-attributes/lenovo-wmi-other-0/attributes/ppt_pl1_spl/current_value',
          }),
        ),
      );
      expect(einval['platform_profile_provider']!['value'], 'lenovo-wmi-gamezone');
      expect(einval['power_limits_provider']!['value'], 'lenovo-wmi-other');
      expect(
        (einval['cpu_longterm']!['read'] as Map)['outcome'],
        SysfsReadOutcome.unreadable.name,
      );
    });

    test('dual-driver yielded topology reports mixed mainline and legion_laptop providers', () async {
      const legion = 'sys/module/legion_laptop/drivers/platform:legion/legion';
      write('sys/class/platform-profile/platform-profile-0/name', 'lenovo-wmi-gamezone');
      write('sys/class/platform-profile/platform-profile-0/profile', 'custom');
      write(
        'sys/class/platform-profile/platform-profile-0/choices',
        'low-power balanced performance custom max-power',
      );
      write('$legion/platform-profile/platform-profile-1/profile', 'balanced');
      writeWmiOtherLimit(
        'ppt_pl1_spl',
        currentValue: '54',
        minValue: 30,
        maxValue: 85,
        scalarIncrement: 1,
      );
      write('$legion/cpu_longterm_powerlimit', '50');
      write('$legion/cpu_default_powerlimit', '45');

      final checks = await loadDiagnostics(makeSysfs());
      expect(checks['platform_profile_provider']!['value'], 'lenovo-wmi-gamezone');
      expect(
        checks['power_limits_provider']!['value'],
        'lenovo-wmi-other, legion_laptop',
      );
      expect(
        (checks['cpu_longterm']!['read'] as Map)['selected_path'],
        '/sys/class/firmware-attributes/lenovo-wmi-other-0/attributes/ppt_pl1_spl/current_value',
      );
      expect(checks['cpu_longterm']!['value'], '54');
      expect(
        (checks['cpu_default']!['read'] as Map)['selected_path'],
        '/$legion/cpu_default_powerlimit',
      );
    });

    test('legacy legion_laptop topology reports acpi_platform_profile and legion_laptop', () async {
      const legion = 'sys/module/legion_laptop/drivers/platform:legion/legion';
      write('sys/firmware/acpi/platform_profile', 'balanced');
      write(
        'sys/firmware/acpi/platform_profile_choices',
        'low-power balanced performance custom',
      );
      write('$legion/cpu_longterm_powerlimit', '54');

      final checks = await loadDiagnostics(makeSysfs());
      expect(
        checks['platform_profile_provider']!['value'],
        'acpi_platform_profile',
      );
      expect(checks['power_limits_provider']!['value'], 'legion_laptop');
      expect(
        (checks['cpu_longterm']!['read'] as Map)['selected_path'],
        '/$legion/cpu_longterm_powerlimit',
      );
    });
  });

  group('LegionControl1 write and readback across topologies', () {
    Future<
      ({
        PowerRepository repository,
        _MutatingControlTransport transport,
        _FakeDaemonClient daemon,
      })
    >
    createStack({
      required String profilePath,
      required String limitPath,
      int? clampLimitTo,
    }) async {
      final sysfs = makeSysfs();
      final daemon = _FakeDaemonClient(activeProfile: 'balanced')
        ..onSet = (profile) {
          // Simulate PPD updating standard profiles only (ignoring custom).
          if (profile == 'power-saver') {
            write(profilePath, 'low-power');
          } else if (profile == 'balanced' || profile == 'performance') {
            if (read(profilePath) != 'custom') write(profilePath, profile);
          }
        };
      final transport = _MutatingControlTransport((feature, value) {
        if (feature == 'PlatformProfileFeature') {
          write(profilePath, value);
        } else if (feature == 'CPULongtermPowerLimit') {
          final parsed = int.parse(value);
          write(
            limitPath,
            clampLimitTo != null && parsed >= 70 ? clampLimitTo : parsed,
          );
        }
      });
      final client = LegionControlClient(transport: transport);
      addTearDown(client.close);
      final bridge = LegionFrontendBridgeService(
        cliService: LegionCliService(cliPath: '${root.path}/legion_cli'),
        controlClient: client,
      );
      final repository = PowerRepository(
        sysfsService: sysfs,
        powerProfileService: PowerProfileService(
          sysfsService: sysfs,
          daemonClient: daemon,
        ),
        bridgeService: bridge,
      );
      return (repository: repository, transport: transport, daemon: daemon);
    }

    for (final (name, profilePath, choicesPath, limitPath, useWmi) in [
      (
        'mainline-only',
        'sys/class/platform-profile/platform-profile-0/profile',
        'sys/class/platform-profile/platform-profile-0/choices',
        'sys/class/firmware-attributes/lenovo-wmi-other-0/attributes/ppt_pl1_spl/current_value',
        true,
      ),
      (
        'dual-driver yielded',
        'sys/class/platform-profile/platform-profile-0/profile',
        'sys/class/platform-profile/platform-profile-0/choices',
        'sys/class/firmware-attributes/lenovo-wmi-other-0/attributes/ppt_pl1_spl/current_value',
        true,
      ),
      (
        'legacy legion_laptop',
        'sys/firmware/acpi/platform_profile',
        'sys/firmware/acpi/platform_profile_choices',
        'sys/module/legion_laptop/drivers/platform:legion/legion/cpu_longterm_powerlimit',
        false,
      ),
    ]) {
      test('$name verifies profile switching, write/readback, and rollback', () async {
        write('sys/class/power_supply/ACAD/type', 'Mains');
        write('sys/class/power_supply/ACAD/online', '1');
        if (useWmi) {
          write(
            'sys/class/platform-profile/platform-profile-0/name',
            'lenovo-wmi-gamezone',
          );
          writeWmiOtherLimit(
            'ppt_pl1_spl',
            currentValue: '50',
            minValue: 30,
            maxValue: 85,
            scalarIncrement: 5,
          );
        }
        if (name == 'dual-driver yielded') {
          write(
            'sys/module/legion_laptop/drivers/platform:legion/legion/cpu_longterm_powerlimit',
            '40',
          );
        }
        write(profilePath, 'balanced');
        write(choicesPath, 'low-power balanced performance custom');
        write(limitPath, '50');

        final stack = await createStack(
          profilePath: profilePath,
          limitPath: limitPath,
        );

        // Vendor custom mode pairs PPD performance + PlatformProfileFeature.
        await stack.repository.setPowerMode(const PowerMode('custom'));
        expect(stack.daemon.setCalls, ['performance']);
        expect(stack.transport.calls.last.$1, 'SetFeature');
        expect(stack.transport.calls.last.$2, [
          'PlatformProfileFeature',
          'custom',
        ]);
        expect(read(profilePath), 'custom');

        // Apply valid stepped limit and verify readback against the active path.
        final loaded = await stack.repository.loadSnapshot();
        final pl1 = loaded.powerLimits.firstWhere(
          (item) => item.spec.id == 'cpu_longterm',
        );
        expect(pl1.value, 50);
        if (useWmi) {
          expect(pl1.spec.min, 30);
          expect(pl1.spec.max, 85);
          expect(pl1.spec.step, 5);
        }

        await stack.repository.setPowerLimits([
          PowerLimitReading(spec: pl1.spec, value: 65),
        ]);
        expect(read(limitPath), '65');

        // Returning to standard mode repairs PPD's no-op when leaving custom.
        stack.transport.calls.clear();
        await stack.repository.setPowerMode(const PowerMode('performance'));
        expect(read(profilePath), 'performance');
        expect(stack.transport.calls.single.$1, 'SetFeature');
        expect(stack.transport.calls.single.$2, [
          'PlatformProfileFeature',
          'performance',
        ]);

        // Clamped readback throws and restores the previous value.
        write(profilePath, 'custom');
        final clamping = await createStack(
          profilePath: profilePath,
          limitPath: limitPath,
          clampLimitTo: 60,
        );
        await expectLater(
          clamping.repository.setPowerLimits([
            PowerLimitReading(spec: pl1.spec, value: 70),
          ]),
          throwsA(
            isA<PowerLimitReadbackException>()
                .having((error) => error.requested, 'requested', 70)
                .having((error) => error.actual, 'actual', 60),
          ),
        );
        expect(read(limitPath), '65');
      });
    }
  });
}
