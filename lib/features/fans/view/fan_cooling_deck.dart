import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/widgets/metric_text.dart';
import '../../../core/widgets/surface_card.dart';
import '../../sensors/models/live_sensor_snapshot.dart';
import '../../settings/models/fan_visual_style.dart';
import '../models/fan_curve.dart';

/// Returns the rounded fan speed percentage when [rpm] and a positive [maxRpm]
/// are available, or null otherwise.
int? fanSpeedPercent(int? rpm, int? maxRpm) {
  if (rpm == null || maxRpm == null || maxRpm <= 0) return null;
  return (rpm / maxRpm * 100).round().clamp(0, 100);
}

/// Maps live fan [rpm] to a smooth visual angular velocity in radians/second.
///
/// Stops completely at `0 RPM` or missing readings, exaggerates slowness at
/// lower RPMs so speed scaling reads clearly, and caps top speed to avoid
/// 60 Hz stroboscopic aliasing.
double fanVisualRadiansPerSecond(int? rpm, int? maxRpm) {
  if (rpm == null || rpm <= 0) return 0.0;
  final effectiveMax = maxRpm != null && maxRpm > 0 ? maxRpm : 5000;
  final fraction = (rpm / effectiveMax).clamp(0.0, 1.0);
  return 0.18 + 8.82 * math.pow(fraction, 2.2);
}

/// Interactive dual-fan cooling assembly header for the Fans page.
///
/// Displays live CPU and GPU fan telemetry alongside a selectable dual-blower
/// cooling unit rendered in either [FanVisualStyle.flat] (Yaru 2D schematic) or
/// [FanVisualStyle.machined] (shaded hardware view).
class FanCoolingDeck extends StatefulWidget {
  const FanCoolingDeck({
    super.key,
    required this.selectedChannel,
    required this.onChannelSelected,
    required this.visualStyle,
    required this.sensors,
    required this.curve,
    required this.accent,
    this.platformProfile,
    this.animationsActive = true,
  });

  final FanChannel selectedChannel;
  final ValueChanged<FanChannel>? onChannelSelected;
  final FanVisualStyle visualStyle;
  final LiveSensorSnapshot sensors;
  final FanCurve? curve;
  final Color accent;
  final String? platformProfile;
  final bool animationsActive;

  @override
  State<FanCoolingDeck> createState() => _FanCoolingDeckState();
}

class _FanCoolingDeckState extends State<FanCoolingDeck>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final Ticker _ticker;
  final ValueNotifier<double> _cpuAngle = ValueNotifier(0);
  final ValueNotifier<double> _gpuAngle = ValueNotifier(0);

  double _cpuVelocity = 0;
  double _gpuVelocity = 0;
  Duration? _lastElapsed;
  bool _isAppFocused = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _isAppFocused = _isResumed(WidgetsBinding.instance.lifecycleState);
    _ticker = createTicker(_onTick);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncTicker();
  }

  @override
  void didUpdateWidget(covariant FanCoolingDeck oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncTicker();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _isAppFocused = _isResumed(state);
    _syncTicker();
  }

  static bool _isResumed(AppLifecycleState? state) =>
      state == null || state == AppLifecycleState.resumed;

  bool get _reduceMotion =>
      !mounted ? false : MediaQuery.disableAnimationsOf(context);

  double get _targetCpuVelocity => fanVisualRadiansPerSecond(
    widget.sensors.fan1Rpm,
    widget.sensors.fan1MaxRpm ?? widget.curve?.fan1MaxRpm,
  );

  double get _targetGpuVelocity => fanVisualRadiansPerSecond(
    widget.sensors.fan2Rpm,
    widget.sensors.fan2MaxRpm ?? widget.curve?.fan2MaxRpm,
  );

  bool get _shouldAnimate {
    if (!widget.animationsActive || !_isAppFocused || _reduceMotion) {
      return false;
    }
    return _targetCpuVelocity > 0 ||
        _targetGpuVelocity > 0 ||
        _cpuVelocity > 0.01 ||
        _gpuVelocity > 0.01;
  }

  void _syncTicker() {
    if (!_shouldAnimate) {
      if (_ticker.isActive) {
        _ticker.stop();
      }
      _lastElapsed = null;
      if (_targetCpuVelocity == 0) _cpuVelocity = 0;
      if (_targetGpuVelocity == 0) _gpuVelocity = 0;
      return;
    }
    if (!_ticker.isActive) {
      _lastElapsed = null;
      _ticker.start();
    }
  }

  void _onTick(Duration elapsed) {
    if (!_shouldAnimate) {
      _syncTicker();
      return;
    }
    final previous = _lastElapsed;
    _lastElapsed = elapsed;
    if (previous == null) return;

    final dt = ((elapsed - previous).inMicroseconds / 1e6).clamp(0.0, 0.05);
    if (dt <= 0) return;

    final blend = (dt * 6.0).clamp(0.0, 1.0);
    _cpuVelocity += (_targetCpuVelocity - _cpuVelocity) * blend;
    _gpuVelocity += (_targetGpuVelocity - _gpuVelocity) * blend;

    if (_targetCpuVelocity == 0 && _cpuVelocity < 0.01) _cpuVelocity = 0;
    if (_targetGpuVelocity == 0 && _gpuVelocity < 0.01) _gpuVelocity = 0;

    if (_cpuVelocity > 0) {
      _cpuAngle.value = (_cpuAngle.value + _cpuVelocity * dt) % (math.pi * 2);
    }
    if (_gpuVelocity > 0) {
      _gpuAngle.value = (_gpuAngle.value + _gpuVelocity * dt) % (math.pi * 2);
    }

    if (_cpuVelocity == 0 && _gpuVelocity == 0) {
      _syncTicker();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker.dispose();
    _cpuAngle.dispose();
    _gpuAngle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final showEstimatedStep =
        widget.curve != null &&
        widget.curve!.schema == FanCurveSchema.speedOnly &&
        !widget.curve!.isInactiveCustomTable(
          platformProfile: widget.platformProfile,
        );

    final cpuInfo = _FanTelemetryData(
      channel: FanChannel.cpu,
      rpm: widget.sensors.fan1Rpm,
      maxRpm: widget.sensors.fan1MaxRpm ?? widget.curve?.fan1MaxRpm,
      temperature: widget.sensors.cpuTempC,
      stepIndex: showEstimatedStep
          ? nearestStepIndex(
              widget.curve!,
              FanChannel.cpu,
              widget.sensors.fan1Rpm,
            )
          : null,
      stepCount: widget.curve?.points.length,
    );
    final gpuInfo = _FanTelemetryData(
      channel: FanChannel.gpu,
      rpm: widget.sensors.fan2Rpm,
      maxRpm: widget.sensors.fan2MaxRpm ?? widget.curve?.fan2MaxRpm,
      temperature: widget.sensors.dgpu?.tempC ?? widget.sensors.igpu?.tempC,
      stepIndex: showEstimatedStep
          ? nearestStepIndex(
              widget.curve!,
              FanChannel.gpu,
              widget.sensors.fan2Rpm,
            )
          : null,
      stepCount: widget.curve?.points.length,
    );

    final cardFill = isDark
        ? Color.alphaBlend(
            Colors.white.withValues(alpha: 0.045),
            scheme.surface,
          )
        : const Color(0xffFFFFFF);

    return SurfaceCard(
      padding: EdgeInsets.zero,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            LayoutBuilder(
              builder: (context, constraints) {
                if (constraints.maxWidth >= 660) {
                  return _WideCoolingDeck(
                    width: constraints.maxWidth,
                    selectedChannel: widget.selectedChannel,
                    onChannelSelected: widget.onChannelSelected,
                    visualStyle: widget.visualStyle,
                    accent: widget.accent,
                    cardFill: cardFill,
                    cpuInfo: cpuInfo,
                    gpuInfo: gpuInfo,
                    cpuAngle: _cpuAngle,
                    gpuAngle: _gpuAngle,
                  );
                }
                return _NarrowCoolingDeck(
                  width: constraints.maxWidth,
                  selectedChannel: widget.selectedChannel,
                  onChannelSelected: widget.onChannelSelected,
                  visualStyle: widget.visualStyle,
                  accent: widget.accent,
                  cardFill: cardFill,
                  cpuInfo: cpuInfo,
                  gpuInfo: gpuInfo,
                  cpuAngle: _cpuAngle,
                  gpuAngle: _gpuAngle,
                );
              },
            ),
            if (widget.sensors.fan3Rpm case final fan3Rpm?)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  border: Border(
                    top: BorderSide(
                      color: scheme.onSurface.withValues(alpha: 0.08),
                    ),
                  ),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Additional fan',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: scheme.onSurface.withValues(alpha: 0.7),
                      ),
                    ),
                    Text('$fan3Rpm RPM', style: monoBarStyle(scheme.onSurface)),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _WideCoolingDeck extends StatelessWidget {
  const _WideCoolingDeck({
    required this.width,
    required this.selectedChannel,
    required this.onChannelSelected,
    required this.visualStyle,
    required this.accent,
    required this.cardFill,
    required this.cpuInfo,
    required this.gpuInfo,
    required this.cpuAngle,
    required this.gpuAngle,
  });

  final double width;
  final FanChannel selectedChannel;
  final ValueChanged<FanChannel>? onChannelSelected;
  final FanVisualStyle visualStyle;
  final Color accent;
  final Color cardFill;
  final _FanTelemetryData cpuInfo;
  final _FanTelemetryData gpuInfo;
  final ValueNotifier<double> cpuAngle;
  final ValueNotifier<double> gpuAngle;

  @override
  Widget build(BuildContext context) {
    final assemblyWidth = (width - 340).clamp(280.0, 470.0);
    final assemblyHeight = assemblyWidth * _CoolingAssembly.aspectInverse;
    final deckHeight = math.max(198.0, assemblyHeight + 28);

    return SizedBox(
      height: deckHeight,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned.fill(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: _HalfHighlight(
                    selected: selectedChannel == FanChannel.cpu,
                    visualStyle: visualStyle,
                    accent: accent,
                    cardFill: cardFill,
                    isLeft: true,
                  ),
                ),
                Expanded(
                  child: _HalfHighlight(
                    selected: selectedChannel == FanChannel.gpu,
                    visualStyle: visualStyle,
                    accent: accent,
                    cardFill: cardFill,
                    isLeft: false,
                  ),
                ),
              ],
            ),
          ),
          IgnorePointer(
            child: _CoolingAssembly(
              width: assemblyWidth,
              visualStyle: visualStyle,
              selectedChannel: selectedChannel,
              accent: accent,
              cpuFraction: (cpuInfo.percent ?? 0) / 100,
              gpuFraction: (gpuInfo.percent ?? 0) / 100,
              cpuAngle: cpuAngle,
              gpuAngle: gpuAngle,
            ),
          ),
          Positioned.fill(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: _ChannelTarget(
                    targetKey: const ValueKey('fan-channel-cpu'),
                    info: cpuInfo,
                    selected: selectedChannel == FanChannel.cpu,
                    accent: accent,
                    alignEnd: false,
                    padding: const EdgeInsets.fromLTRB(22, 18, 12, 18),
                    onTap: onChannelSelected == null
                        ? null
                        : () => onChannelSelected!(FanChannel.cpu),
                  ),
                ),
                Expanded(
                  child: _ChannelTarget(
                    targetKey: const ValueKey('fan-channel-gpu'),
                    info: gpuInfo,
                    selected: selectedChannel == FanChannel.gpu,
                    accent: accent,
                    alignEnd: true,
                    padding: const EdgeInsets.fromLTRB(12, 18, 22, 18),
                    onTap: onChannelSelected == null
                        ? null
                        : () => onChannelSelected!(FanChannel.gpu),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _NarrowCoolingDeck extends StatelessWidget {
  const _NarrowCoolingDeck({
    required this.width,
    required this.selectedChannel,
    required this.onChannelSelected,
    required this.visualStyle,
    required this.accent,
    required this.cardFill,
    required this.cpuInfo,
    required this.gpuInfo,
    required this.cpuAngle,
    required this.gpuAngle,
  });

  final double width;
  final FanChannel selectedChannel;
  final ValueChanged<FanChannel>? onChannelSelected;
  final FanVisualStyle visualStyle;
  final Color accent;
  final Color cardFill;
  final _FanTelemetryData cpuInfo;
  final _FanTelemetryData gpuInfo;
  final ValueNotifier<double> cpuAngle;
  final ValueNotifier<double> gpuAngle;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final assemblyWidth = math.min(width - 20, 340.0);
    final stackVertically = width < 380;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 14, 12, 10),
          child: Center(
            child: Stack(
              children: [
                _CoolingAssembly(
                  width: assemblyWidth,
                  visualStyle: visualStyle,
                  selectedChannel: selectedChannel,
                  accent: accent,
                  cpuFraction: (cpuInfo.percent ?? 0) / 100,
                  gpuFraction: (gpuInfo.percent ?? 0) / 100,
                  cpuAngle: cpuAngle,
                  gpuAngle: gpuAngle,
                ),
                if (onChannelSelected != null)
                  Positioned.fill(
                    child: Row(
                      children: [
                        Expanded(
                          child: GestureDetector(
                            behavior: HitTestBehavior.translucent,
                            onTap: () => onChannelSelected!(FanChannel.cpu),
                          ),
                        ),
                        Expanded(
                          child: GestureDetector(
                            behavior: HitTestBehavior.translucent,
                            onTap: () => onChannelSelected!(FanChannel.gpu),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
        Divider(height: 1, color: scheme.onSurface.withValues(alpha: 0.06)),
        if (stackVertically) ...[
          _NarrowChannelBox(
            targetKey: const ValueKey('fan-channel-cpu'),
            info: cpuInfo,
            selected: selectedChannel == FanChannel.cpu,
            visualStyle: visualStyle,
            accent: accent,
            cardFill: cardFill,
            onTap: onChannelSelected == null
                ? null
                : () => onChannelSelected!(FanChannel.cpu),
          ),
          Divider(height: 1, color: scheme.onSurface.withValues(alpha: 0.06)),
          _NarrowChannelBox(
            targetKey: const ValueKey('fan-channel-gpu'),
            info: gpuInfo,
            selected: selectedChannel == FanChannel.gpu,
            visualStyle: visualStyle,
            accent: accent,
            cardFill: cardFill,
            onTap: onChannelSelected == null
                ? null
                : () => onChannelSelected!(FanChannel.gpu),
          ),
        ] else
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: _NarrowChannelBox(
                    targetKey: const ValueKey('fan-channel-cpu'),
                    info: cpuInfo,
                    selected: selectedChannel == FanChannel.cpu,
                    visualStyle: visualStyle,
                    accent: accent,
                    cardFill: cardFill,
                    onTap: onChannelSelected == null
                        ? null
                        : () => onChannelSelected!(FanChannel.cpu),
                  ),
                ),
                VerticalDivider(
                  width: 1,
                  color: scheme.onSurface.withValues(alpha: 0.06),
                ),
                Expanded(
                  child: _NarrowChannelBox(
                    targetKey: const ValueKey('fan-channel-gpu'),
                    info: gpuInfo,
                    selected: selectedChannel == FanChannel.gpu,
                    visualStyle: visualStyle,
                    accent: accent,
                    cardFill: cardFill,
                    onTap: onChannelSelected == null
                        ? null
                        : () => onChannelSelected!(FanChannel.gpu),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _NarrowChannelBox extends StatelessWidget {
  const _NarrowChannelBox({
    required this.targetKey,
    required this.info,
    required this.selected,
    required this.visualStyle,
    required this.accent,
    required this.cardFill,
    required this.onTap,
  });

  final Key targetKey;
  final _FanTelemetryData info;
  final bool selected;
  final FanVisualStyle visualStyle;
  final Color accent;
  final Color cardFill;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final showHighlight = selected && visualStyle == FanVisualStyle.flat;
    final fill = showHighlight
        ? Color.alphaBlend(
            accent.withValues(alpha: isDark ? 0.11 : 0.08),
            cardFill,
          )
        : Colors.transparent;

    return Padding(
      padding: showHighlight ? const EdgeInsets.all(4) : EdgeInsets.zero,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: fill,
          borderRadius: showHighlight ? BorderRadius.circular(9) : null,
          border: showHighlight
              ? Border.all(color: accent.withValues(alpha: 0.28))
              : null,
        ),
        child: _ChannelTarget(
          targetKey: targetKey,
          info: info,
          selected: selected,
          accent: accent,
          alignEnd: false,
          padding: EdgeInsets.symmetric(
            horizontal: showHighlight ? 10 : 14,
            vertical: showHighlight ? 8 : 12,
          ),
          onTap: onTap,
        ),
      ),
    );
  }
}

class _HalfHighlight extends StatelessWidget {
  const _HalfHighlight({
    required this.selected,
    required this.visualStyle,
    required this.accent,
    required this.cardFill,
    required this.isLeft,
  });

  final bool selected;
  final FanVisualStyle visualStyle;
  final Color accent;
  final Color cardFill;
  final bool isLeft;

  @override
  Widget build(BuildContext context) {
    if (!selected || visualStyle != FanVisualStyle.flat) {
      return const SizedBox.expand();
    }
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: EdgeInsets.fromLTRB(isLeft ? 5 : 2, 5, isLeft ? 2 : 5, 5),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Color.alphaBlend(
            accent.withValues(alpha: isDark ? 0.11 : 0.08),
            cardFill,
          ),
          borderRadius: BorderRadius.circular(9),
          border: Border.all(color: accent.withValues(alpha: 0.28)),
        ),
        child: const SizedBox.expand(),
      ),
    );
  }
}

class _ChannelTarget extends StatelessWidget {
  const _ChannelTarget({
    required this.targetKey,
    required this.info,
    required this.selected,
    required this.accent,
    required this.alignEnd,
    required this.padding,
    required this.onTap,
  });

  final Key targetKey;
  final _FanTelemetryData info;
  final bool selected;
  final Color accent;
  final bool alignEnd;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final titleColor = scheme.onSurface.withValues(
      alpha: selected ? 0.92 : 0.72,
    );
    final readoutColor = scheme.onSurface.withValues(
      alpha: selected ? 0.88 : 0.74,
    );
    final crossAlign = alignEnd
        ? CrossAxisAlignment.end
        : CrossAxisAlignment.start;
    final textAlign = alignEnd ? TextAlign.end : TextAlign.start;

    return Semantics(
      button: true,
      selected: selected,
      enabled: onTap != null,
      label: info.semanticLabel(selected: selected),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: targetKey,
          onTap: onTap,
          hoverColor: scheme.onSurface.withValues(alpha: 0.04),
          focusColor: accent.withValues(alpha: 0.12),
          child: Padding(
            padding: padding,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: crossAlign,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (alignEnd && selected) ...[
                      _SelectedDot(accent: accent),
                      const SizedBox(width: 7),
                    ],
                    Text(
                      info.channel.label,
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: titleColor,
                      ),
                    ),
                    if (!alignEnd && selected) ...[
                      const SizedBox(width: 7),
                      _SelectedDot(accent: accent),
                    ],
                  ],
                ),
                const SizedBox(height: 5),
                if (info.rpm == null)
                  Text('—', style: monoReadoutStyle(readoutColor))
                else
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: '${info.rpm}',
                          style: monoReadoutStyle(readoutColor),
                        ),
                        TextSpan(text: ' RPM', style: monoUnitStyle(scheme)),
                      ],
                    ),
                    textAlign: textAlign,
                  ),
                const SizedBox(height: 4),
                Text(
                  info.temperatureAndPercentLabel,
                  style: monoMetaStyle(scheme),
                  textAlign: textAlign,
                ),
                if (info.stepLabel case final stepText?) ...[
                  const SizedBox(height: 2),
                  Text(
                    stepText,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurface.withValues(alpha: 0.56),
                    ),
                    textAlign: textAlign,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SelectedDot extends StatelessWidget {
  const _SelectedDot({required this.accent});

  final Color accent;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 6,
      height: 6,
      decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
    );
  }
}

class _FanTelemetryData {
  const _FanTelemetryData({
    required this.channel,
    required this.rpm,
    required this.maxRpm,
    required this.temperature,
    required this.stepIndex,
    required this.stepCount,
  });

  final FanChannel channel;
  final int? rpm;
  final int? maxRpm;
  final double? temperature;
  final int? stepIndex;
  final int? stepCount;

  int? get percent => fanSpeedPercent(rpm, maxRpm);

  String get temperatureLabel =>
      temperature == null ? '—' : '${temperature!.round()}°C';

  String get temperatureAndPercentLabel {
    final pct = percent;
    if (pct == null) return temperatureLabel;
    return '$temperatureLabel · $pct% of max';
  }

  String? get stepLabel {
    if (stepIndex == null || stepCount == null) return null;
    return 'Step ${stepIndex! + 1} of $stepCount (estimated)';
  }

  String semanticLabel({required bool selected}) {
    final parts = <String>[
      channel.label,
      if (selected) 'selected',
      rpm == null ? 'speed unavailable' : '$rpm RPM',
      if (percent case final pct?) '$pct% of max',
      temperature == null
          ? 'temperature unavailable'
          : '${temperature!.round()} degrees Celsius',
      ?stepLabel,
    ];
    return parts.join(', ');
  }
}

class _CoolingAssembly extends StatelessWidget {
  const _CoolingAssembly({
    required this.width,
    required this.visualStyle,
    required this.selectedChannel,
    required this.accent,
    required this.cpuFraction,
    required this.gpuFraction,
    required this.cpuAngle,
    required this.gpuAngle,
  });

  static const double _logicalWidth = 340;
  static const double _logicalHeight = 156;
  static const double aspectInverse = _logicalHeight / _logicalWidth;

  static const Offset _cpuCenter = Offset(68, 92);
  static const Offset _gpuCenter = Offset(272, 92);
  static const double _rotorRadius = 33.5;

  final double width;
  final FanVisualStyle visualStyle;
  final FanChannel selectedChannel;
  final Color accent;
  final double cpuFraction;
  final double gpuFraction;
  final ValueNotifier<double> cpuAngle;
  final ValueNotifier<double> gpuAngle;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final scale = width / _logicalWidth;
    final height = _logicalHeight * scale;
    final rotorDiameter = _rotorRadius * 2 * scale;

    return SizedBox(
      width: width,
      height: height,
      child: Stack(
        children: [
          Positioned.fill(
            child: CustomPaint(
              painter: _CoolingAssemblyPainter(
                visualStyle: visualStyle,
                selectedChannel: selectedChannel,
                accent: accent,
                scheme: scheme,
                isDark: isDark,
                cpuFraction: cpuFraction,
                gpuFraction: gpuFraction,
              ),
            ),
          ),
          Positioned(
            left: (_cpuCenter.dx - _rotorRadius) * scale,
            top: (_cpuCenter.dy - _rotorRadius) * scale,
            width: rotorDiameter,
            height: rotorDiameter,
            child: RepaintBoundary(
              child: CustomPaint(
                key: const ValueKey('fan-rotor-cpu'),
                painter: FanRotorPainter(
                  angleListenable: cpuAngle,
                  visualStyle: visualStyle,
                  selected: selectedChannel == FanChannel.cpu,
                  speedFraction: cpuFraction,
                  mirrored: false,
                  scheme: scheme,
                  isDark: isDark,
                ),
              ),
            ),
          ),
          Positioned(
            left: (_gpuCenter.dx - _rotorRadius) * scale,
            top: (_gpuCenter.dy - _rotorRadius) * scale,
            width: rotorDiameter,
            height: rotorDiameter,
            child: RepaintBoundary(
              child: CustomPaint(
                key: const ValueKey('fan-rotor-gpu'),
                painter: FanRotorPainter(
                  angleListenable: gpuAngle,
                  visualStyle: visualStyle,
                  selected: selectedChannel == FanChannel.gpu,
                  speedFraction: gpuFraction,
                  mirrored: true,
                  scheme: scheme,
                  isDark: isDark,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Painter for the static heatsink, heatpipes, radiator fins, shrouds, and
/// radial speed arcs of the dual-fan assembly.
class _CoolingAssemblyPainter extends CustomPainter {
  const _CoolingAssemblyPainter({
    required this.visualStyle,
    required this.selectedChannel,
    required this.accent,
    required this.scheme,
    required this.isDark,
    required this.cpuFraction,
    required this.gpuFraction,
  });

  final FanVisualStyle visualStyle;
  final FanChannel selectedChannel;
  final Color accent;
  final ColorScheme scheme;
  final bool isDark;
  final double cpuFraction;
  final double gpuFraction;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.width / _CoolingAssembly._logicalWidth;
    canvas.save();
    canvas.scale(scale, scale);

    if (visualStyle == FanVisualStyle.flat) {
      _paintFlatAssembly(canvas);
    } else {
      _paintMachinedAssembly(canvas);
    }

    canvas.restore();
  }

  void _paintFlatAssembly(Canvas canvas) {
    final housingFill = Color.alphaBlend(
      scheme.onSurface.withValues(alpha: isDark ? 0.08 : 0.055),
      scheme.surface,
    );
    final pipeFill = Color.alphaBlend(
      scheme.onSurface.withValues(alpha: isDark ? 0.13 : 0.09),
      scheme.surface,
    );
    final wellFill = Color.alphaBlend(
      Colors.black.withValues(alpha: isDark ? 0.32 : 0.06),
      scheme.surface,
    );
    final lineColor = scheme.onSurface.withValues(alpha: isDark ? 0.24 : 0.20);
    final subtleLine = scheme.onSurface.withValues(alpha: isDark ? 0.14 : 0.12);

    final stroke = Paint()
      ..color = lineColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1;

    // Central coldplate + VRM bridge plates.
    final vrmPlate = RRect.fromRectAndRadius(
      const Rect.fromLTWH(122, 42, 96, 20),
      const Radius.circular(3),
    );
    final cpuColdplate = RRect.fromRectAndRadius(
      const Rect.fromLTWH(128, 66, 36, 40),
      const Radius.circular(3),
    );
    final gpuColdplate = RRect.fromRectAndRadius(
      const Rect.fromLTWH(172, 66, 42, 42),
      const Radius.circular(3),
    );
    for (final rect in [vrmPlate, cpuColdplate, gpuColdplate]) {
      canvas.drawRRect(rect, Paint()..color = housingFill);
      canvas.drawRRect(rect, stroke);
    }

    // Small retention tabs on coldplates.
    final tabPaint = Paint()..color = subtleLine;
    for (final tab in const [
      Rect.fromLTWH(138, 108, 18, 10),
      Rect.fromLTWH(182, 110, 20, 12),
    ]) {
      canvas.drawRect(tab, Paint()..color = housingFill);
      canvas.drawRect(
        tab,
        Paint()
          ..color = subtleLine
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1,
      );
      canvas.drawCircle(tab.center, 1.4, tabPaint);
    }

    // Top radiator fin stacks.
    _drawRadiatorFins(
      canvas,
      const Rect.fromLTWH(20, 10, 98, 28),
      fill: housingFill,
      border: lineColor,
      finColor: subtleLine,
    );
    _drawRadiatorFins(
      canvas,
      const Rect.fromLTWH(222, 10, 98, 28),
      fill: housingFill,
      border: lineColor,
      finColor: subtleLine,
    );

    // Blower shroud silhouettes.
    for (final center in const [
      _CoolingAssembly._cpuCenter,
      _CoolingAssembly._gpuCenter,
    ]) {
      final shroud = _blowerShroudPath(center);
      canvas.drawPath(shroud, Paint()..color = housingFill);
      canvas.drawPath(shroud, stroke);
      _drawMountingTabs(canvas, center, housingFill, lineColor);
    }

    // Flat bridged heatpipes.
    _drawFlatHeatpipes(canvas, pipeFill, lineColor);

    // Recessed circular fan wells + 270° radial speed arcs.
    _drawFlatWellAndArc(
      canvas,
      center: _CoolingAssembly._cpuCenter,
      wellFill: wellFill,
      border: lineColor,
      selected: selectedChannel == FanChannel.cpu,
      fraction: cpuFraction,
    );
    _drawFlatWellAndArc(
      canvas,
      center: _CoolingAssembly._gpuCenter,
      wellFill: wellFill,
      border: lineColor,
      selected: selectedChannel == FanChannel.gpu,
      fraction: gpuFraction,
    );
  }

  void _drawFlatWellAndArc(
    Canvas canvas, {
    required Offset center,
    required Color wellFill,
    required Color border,
    required bool selected,
    required double fraction,
  }) {
    canvas.drawCircle(center, 35.5, Paint()..color = wellFill);
    canvas.drawCircle(
      center,
      35.5,
      Paint()
        ..color = border
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );

    const arcRadius = 42.0;
    final arcRect = Rect.fromCircle(center: center, radius: arcRadius);
    const startAngle = math.pi * 3 / 4;
    const sweepAngle = math.pi * 3 / 2;

    canvas.drawArc(
      arcRect,
      startAngle,
      sweepAngle,
      false,
      Paint()
        ..color = scheme.onSurface.withValues(alpha: 0.08)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.2
        ..strokeCap = StrokeCap.round,
    );

    final clamped = fraction.clamp(0.0, 1.0);
    if (clamped > 0) {
      canvas.drawArc(
        arcRect,
        startAngle,
        sweepAngle * clamped,
        false,
        Paint()
          ..color = selected ? accent : scheme.onSurface.withValues(alpha: 0.32)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.2
          ..strokeCap = StrokeCap.round,
      );
    }
  }

  void _paintMachinedAssembly(Canvas canvas) {
    final shroudTop = isDark
        ? const Color(0xFF424347)
        : const Color(0xFFDAD8D4);
    final shroudBottom = isDark
        ? const Color(0xFF28292C)
        : const Color(0xFFB5B2AC);
    final rimHighlight = isDark
        ? Colors.white.withValues(alpha: 0.14)
        : Colors.white.withValues(alpha: 0.72);
    final rimShadow = isDark
        ? Colors.black.withValues(alpha: 0.55)
        : Colors.black.withValues(alpha: 0.18);
    final wellInner = isDark
        ? const Color(0xFF141517)
        : const Color(0xFF55565A);
    final wellOuter = isDark
        ? const Color(0xFF202124)
        : const Color(0xFF707176);

    // Subtle soft shadow underneath the hardware assembly.
    for (final center in const [
      _CoolingAssembly._cpuCenter,
      _CoolingAssembly._gpuCenter,
    ]) {
      canvas.drawPath(
        _blowerShroudPath(center.translate(0, 3)),
        Paint()
          ..color = Colors.black.withValues(alpha: isDark ? 0.35 : 0.12)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
      );
    }

    // Central thermal plate.
    final plateRect = const Rect.fromLTWH(122, 42, 96, 68);
    canvas.drawRRect(
      RRect.fromRectAndRadius(plateRect, const Radius.circular(4)),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [shroudTop, shroudBottom],
        ).createShader(plateRect),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(plateRect, const Radius.circular(4)),
      Paint()
        ..color = rimShadow
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );

    // Top radiator exhaust fins with metallic contrast.
    for (final radRect in const [
      Rect.fromLTWH(20, 10, 98, 28),
      Rect.fromLTWH(222, 10, 98, 28),
    ]) {
      _drawRadiatorFins(
        canvas,
        radRect,
        fill: shroudBottom,
        border: rimShadow,
        finColor: isDark
            ? Colors.white.withValues(alpha: 0.13)
            : Colors.black.withValues(alpha: 0.22),
      );
      canvas.drawLine(
        radRect.topLeft + const Offset(1, 1),
        radRect.topRight + const Offset(-1, 1),
        Paint()
          ..color = rimHighlight
          ..strokeWidth = 1,
      );
    }

    // Shaded blower shrouds.
    for (final center in const [
      _CoolingAssembly._cpuCenter,
      _CoolingAssembly._gpuCenter,
    ]) {
      final shroud = _blowerShroudPath(center);
      final bounds = shroud.getBounds();
      canvas.drawPath(
        shroud,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [shroudTop, shroudBottom],
          ).createShader(bounds),
      );
      canvas.drawPath(
        shroud,
        Paint()
          ..color = rimShadow
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.1,
      );
      _drawMountingTabs(canvas, center, shroudTop, rimShadow);
    }

    // Metallic bridged heatpipes (graphite + subtle dark copper blend).
    _drawMachinedHeatpipes(canvas, rimShadow);

    // Recessed blower wells + subtle progress rings.
    _drawMachinedWellAndRing(
      canvas,
      center: _CoolingAssembly._cpuCenter,
      wellInner: wellInner,
      wellOuter: wellOuter,
      rimHighlight: rimHighlight,
      selected: selectedChannel == FanChannel.cpu,
      fraction: cpuFraction,
    );
    _drawMachinedWellAndRing(
      canvas,
      center: _CoolingAssembly._gpuCenter,
      wellInner: wellInner,
      wellOuter: wellOuter,
      rimHighlight: rimHighlight,
      selected: selectedChannel == FanChannel.gpu,
      fraction: gpuFraction,
    );
  }

  void _drawMachinedWellAndRing(
    Canvas canvas, {
    required Offset center,
    required Color wellInner,
    required Color wellOuter,
    required Color rimHighlight,
    required bool selected,
    required double fraction,
  }) {
    final wellRect = Rect.fromCircle(center: center, radius: 36);
    canvas.drawCircle(
      center,
      36,
      Paint()
        ..shader = RadialGradient(
          colors: [wellInner, wellOuter],
          stops: const [0.35, 1.0],
        ).createShader(wellRect),
    );
    canvas.drawCircle(
      center,
      36,
      Paint()
        ..color = rimHighlight
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );

    const ringRadius = 42.5;
    final ringRect = Rect.fromCircle(center: center, radius: ringRadius);
    const startAngle = math.pi * 3 / 4;
    const sweepAngle = math.pi * 3 / 2;

    canvas.drawArc(
      ringRect,
      startAngle,
      sweepAngle,
      false,
      Paint()
        ..color = scheme.onSurface.withValues(alpha: 0.10)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.8
        ..strokeCap = StrokeCap.round,
    );

    final clamped = fraction.clamp(0.0, 1.0);
    if (clamped > 0) {
      canvas.drawArc(
        ringRect,
        startAngle,
        sweepAngle * clamped,
        false,
        Paint()
          ..color = selected ? accent : scheme.onSurface.withValues(alpha: 0.28)
          ..style = PaintingStyle.stroke
          ..strokeWidth = selected ? 3.2 : 2.6
          ..strokeCap = StrokeCap.round,
      );
    }

    if (selected) {
      canvas.drawCircle(
        center,
        46.5,
        Paint()
          ..color = accent.withValues(alpha: 0.35)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.0,
      );
    }
  }

  void _drawRadiatorFins(
    Canvas canvas,
    Rect rect, {
    required Color fill,
    required Color border,
    required Color finColor,
  }) {
    final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(3));
    canvas.drawRRect(rrect, Paint()..color = fill);
    final finPaint = Paint()
      ..color = finColor
      ..strokeWidth = 1.0;
    for (var x = rect.left + 4; x < rect.right - 3; x += 3.2) {
      canvas.drawLine(
        Offset(x, rect.top + 3),
        Offset(x, rect.bottom - 3),
        finPaint,
      );
    }
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = border
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );
  }

  Path _blowerShroudPath(Offset center) {
    final top = center.dy - 56;
    final left = center.dx - 48;
    final right = center.dx + 48;
    return Path()
      ..moveTo(left, top)
      ..lineTo(right, top)
      ..lineTo(right, center.dy)
      ..arcToPoint(
        Offset(left, center.dy),
        radius: const Radius.circular(48),
        clockwise: true,
      )
      ..close();
  }

  void _drawMountingTabs(
    Canvas canvas,
    Offset center,
    Color fill,
    Color stroke,
  ) {
    final offsets = [
      Offset(center.dx - 45, center.dy + 28),
      Offset(center.dx + 45, center.dy + 28),
      Offset(center.dx, center.dy + 49),
    ];
    for (final pt in offsets) {
      canvas.drawCircle(pt, 4.2, Paint()..color = fill);
      canvas.drawCircle(
        pt,
        4.2,
        Paint()
          ..color = stroke
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.0,
      );
      canvas.drawCircle(pt, 1.4, Paint()..color = stroke);
    }
  }

  void _drawFlatHeatpipes(Canvas canvas, Color fill, Color border) {
    final upper = _upperHeatpipePath();
    final lower = _lowerHeatpipePath();
    for (final pipe in [upper, lower]) {
      canvas.drawPath(
        pipe,
        Paint()
          ..color = border
          ..style = PaintingStyle.stroke
          ..strokeWidth = 9.5
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
      canvas.drawPath(
        pipe,
        Paint()
          ..color = fill
          ..style = PaintingStyle.stroke
          ..strokeWidth = 7.3
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }
  }

  void _drawMachinedHeatpipes(Canvas canvas, Color border) {
    final pipeBounds = const Rect.fromLTWH(24, 18, 292, 68);
    final copperGraphite = LinearGradient(
      begin: Alignment.centerLeft,
      end: Alignment.centerRight,
      colors: isDark
          ? const [
              Color(0xFF4A4B50),
              Color(0xFF393A3F),
              Color(0xFF6B5344),
              Color(0xFF83634F),
              Color(0xFF564B46),
            ]
          : const [
              Color(0xFF8E9095),
              Color(0xFF77797E),
              Color(0xFFA07C66),
              Color(0xFFB58C73),
              Color(0xFF93847B),
            ],
    ).createShader(pipeBounds);

    final highlight = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        Colors.white.withValues(alpha: isDark ? 0.22 : 0.45),
        Colors.transparent,
      ],
    ).createShader(pipeBounds);

    for (final pipe in [_upperHeatpipePath(), _lowerHeatpipePath()]) {
      canvas.drawPath(
        pipe,
        Paint()
          ..color = border
          ..style = PaintingStyle.stroke
          ..strokeWidth = 10.0
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
      canvas.drawPath(
        pipe,
        Paint()
          ..shader = copperGraphite
          ..style = PaintingStyle.stroke
          ..strokeWidth = 7.8
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
      canvas.drawPath(
        pipe,
        Paint()
          ..shader = highlight
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.4
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }
  }

  Path _upperHeatpipePath() {
    return Path()
      ..moveTo(26, 22)
      ..lineTo(106, 22)
      ..cubicTo(126, 22, 130, 56, 150, 56)
      ..lineTo(190, 56)
      ..cubicTo(210, 56, 214, 22, 234, 22)
      ..lineTo(314, 22);
  }

  Path _lowerHeatpipePath() {
    return Path()
      ..moveTo(26, 33)
      ..lineTo(100, 33)
      ..cubicTo(122, 33, 126, 68, 148, 68)
      ..lineTo(192, 68)
      ..cubicTo(214, 68, 218, 33, 240, 33)
      ..lineTo(314, 33);
  }

  @override
  bool shouldRepaint(_CoolingAssemblyPainter oldDelegate) =>
      oldDelegate.visualStyle != visualStyle ||
      oldDelegate.selectedChannel != selectedChannel ||
      oldDelegate.accent != accent ||
      oldDelegate.scheme != scheme ||
      oldDelegate.isDark != isDark ||
      oldDelegate.cpuFraction != cpuFraction ||
      oldDelegate.gpuFraction != gpuFraction;
}

/// Rotating impeller blade painter driven by [angleListenable].
///
/// Exposed publicly so widget tests can inspect the current [angle] without
/// relying on pixel comparisons.
class FanRotorPainter extends CustomPainter {
  FanRotorPainter({
    required this.angleListenable,
    required this.visualStyle,
    required this.selected,
    required this.speedFraction,
    this.mirrored = false,
    required this.scheme,
    required this.isDark,
  }) : super(repaint: angleListenable);

  final ValueNotifier<double> angleListenable;
  final FanVisualStyle visualStyle;
  final bool selected;
  final double speedFraction;
  final bool mirrored;
  final ColorScheme scheme;
  final bool isDark;

  double get angle => angleListenable.value;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2;
    final direction = mirrored ? -1.0 : 1.0;

    canvas.save();
    canvas.translate(center.dx, center.dy);

    final innerR = radius * 0.34;
    final outerR = radius * 0.92;
    final clampedSpeed = speedFraction.clamp(0.0, 1.0);

    // Subtle concentric airflow sweep ring at high speeds.
    if (clampedSpeed > 0.55) {
      final blurAlpha = ((clampedSpeed - 0.55) / 0.45 * 0.15).clamp(0.0, 0.15);
      canvas.drawCircle(
        Offset.zero,
        radius * 0.68,
        Paint()
          ..color = scheme.onSurface.withValues(alpha: blurAlpha)
          ..style = PaintingStyle.stroke
          ..strokeWidth = radius * 0.42,
      );
    }

    canvas.rotate(angleListenable.value * direction);

    const bladeCount = 19;
    final bladeFillColor = visualStyle == FanVisualStyle.flat
        ? scheme.onSurface.withValues(
            alpha: selected ? (isDark ? 0.32 : 0.25) : (isDark ? 0.23 : 0.18),
          )
        : isDark
        ? const Color(0xFF47494F)
        : const Color(0xFF9C9DA3);

    final bladeFill = Paint()..color = bladeFillColor;
    final leadingEdgePaint = Paint()
      ..color = visualStyle == FanVisualStyle.flat
          ? scheme.onSurface.withValues(
              alpha: selected ? (isDark ? 0.42 : 0.34) : (isDark ? 0.30 : 0.24),
            )
          : isDark
          ? Colors.white.withValues(alpha: 0.16)
          : Colors.white.withValues(alpha: 0.45)
      ..style = PaintingStyle.stroke
      ..strokeWidth = (radius * 0.025).clamp(0.6, 1.1)
      ..strokeCap = StrokeCap.round;

    for (var i = 0; i < bladeCount; i++) {
      final theta = i * (2 * math.pi / bladeCount);
      final rootLead = Offset(
        math.cos(theta - 0.04 * direction) * innerR,
        math.sin(theta - 0.04 * direction) * innerR,
      );
      final rootTrail = Offset(
        math.cos(theta + 0.08 * direction) * innerR,
        math.sin(theta + 0.08 * direction) * innerR,
      );
      final midLead = Offset(
        math.cos(theta + 0.12 * direction) * (radius * 0.64),
        math.sin(theta + 0.12 * direction) * (radius * 0.64),
      );
      final midTrail = Offset(
        math.cos(theta + 0.25 * direction) * (radius * 0.64),
        math.sin(theta + 0.25 * direction) * (radius * 0.64),
      );
      final tip = Offset(
        math.cos(theta + 0.38 * direction) * outerR,
        math.sin(theta + 0.38 * direction) * outerR,
      );

      final blade = Path()
        ..moveTo(rootLead.dx, rootLead.dy)
        ..quadraticBezierTo(midLead.dx, midLead.dy, tip.dx, tip.dy)
        ..quadraticBezierTo(
          midTrail.dx,
          midTrail.dy,
          rootTrail.dx,
          rootTrail.dy,
        )
        ..close();
      canvas.drawPath(blade, bladeFill);

      final leadingEdge = Path()
        ..moveTo(rootLead.dx, rootLead.dy)
        ..quadraticBezierTo(midLead.dx, midLead.dy, tip.dx, tip.dy);
      canvas.drawPath(leadingEdge, leadingEdgePaint);
    }

    // Outer impeller shroud ring linking blade tips.
    canvas.drawCircle(
      Offset.zero,
      outerR,
      Paint()
        ..color = visualStyle == FanVisualStyle.flat
            ? scheme.onSurface.withValues(alpha: isDark ? 0.22 : 0.18)
            : isDark
            ? Colors.white.withValues(alpha: 0.12)
            : Colors.black.withValues(alpha: 0.18)
        ..style = PaintingStyle.stroke
        ..strokeWidth = (radius * 0.032).clamp(0.8, 1.4),
    );

    // Center motor hub with 3 subtle index ticks so slow drift reads clearly.
    final hubRadius = radius * 0.34;
    if (visualStyle == FanVisualStyle.flat) {
      canvas.drawCircle(
        Offset.zero,
        hubRadius,
        Paint()
          ..color = Color.alphaBlend(
            scheme.onSurface.withValues(alpha: isDark ? 0.12 : 0.08),
            scheme.surface,
          ),
      );
      canvas.drawCircle(
        Offset.zero,
        hubRadius,
        Paint()
          ..color = scheme.onSurface.withValues(alpha: isDark ? 0.26 : 0.22)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.0,
      );
      _drawHubTicks(
        canvas,
        hubRadius,
        scheme.onSurface.withValues(alpha: isDark ? 0.28 : 0.24),
      );
      canvas.drawCircle(
        Offset.zero,
        hubRadius * 0.30,
        Paint()
          ..color = scheme.onSurface.withValues(alpha: isDark ? 0.24 : 0.18),
      );
    } else {
      final hubRect = Rect.fromCircle(center: Offset.zero, radius: hubRadius);
      canvas.drawCircle(
        Offset.zero,
        hubRadius,
        Paint()
          ..shader = RadialGradient(
            center: const Alignment(-0.25, -0.25),
            colors: isDark
                ? const [Color(0xFF56585D), Color(0xFF27282B)]
                : const [Color(0xFFE4E2DE), Color(0xFFA09E99)],
          ).createShader(hubRect),
      );
      canvas.drawCircle(
        Offset.zero,
        hubRadius,
        Paint()
          ..color = Colors.black.withValues(alpha: isDark ? 0.45 : 0.22)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.0,
      );
      _drawHubTicks(
        canvas,
        hubRadius,
        isDark
            ? Colors.white.withValues(alpha: 0.22)
            : Colors.black.withValues(alpha: 0.24),
      );
      canvas.drawCircle(
        Offset.zero,
        hubRadius * 0.28,
        Paint()
          ..color = isDark
              ? Colors.white.withValues(alpha: 0.16)
              : Colors.black.withValues(alpha: 0.18),
      );
    }

    canvas.restore();
  }

  void _drawHubTicks(Canvas canvas, double hubRadius, Color color) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = (hubRadius * 0.10).clamp(0.8, 1.3)
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 3; i++) {
      final theta = i * (2 * math.pi / 3);
      canvas.drawLine(
        Offset(
          math.cos(theta) * hubRadius * 0.48,
          math.sin(theta) * hubRadius * 0.48,
        ),
        Offset(
          math.cos(theta) * hubRadius * 0.78,
          math.sin(theta) * hubRadius * 0.78,
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(FanRotorPainter oldDelegate) =>
      oldDelegate.angleListenable != angleListenable ||
      oldDelegate.visualStyle != visualStyle ||
      oldDelegate.selected != selected ||
      oldDelegate.speedFraction != speedFraction ||
      oldDelegate.mirrored != mirrored ||
      oldDelegate.scheme != scheme ||
      oldDelegate.isDark != isDark;
}
