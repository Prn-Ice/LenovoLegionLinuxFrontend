import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yaru/yaru.dart';

import '../../../core/providers/window_polling.dart';
import '../../../core/theme/legion_accent.dart';
import '../../../core/widgets/app_shell_components.dart';
import '../../../core/widgets/privileged_action_notice.dart';
import '../../analytics/bloc/analytics_event.dart';
import '../../analytics/models/sensor_record.dart';
import '../../analytics/providers/analytics_provider.dart';
import '../../analytics/view/widgets/telemetry_history_card.dart';
import '../../dashboard/widgets/quick_controls.dart';
import '../../sensors/bloc/live_sensor_event.dart';
import '../../sensors/models/live_sensor_scope.dart';
import '../../sensors/providers/live_sensor_provider.dart';
import '../../settings/providers/settings_provider.dart';
import '../bloc/fans_bloc.dart';
import '../bloc/fans_event.dart';
import '../bloc/fans_state.dart';
import '../models/fan_curve.dart';
import '../providers/fans_provider.dart';
import 'fan_cooling_deck.dart';
import 'fan_curve_editor.dart';

class FansPage extends ConsumerStatefulWidget {
  const FansPage({super.key});

  @override
  ConsumerState<FansPage> createState() => _FansPageState();
}

class _FansPageState extends ConsumerState<FansPage> {
  FanChannel _channel = FanChannel.cpu;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref
          .read(liveSensorBlocProvider.bloc)
          .add(const LiveSensorStarted(scope: LiveSensorScope.fans));
      ref.read(analyticsBlocProvider.bloc).add(const AnalyticsStarted());
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(fansBlocProvider);
    final sensors = ref.watch(liveSensorBlocProvider).snapshot;
    final analytics = ref.watch(analyticsBlocProvider);
    final visualStyle = ref.watch(
      settingsBlocProvider.select((s) => s.fanVisualStyle),
    );
    final windowVisible = ref.watch(windowVisibleProvider);
    final bloc = ref.read(fansBlocProvider.bloc);
    final analyticsBloc = ref.read(analyticsBlocProvider.bloc);
    final accent = Theme.of(context).colorScheme.primary;
    final hasFanControls =
        state.miniFanCurveEnabled != null ||
        state.maximumFanSpeedEnabled != null ||
        state.lockFanControllerEnabled != null;
    final currentTemperature = _channel == FanChannel.cpu
        ? sensors.cpuTempC
        : sensors.dgpu?.tempC ?? sensors.igpu?.tempC;
    final currentRpm = _channel == FanChannel.cpu
        ? sensors.fan1Rpm
        : sensors.fan2Rpm;

    if (state.isLoading && !state.hasLoaded) {
      return const Center(child: YaruCircularProgressIndicator());
    }

    final presetWrap =
        state.fanCurve?.schema != FanCurveSchema.speedOnly &&
            state.availablePresets.isNotEmpty
        ? _FanPresetWrap(
            availablePresets: state.availablePresets,
            selectedPreset: state.selectedPreset,
            recommendedPreset: state.recommendedPreset,
            onPowerSupply: state.onPowerSupply,
            enabled:
                !state.isApplying &&
                state.fanCurve?.canApplyPreset == true &&
                !state.fanCurveCapabilityStale,
            onPresetSelected: (preset) => _applyPreset(context, preset, bloc),
          )
        : null;

    return AppPageBody(
      errorMessage: state.errorMessage ?? analytics.errorMessage,
      children: [
        FanCoolingDeck(
          selectedChannel: _channel,
          onChannelSelected: state.isApplying
              ? null
              : (channel) => setState(() => _channel = channel),
          visualStyle: visualStyle,
          sensors: sensors,
          curve: state.fanCurve,
          platformProfile: state.platformProfile,
          accent: accent,
          animationsActive: windowVisible,
        ),
        const SizedBox(height: 16),
        if (state.fanCurve == null)
          FanCurveUnavailablePanel(
            channel: _channel,
            currentTemperature: currentTemperature,
            currentRpm: currentRpm,
            accent: accent,
            showSensorSummary: false,
            headerTrailing: presetWrap,
          )
        else
          FanCurveEditor(
            curve: state.fanCurve!,
            channel: _channel,
            currentTemperature: currentTemperature,
            currentRpm: currentRpm,
            accent: accent,
            platformProfile: state.platformProfile,
            headerTrailing: presetWrap,
            enabled:
                !state.isApplying &&
                state.fanCurve!.canEdit &&
                !state.fanCurveCapabilityStale,
            dirty: state.fanCurveDirty,
            isApplying: state.isApplying,
            onPointChanged: (index, point) =>
                bloc.add(FanCurvePointUpdated(index: index, point: point)),
            onSave:
                state.fanCurveDirty &&
                    !state.isApplying &&
                    state.fanCurve!.canEdit &&
                    !state.fanCurveCapabilityStale
                ? () => _saveCurve(context, bloc)
                : null,
          ),
        if (state.fanCurveCapabilityStale) ...[
          const Text(
            'Fan-table support changed. Your earlier draft is preserved, '
            'but cannot be applied to the current table. Refresh to check again '
            'or discard the draft to view the current table.',
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: state.isApplying
                  ? null
                  : () => ref
                        .read(fansBlocProvider.bloc)
                        .add(const FanCurveDraftDiscarded()),
              child: const Text('Discard draft'),
            ),
          ),
        ],
        const SizedBox(height: 16),
        TelemetryHistoryCard(
          history: analytics.history,
          window: analytics.window,
          isCollecting: analytics.isCollecting,
          accentColor: accent,
          onWindowChanged: analyticsBloc.add,
          options: const [
            TelemetrySeriesOption(
              label: 'CPU fan RPM',
              unit: 'RPM',
              minimumY: 0,
              valueOf: _fan1Speed,
            ),
            TelemetrySeriesOption(
              label: 'GPU fan RPM',
              unit: 'RPM',
              minimumY: 0,
              valueOf: _fan2Speed,
            ),
            TelemetrySeriesOption(
              label: 'CPU temperature',
              unit: '°C',
              valueOf: _cpuTemperature,
            ),
            TelemetrySeriesOption(
              label: 'GPU temperature',
              unit: '°C',
              valueOf: _gpuTemperature,
            ),
          ],
        ),
        if (hasFanControls) ...[
          const SizedBox(height: 16),
          _FanControls(
            state: state,
            accent: accent,
            onMiniFanCurveChanged: (enabled) =>
                _setMiniFanCurve(context, bloc, enabled),
            onMaximumFanSpeedChanged: (enabled) =>
                _setMaximumFanSpeed(context, bloc, enabled),
            onLockFanControllerChanged: (enabled) =>
                _setLockFanController(context, bloc, enabled),
          ),
        ],
      ],
    );
  }

  Future<void> _applyPreset(
    BuildContext context,
    String preset,
    FansBloc bloc,
  ) async {
    bloc.add(FansPresetSelectionChanged(preset));
    final confirmed = await confirmPrivilegedAction(
      context,
      title: 'Apply ${_presetDisplayName(preset)} preset',
      message:
          'Apply this preset for ${_presetContext(preset).toLowerCase()}? You may be asked to authenticate.',
      confirmLabel: 'Apply preset',
    );
    if (!context.mounted || !confirmed) return;
    bloc.add(const FansApplySelectedPresetRequested());
  }

  Future<void> _setMaximumFanSpeed(
    BuildContext context,
    FansBloc bloc,
    bool enabled,
  ) async {
    final confirmed = await confirmPrivilegedAction(
      context,
      title: enabled ? 'Enable maximum fan speed' : 'Disable maximum fan speed',
      message: 'Maximum fan speed overrides normal curve control and may increase noise and power use. This change requires privileged access.',
      confirmLabel: enabled ? 'Enable' : 'Disable',
    );
    if (!context.mounted || !confirmed) return;
    bloc.add(MaximumFanSpeedSetRequested(enabled));
  }

  Future<void> _saveCurve(BuildContext context, FansBloc bloc) async {
    final confirmed = await confirmPrivilegedAction(
      context,
      title: 'Apply fan curve',
      message: 'Apply this fan curve? You may be asked to authenticate.',
      confirmLabel: 'Apply curve',
    );
    if (!context.mounted || !confirmed) return;
    bloc.add(const FanCurveSaveRequested());
  }

  Future<void> _setMiniFanCurve(
    BuildContext context,
    FansBloc bloc,
    bool enabled,
  ) async {
    final confirmed = await confirmPrivilegedAction(
      context,
      title: 'Set mini fan curve',
      message: 'This changes the embedded controller fan behavior and requires privileged access.',
      confirmLabel: 'Apply',
    );
    if (!context.mounted || !confirmed) return;
    bloc.add(MiniFanCurveSetRequested(enabled));
  }

  Future<void> _setLockFanController(
    BuildContext context,
    FansBloc bloc,
    bool enabled,
  ) async {
    final confirmed = await confirmPrivilegedAction(
      context,
      title: 'Change fan controller lock',
      message: 'Locking the embedded controller fan state requires privileged access.',
      confirmLabel: 'Apply',
    );
    if (!context.mounted || !confirmed) return;
    bloc.add(LockFanControllerSetRequested(enabled));
  }
}

class _FanPresetWrap extends StatelessWidget {
  const _FanPresetWrap({
    required this.availablePresets,
    required this.selectedPreset,
    required this.recommendedPreset,
    required this.onPowerSupply,
    required this.enabled,
    required this.onPresetSelected,
  });

  final List<String> availablePresets;
  final String? selectedPreset;
  final String? recommendedPreset;
  final bool? onPowerSupply;
  final bool enabled;
  final ValueChanged<String> onPresetSelected;

  @override
  Widget build(BuildContext context) {
    final suffix = switch (onPowerSupply) {
      true => '-ac',
      false => '-battery',
      null => null,
    };
    final contextualPresets = suffix == null
        ? availablePresets
        : availablePresets
              .where((preset) => preset.endsWith(suffix))
              .toList(growable: false);
    final visiblePresets = contextualPresets.isEmpty
        ? availablePresets
        : contextualPresets;

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final preset in visiblePresets)
          _PresetChip(
            preset: preset,
            selected: preset == selectedPreset,
            recommended: preset == recommendedPreset,
            showContext: suffix == null,
            enabled: enabled,
            onSelected: onPresetSelected,
          ),
      ],
    );
  }
}

class _PresetChip extends StatelessWidget {
  const _PresetChip({
    required this.preset,
    required this.selected,
    required this.recommended,
    required this.showContext,
    required this.enabled,
    required this.onSelected,
  });

  final String preset;
  final bool selected;
  final bool recommended;
  final bool showContext;
  final bool enabled;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = _presetAccent(preset);

    return ChoiceChip(
      key: ValueKey('fan-preset-$preset'),
      selected: selected,
      selectedColor: Color.alphaBlend(
        accent.withValues(alpha: 0.2),
        scheme.surface,
      ),
      side: selected ? BorderSide(color: accent.withValues(alpha: 0.55)) : null,
      checkmarkColor: accent,
      labelStyle: selected
          ? Theme.of(context).textTheme.labelLarge
                ?.copyWith(color: scheme.onSurface)
          : null,
      onSelected: enabled ? (_) => onSelected(preset) : null,
      avatar: recommended
          ? Icon(
              YaruIcons.star_filled,
              size: 15,
              color: selected ? accent : scheme.onSurfaceVariant,
            )
          : null,
      label: Text(
        showContext
            ? '${_presetDisplayName(preset)} (${_presetContextLabel(preset)})'
            : _presetDisplayName(preset),
      ),
    );
  }
}

class _FanControls extends StatelessWidget {
  const _FanControls({
    required this.state,
    required this.accent,
    required this.onMiniFanCurveChanged,
    required this.onMaximumFanSpeedChanged,
    required this.onLockFanControllerChanged,
  });

  final FansState state;
  final Color accent;
  final ValueChanged<bool> onMiniFanCurveChanged;
  final ValueChanged<bool> onMaximumFanSpeedChanged;
  final ValueChanged<bool> onLockFanControllerChanged;

  @override
  Widget build(BuildContext context) {
    final controls = <QuickControl>[
      if (state.miniFanCurveEnabled case final value?)
        QuickControl(
          widgetKey: const ValueKey('mini-fan-curve'),
          icon: YaruIcons.snow,
          value: value,
          onChanged: state.isApplying ? null : onMiniFanCurveChanged,
          title: 'Reduce fan cycling',
          subtitle: state.isApplying
              ? 'Applying change...'
              : "Use the controller's low-temperature fan behavior.",
        ),
      if (state.maximumFanSpeedEnabled case final value?) ...[
        () {
          final canToggle = state.platformProfile == 'custom' || value;
          return QuickControl(
            widgetKey: const ValueKey('maximum-fan-speed'),
            icon: YaruIcons.meter_9,
            value: value,
            onChanged: state.isApplying || !canToggle
                ? null
                : onMaximumFanSpeedChanged,
            title: 'Maximum fan speed',
            subtitle: state.isApplying
                ? 'Applying change...'
                : !canToggle
                ? 'Switch to Custom power mode to use maximum fan speed.'
                : 'Run both fans at full speed until disabled.',
          );
        }(),
      ],
      if (state.lockFanControllerEnabled case final value?)
        QuickControl(
          widgetKey: const ValueKey('lock-fan-controller'),
          icon: YaruIcons.lock,
          value: value,
          onChanged: state.isApplying ? null : onLockFanControllerChanged,
          title: 'Lock fan controller',
          subtitle: state.isApplying
              ? 'Applying change...'
              : 'Enable the driver\'s fan controller lock.',
        ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Fan controls', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 10),
        QuickControls(accent: accent, controls: controls),
      ],
    );
  }
}

String _presetDisplayName(String preset) {
  final parts = preset.split('-');
  if (parts.isNotEmpty && (parts.last == 'ac' || parts.last == 'battery')) {
    parts.removeLast();
  }
  switch (parts.join('-')) {
    case 'quiet':
      return 'Silent';
    case 'performance':
      return 'Aggressive';
    case 'balanced-performance':
      return 'Custom';
  }
  return parts
      .map((part) => '${part[0].toUpperCase()}${part.substring(1)}')
      .join(' ');
}

String _presetContext(String preset) {
  if (preset.endsWith('-ac')) return 'AC power';
  if (preset.endsWith('-battery')) return 'Battery power';
  return 'All power contexts';
}

String _presetContextLabel(String preset) {
  if (preset.endsWith('-ac')) return 'AC';
  if (preset.endsWith('-battery')) return 'battery';
  return 'all power';
}

Color _presetAccent(String preset) {
  final profile = preset.endsWith('-battery')
      ? preset.substring(0, preset.length - '-battery'.length)
      : preset.endsWith('-ac')
      ? preset.substring(0, preset.length - '-ac'.length)
      : preset;
  return LegionAccent.fromPowerModeValue(profile)?.color ??
      LegionAccent.custom.color;
}

double? _fan1Speed(SensorRecord record) => record.fan1Rpm?.toDouble();

double? _fan2Speed(SensorRecord record) => record.fan2Rpm?.toDouble();

double? _cpuTemperature(SensorRecord record) => record.cpuTempC;

double? _gpuTemperature(SensorRecord record) =>
    record.dgpuTempC ?? record.gpuTempC;
