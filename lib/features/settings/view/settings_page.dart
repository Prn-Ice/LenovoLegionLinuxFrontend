import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yaru/yaru.dart';

import '../../../core/widgets/app_shell_components.dart';
import '../../../core/widgets/legion_mark.dart';
import '../../../core/widgets/metric_text.dart';
import '../../../core/widgets/privileged_action_notice.dart';
import '../../../core/widgets/surface_card.dart';
import '../../about/providers/about_provider.dart';
import '../../boot_logo/providers/boot_logo_provider.dart';
import '../../boot_logo/view/boot_logo_controls.dart';
import '../../dashboard/bloc/dashboard_readings_bloc.dart';
import '../../dashboard/models/dashboard_metric.dart';
import '../../dashboard/providers/dashboard_readings_provider.dart';
import '../../devices/bloc/devices_event.dart';
import '../../devices/providers/devices_provider.dart';
import '../../diagnostics/view/diagnostics_page.dart';
import '../../display/bloc/display_event.dart';
import '../../display/providers/display_provider.dart';
import '../../sensors/bloc/package_power_cubit.dart';
import '../../sensors/view/package_power_access.dart';
import '../bloc/settings_event.dart';
import '../models/fan_visual_style.dart';
import '../providers/settings_provider.dart';

class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(settingsBlocProvider);
    final bootLogoState = ref.watch(bootLogoBlocProvider);
    final about = ref.watch(aboutBlocProvider);
    final devices = ref.watch(devicesBlocProvider);
    final display = ref.watch(displayBlocProvider);
    final readings = ref.watch(dashboardReadingsProvider);
    final packagePower = ref.watch(packagePowerProvider);

    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final visibleReadingsCount = DashboardMetric.values
        .where((metric) => !readings.hidden.contains(metric))
        .length;

    final appearance = _PreferenceGroup(
      title: 'Appearance',
      rows: [
        _PreferenceControlRow(
          title: 'Theme',
          control: _AppearanceSelector(
            selected: state.themeMode,
            onChanged: (mode) =>
                ref.read(settingsBlocProvider.bloc).add(ThemeModeChanged(mode)),
          ),
        ),
        _PreferenceControlRow(
          title: 'Fans visual style',
          subtitle: 'Flat Yaru schematic or shaded hardware view.',
          control: _FanVisualStyleSelector(
            selected: state.fanVisualStyle,
            onChanged: (style) => ref
                .read(settingsBlocProvider.bloc)
                .add(FanVisualStyleChanged(style)),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              LegionMark(color: scheme.primary, size: 20),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Accent follows power mode',
                      style: textTheme.bodyLarge,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Quiet, Balanced, Performance, or Custom sets the accent '
                      'throughout the app.',
                      style: textTheme.bodySmall?.copyWith(
                        color: scheme.onSurface.withValues(alpha: 0.56),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );

    final general = _PreferenceGroup(
      title: 'General',
      rows: [
        _SettingsSwitchTile(
          title: 'Start at login',
          value: state.startAtLogin ?? false,
          subtitle: state.startAtLogin == null
              ? ref.watch(loginStartStoreProvider)?.unavailableReason ??
                    'Open the installed app to manage login startup.'
              : 'Start in the tray when you sign in. If the tray is unavailable, the window opens.',
          onChanged: state.startAtLogin == null
              ? null
              : (enabled) => ref
                    .read(settingsBlocProvider.bloc)
                    .add(LoginStartChanged(enabled)),
        ),
        _SettingsSwitchTile(
          title: 'Record telemetry in the background',
          subtitle: 'Log fan speeds and temperatures every 30 seconds while Legion is minimized or in the tray. Recording uses extra power.',
          value: state.backgroundTelemetry,
          onChanged: (enabled) => ref
              .read(settingsBlocProvider.bloc)
              .add(BackgroundTelemetryChanged(enabled)),
        ),
        _SettingsSwitchTile(
          title: 'CPU power readings',
          subtitle: switch (packagePower) {
            PackagePowerState.enabling => 'Requesting access…',
            PackagePowerState.disabling => 'Stopping CPU power readings…',
            _ => 'Show CPU power in watts. The app requests administrator access on launch when this is on.',
          },
          value:
              packagePower == PackagePowerState.on ||
              packagePower == PackagePowerState.disabling,
          onChanged: switch (packagePower) {
            PackagePowerState.enabling || PackagePowerState.disabling => null,
            _ => (enabled) => _changePackagePower(context, ref, enabled),
          },
        ),
        YaruExpandable(
          key: const ValueKey('dashboard-readings-expandable'),
          isExpanded: false,
          expandButtonPosition: YaruExpandableButtonPosition.end,
          header: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Dashboard readings', style: textTheme.bodyLarge),
                const SizedBox(height: 2),
                Text(
                  '$visibleReadingsCount of ${DashboardMetric.values.length} shown · Unavailable readings stay hidden.',
                  style: textTheme.bodySmall?.copyWith(
                    color: scheme.onSurface.withValues(alpha: 0.56),
                  ),
                ),
              ],
            ),
          ),
          child: _HairlineColumn(
            children: [
              Divider(
                height: 1,
                thickness: 1,
                color: scheme.onSurface.withValues(alpha: 0.06),
              ),
              for (final metric in DashboardMetric.values)
                _SettingsSwitchTile(
                  title: metric.label,
                  value: !readings.hidden.contains(metric),
                  onChanged: (visible) => ref
                      .read(dashboardReadingsProvider.bloc)
                      .add(DashboardReadingChanged(metric, visible: visible)),
                ),
            ],
          ),
        ),
      ],
    );

    final devicesAndDisplay = _PreferenceGroup(
      title: 'Devices & display',
      rows: [
        if (devices.isLoading && !devices.hasLoaded)
          const Padding(
            padding: EdgeInsets.all(20),
            child: Center(child: YaruCircularProgressIndicator()),
          )
        else ...[
          _SettingsSwitchTile(
            title: 'Win Key',
            value: devices.winKeyEnabled ?? false,
            subtitle: devices.winKeySupported
                ? boolEnabledLabel(devices.winKeyEnabled)
                : 'Not supported on this device',
            onChanged: devices.winKeySupported && !devices.isApplying
                ? (enabled) async {
                    final confirmed = await confirmPrivilegedAction(
                      context,
                      title: 'Change Win Key',
                      message: 'Changing the Win key uses privileged access and may require authentication.',
                      confirmLabel: 'Apply',
                    );
                    if (!context.mounted || !confirmed) return;
                    final current = ref.read(devicesBlocProvider);
                    if (current.winKeySupported && !current.isApplying) {
                      ref
                          .read(devicesBlocProvider.bloc)
                          .add(WinKeySetRequested(enabled));
                    }
                  }
                : null,
          ),
          _SettingsSwitchTile(
            title: 'Camera',
            value: devices.cameraEnabled ?? false,
            subtitle: devices.cameraSupported
                ? devices.cameraWriteSupported
                      ? boolEnabledLabel(devices.cameraEnabled)
                      : '${boolEnabledLabel(devices.cameraEnabled)} (Read-only)'
                : 'Not supported on this device',
            onChanged: null,
          ),
        ],
        if (display.isLoading && !display.hasLoaded)
          const Padding(
            padding: EdgeInsets.all(20),
            child: Center(child: YaruCircularProgressIndicator()),
          )
        else ...[
          _SettingsSwitchTile(
            title: 'Overdrive',
            value: display.overdriveEnabled ?? false,
            subtitle: display.overdriveSupported
                ? boolEnabledLabel(display.overdriveEnabled)
                : 'Not supported on this device',
            onChanged: display.overdriveSupported && !display.isApplying
                ? (enabled) async {
                    final confirmed = await confirmPrivilegedAction(
                      context,
                      title: 'Toggle overdrive',
                      message: 'Changing overdrive uses privileged access and may require authentication.',
                      confirmLabel: 'Apply',
                    );
                    if (!context.mounted || !confirmed) return;
                    final current = ref.read(displayBlocProvider);
                    if (current.overdriveSupported && !current.isApplying) {
                      ref
                          .read(displayBlocProvider.bloc)
                          .add(OverdriveModeSetRequested(enabled));
                    }
                  }
                : null,
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Refresh Rate', style: textTheme.bodyLarge),
                const SizedBox(height: 8),
                if (display.availableRefreshRates == null ||
                    display.availableRefreshRates!.isEmpty)
                  Text(
                    'Unavailable — xrandr is not accessible in this session.',
                    style: textTheme.bodySmall?.copyWith(
                      color: scheme.onSurface.withValues(alpha: 0.56),
                    ),
                  )
                else
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final rate in display.availableRefreshRates!)
                        _SettingsChoiceChip(
                          label: '${rate.round()} Hz',
                          selected: rate == display.currentRefreshRate,
                          onSelected: display.isApplying
                              ? null
                              : () => ref
                                    .read(displayBlocProvider.bloc)
                                    .add(RefreshRateSetRequested(rate)),
                        ),
                    ],
                  ),
              ],
            ),
          ),
        ],
      ],
    );

    final bootLogo = _PreferenceGroup(
      title: 'Boot Logo',
      description: 'Set a custom logo shown during boot, or restore the stock Lenovo logo.',
      rows: const [
        Padding(padding: EdgeInsets.all(16), child: BootLogoControls()),
      ],
    );

    final hardwareControl = _PreferenceGroup(
      title: 'Hardware control',
      rows: [
        ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 2,
          ),
          title: const Text('Kernel driver version'),
          trailing: Text(
            about.snapshot?.moduleVersion ?? 'Unavailable',
            style: monoMetaStyle(scheme),
          ),
        ),
        ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 4,
          ),
          title: const Text('LenovoLegionLinux command-line tool'),
          subtitle: SelectableText(switch (about.snapshot) {
            final snapshot? =>
              '${snapshot.cliPath ?? 'Unavailable'}\n${snapshot.cliHealthSummary}',
            null => 'Unavailable',
          }, style: monoMetaStyle(scheme)),
        ),
        ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 4,
          ),
          leading: const Icon(YaruIcons.document, size: 18),
          title: const Text('Diagnostics and export'),
          subtitle: const Text(
            'Inspect system probes and copy a redacted support report.',
          ),
          trailing: const Icon(YaruIcons.go_next, size: 16),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => const Scaffold(
                appBar: _DiagnosticsTitleBar(),
                body: DiagnosticsPage(),
              ),
            ),
          ),
        ),
      ],
    );

    final aboutGroup = _PreferenceGroup(
      title: 'About',
      rows: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              LegionMark(color: scheme.primary, size: 30),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Lenovo Legion Linux Frontend',
                      style: textTheme.titleMedium,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      about.snapshot?.hardwareModel ??
                          'Device identity unavailable',
                      style: textTheme.bodySmall?.copyWith(
                        color: scheme.onSurface.withValues(alpha: 0.7),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: _AboutDetails(
            kernelVersion: about.snapshot?.kernelVersion ?? 'Unknown',
          ),
        ),
      ],
    );

    return AppPageBody(
      errorMessage:
          state.loginErrorMessage ??
          state.telemetryErrorMessage ??
          state.appearanceErrorMessage ??
          readings.errorMessage ??
          bootLogoState.errorMessage ??
          about.errorMessage ??
          devices.errorMessage ??
          display.errorMessage,
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                appearance,
                const SizedBox(height: 22),
                general,
                const SizedBox(height: 22),
                devicesAndDisplay,
                const SizedBox(height: 22),
                bootLogo,
                const SizedBox(height: 22),
                hardwareControl,
                const SizedBox(height: 22),
                aboutGroup,
              ],
            ),
          ),
        ),
      ],
    );
  }
}

Future<void> _changePackagePower(
  BuildContext context,
  WidgetRef ref,
  bool enabled,
) async {
  if (enabled) {
    final confirmed = await confirmPrivilegedAction(
      context,
      title: 'Show CPU power usage?',
      message: 'Show CPU power in watts using your CPU’s energy counter. The app asks for administrator access each time it opens while readings are enabled.',
      confirmLabel: 'Allow',
    );
    if (!confirmed || !context.mounted) return;
  }
  await setPackagePowerEnabled(context, ref, enabled);
}

class _PreferenceGroup extends StatelessWidget {
  const _PreferenceGroup({
    required this.title,
    this.description,
    required this.rows,
  });

  final String title;
  final String? description;
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.only(
            left: 4,
            bottom: description == null ? 8 : 3,
          ),
          child: Text(
            title,
            style: theme.textTheme.titleSmall?.copyWith(
              color: scheme.onSurface.withValues(alpha: 0.85),
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        if (description != null)
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 10),
            child: Text(
              description!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurface.withValues(alpha: 0.56),
              ),
            ),
          ),
        SurfaceCard(
          padding: EdgeInsets.zero,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: _HairlineColumn(
              children: [
                for (var i = 0; i < rows.length; i++) ...[
                  rows[i],
                  if (i != rows.length - 1)
                    Divider(
                      height: 1,
                      thickness: 1,
                      color: scheme.onSurface.withValues(alpha: 0.06),
                    ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _HairlineColumn extends StatelessWidget {
  const _HairlineColumn({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: children,
    );
  }
}

class _PreferenceControlRow extends StatelessWidget {
  const _PreferenceControlRow({
    required this.title,
    this.subtitle,
    required this.control,
  });

  final String title;
  final String? subtitle;
  final Widget control;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final label = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(title, style: theme.textTheme.bodyLarge),
        if (subtitle != null) ...[
          const SizedBox(height: 2),
          Text(
            subtitle!,
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurface.withValues(alpha: 0.56),
            ),
          ),
        ],
      ],
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < 500) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [label, const SizedBox(height: 10), control],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(child: label),
              const SizedBox(width: 16),
              control,
            ],
          );
        },
      ),
    );
  }
}

class _SettingsSwitchTile extends StatelessWidget {
  const _SettingsSwitchTile({
    required this.title,
    required this.value,
    this.subtitle,
    this.onChanged,
  });

  final String title;
  final bool value;
  final String? subtitle;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    return AppSwitchTile(
      title: title,
      subtitle: subtitle,
      value: value,
      onChanged: onChanged,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
    );
  }
}

class _AppearanceSelector extends StatelessWidget {
  const _AppearanceSelector({required this.selected, required this.onChanged});

  final ThemeMode selected;
  final ValueChanged<ThemeMode> onChanged;

  static String _label(ThemeMode mode) => switch (mode) {
    ThemeMode.system => 'System',
    ThemeMode.light => 'Light',
    ThemeMode.dark => 'Dark',
  };

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      if (constraints.maxWidth <
          300 * MediaQuery.textScalerOf(context).scale(1)) {
        return DropdownButtonFormField<ThemeMode>(
          initialValue: selected,
          key: ValueKey(selected),
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Appearance'),
          items: [
            for (final mode in ThemeMode.values)
              DropdownMenuItem(value: mode, child: Text(_label(mode))),
          ],
          onChanged: (mode) {
            if (mode != null) onChanged(mode);
          },
        );
      }
      return SegmentedButton<ThemeMode>(
        showSelectedIcon: false,
        segments: [
          for (final mode in ThemeMode.values)
            ButtonSegment(value: mode, label: Text(_label(mode))),
        ],
        selected: {selected},
        onSelectionChanged: (modes) => onChanged(modes.single),
      );
    },
  );
}

class _FanVisualStyleSelector extends StatelessWidget {
  const _FanVisualStyleSelector({
    required this.selected,
    required this.onChanged,
  });

  final FanVisualStyle selected;
  final ValueChanged<FanVisualStyle> onChanged;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      if (constraints.maxWidth <
          300 * MediaQuery.textScalerOf(context).scale(1)) {
        return DropdownButtonFormField<FanVisualStyle>(
          initialValue: selected,
          key: const ValueKey('fan-visual-style-selector'),
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Fans visual style'),
          items: [
            for (final style in FanVisualStyle.values)
              DropdownMenuItem(value: style, child: Text(style.label)),
          ],
          onChanged: (style) {
            if (style != null) onChanged(style);
          },
        );
      }
      return SegmentedButton<FanVisualStyle>(
        key: const ValueKey('fan-visual-style-selector'),
        showSelectedIcon: false,
        segments: [
          for (final style in FanVisualStyle.values)
            ButtonSegment(value: style, label: Text(style.label)),
        ],
        selected: {selected},
        onSelectionChanged: (styles) => onChanged(styles.single),
      );
    },
  );
}

class _SettingsChoiceChip extends StatelessWidget {
  const _SettingsChoiceChip({
    required this.label,
    required this.selected,
    required this.onSelected,
  });
  final String label;
  final bool selected;
  final VoidCallback? onSelected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      selectedColor: scheme.primary,
      labelStyle: selected ? TextStyle(color: scheme.onPrimary) : null,
      checkmarkColor: scheme.onPrimary,
      onSelected: onSelected == null ? null : (_) => onSelected!(),
    );
  }
}

class _AboutDetails extends StatefulWidget {
  const _AboutDetails({required this.kernelVersion});

  final String kernelVersion;

  @override
  State<_AboutDetails> createState() => _AboutDetailsState();
}

class _AboutDetailsState extends State<_AboutDetails> {
  String? copied;
  late Future<String> manifest;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    manifest = DefaultAssetBundle.of(context)
        .loadString('pubspec.yaml', cache: false);
  }

  Future<void> copyLink(String label, String url) async {
    try {
      await Clipboard.setData(ClipboardData(text: url));
      if (mounted) setState(() => copied = label);
    } catch (error) {
      if (mounted) {
        setState(() => copied = null);
        await showAppErrorDialog(context, 'Could not copy $label link: $error');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Kernel: ${widget.kernelVersion}', style: monoMetaStyle(scheme)),
        const SizedBox(height: 4),
        FutureBuilder<String>(
          future: manifest,
          builder: (context, snapshot) {
            final version = RegExp(
              r'^version:\s*(\S+)',
              multiLine: true,
            ).firstMatch(snapshot.data ?? '')?.group(1);
            return Text(
              'Manifest version: ${version ?? (snapshot.connectionState == ConnectionState.done ? 'Unavailable' : 'Loading…')}',
              style: monoMetaStyle(scheme),
            );
          },
        ),
        const SizedBox(height: 12),
        Text(
          'Copy a link to open it in your browser.',
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: scheme.onSurface.withValues(alpha: 0.7)),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: () => copyLink(
                'GitHub',
                'https://github.com/Prn-Ice/LenovoLegionLinuxFrontend',
              ),
              icon: Icon(
                copied == 'GitHub'
                    ? YaruIcons.checkbox_checked
                    : YaruIcons.copy,
              ),
              label: Text(
                copied == 'GitHub' ? 'Copied GitHub link' : 'Copy GitHub link',
              ),
            ),
            OutlinedButton.icon(
              onPressed: () => copyLink(
                'issue',
                'https://github.com/Prn-Ice/LenovoLegionLinuxFrontend/issues/new',
              ),
              icon: Icon(
                copied == 'issue' ? YaruIcons.checkbox_checked : YaruIcons.copy,
              ),
              label: Text(
                copied == 'issue' ? 'Copied issue link' : 'Copy issue link',
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _DiagnosticsTitleBar extends StatelessWidget
    implements PreferredSizeWidget {
  const _DiagnosticsTitleBar();

  @override
  Size get preferredSize => const Size.fromHeight(kYaruTitleBarHeight);

  @override
  Widget build(BuildContext context) => YaruWindowTitleBar(
    title: const Text('Diagnostics'),
    centerTitle: false,
    leading: BackButton(onPressed: () => Navigator.of(context).pop()),
  );
}
