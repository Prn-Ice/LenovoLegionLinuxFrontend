import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yaru/yaru.dart';

import '../../../core/widgets/metric_text.dart';
import '../../../core/widgets/surface_card.dart';
import '../../power/models/power_mode.dart';
import '../models/fan_curve.dart';

class FanCurveEditor extends StatefulWidget {
  const FanCurveEditor({
    super.key,
    required this.curve,
    required this.channel,
    required this.currentTemperature,
    required this.currentRpm,
    required this.accent,
    required this.enabled,
    required this.dirty,
    required this.isApplying,
    required this.onPointChanged,
    required this.onSave,
    this.platformProfile,
    this.headerTrailing,
  });

  final FanCurve curve;
  final FanChannel channel;
  final double? currentTemperature;
  final int? currentRpm;
  final Color accent;
  final bool enabled;
  final bool dirty;
  final bool isApplying;
  final void Function(int index, FanCurvePoint point) onPointChanged;
  final VoidCallback? onSave;
  final String? platformProfile;
  final Widget? headerTrailing;

  @override
  State<FanCurveEditor> createState() => _FanCurveEditorState();
}

class FanCurveUnavailablePanel extends StatelessWidget {
  const FanCurveUnavailablePanel({
    super.key,
    required this.channel,
    required this.currentTemperature,
    required this.currentRpm,
    required this.accent,
    this.showSensorSummary = true,
    this.headerTrailing,
  });

  final FanChannel channel;
  final double? currentTemperature;
  final int? currentRpm;
  final Color accent;
  final bool showSensorSummary;
  final Widget? headerTrailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final sensorMessage = showSensorSummary
        ? switch ((currentRpm != null, currentTemperature != null)) {
            (true, true) =>
              'Current fan speed and temperature are shown below.',
            (true, false) =>
              'Current fan speed is shown below. Temperature is unavailable.',
            (false, true) =>
              'Current temperature is shown below. Fan speed is unavailable.',
            (false, false) => 'Fan speed and temperature are also unavailable.',
          }
        : 'Live fan speeds and temperatures appear above.';
    final metrics = [
      _FanSummaryCard(
        title: 'Current ${channel == FanChannel.cpu ? 'CPU' : 'GPU'} fan speed',
        value: currentRpm == null ? '—' : '$currentRpm',
        unit: currentRpm == null ? null : 'RPM',
        subtitle: currentRpm == null ? 'Fan speed unavailable' : null,
      ),
      _FanSummaryCard(
        title: '${channel == FanChannel.cpu ? 'CPU' : 'GPU'} temperature',
        value: currentTemperature == null
            ? '—'
            : '${currentTemperature!.round()}°C',
        subtitle: currentTemperature == null ? 'Temperature unavailable' : null,
        accent: accent,
      ),
    ];

    return Theme(
      data: theme.copyWith(colorScheme: scheme.copyWith(primary: accent)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SurfaceCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(9),
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        YaruIcons.information,
                        color: accent,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Fan curve editing unavailable',
                            style: theme.textTheme.titleSmall,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'A readable fan table is unavailable. $sensorMessage',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: scheme.onSurface.withValues(alpha: 0.7),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (headerTrailing != null) ...[
                  const SizedBox(height: 12),
                  headerTrailing!,
                ],
              ],
            ),
          ),
          if (showSensorSummary) ...[
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, constraints) {
                if (constraints.maxWidth < 720) {
                  return Column(
                    children: [
                      for (var i = 0; i < metrics.length; i++) ...[
                        metrics[i],
                        if (i != metrics.length - 1) const SizedBox(height: 10),
                      ],
                    ],
                  );
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var i = 0; i < metrics.length; i++) ...[
                      Expanded(child: metrics[i]),
                      if (i != metrics.length - 1) const SizedBox(width: 12),
                    ],
                  ],
                );
              },
            ),
          ],
        ],
      ),
    );
  }
}

class _FanCurveEditorState extends State<FanCurveEditor> {
  int _selectedIndex = 0;
  late int _maxTemperature = _curveMaxTemperature(widget.curve);

  static int _curveMaxTemperature(FanCurve curve) =>
      curve.points.any(
        (point) =>
            (point.cpuUpperTemp ?? 0) > 100 || (point.gpuUpperTemp ?? 0) > 100,
      )
      ? FanCurve.maxTemperatureC
      : 100;

  bool get _canEdit => widget.enabled && !widget.isApplying;

  void _selectPoint(int index) {
    if (_selectedIndex == index) return;
    setState(() => _selectedIndex = index);
  }

  void _changePoint(int index, FanCurvePoint point) {
    if (point == widget.curve.points[index]) return;
    widget.onPointChanged(index, point);
  }

  void _selectSharedLevel(FanCurve curve, int index, int level) {
    if (_canEdit && curve == widget.curve) {
      _changePoint(index, curve.pointAtLevel(index, level));
    }
  }

  @override
  void didUpdateWidget(covariant FanCurveEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_selectedIndex >= widget.curve.points.length) {
      _selectedIndex = widget.curve.points.isEmpty
          ? 0
          : widget.curve.points.length - 1;
    }
    final curveMax = _curveMaxTemperature(widget.curve);
    if (curveMax > _maxTemperature ||
        (!widget.dirty && curveMax < _maxTemperature)) {
      _maxTemperature = curveMax;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final accentScheme = scheme.copyWith(primary: widget.accent);
    final sharedCurve = widget.curve.schema == FanCurveSchema.speedOnly;

    return Theme(
      data: theme.copyWith(colorScheme: accentScheme),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SurfaceCard(
            padding: const EdgeInsets.all(18),
            child: sharedCurve
                ? _FanStepChart(
                    curve: widget.curve,
                    channel: widget.channel,
                    currentRpm: widget.currentRpm,
                    accent: widget.accent,
                    platformProfile: widget.platformProfile,
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _FullCurveHeader(
                        channel: widget.channel,
                        trailing: widget.headerTrailing,
                      ),
                      const SizedBox(height: 12),
                      if (widget.curve.points.isEmpty)
                        const SizedBox(
                          height: 300,
                          child: Center(
                            child: Text(
                              'This fan curve has no editable points.',
                            ),
                          ),
                        )
                      else
                        _FanCurveChart(
                          key: ValueKey(widget.channel),
                          curve: widget.curve,
                          channel: widget.channel,
                          selectedIndex: _selectedIndex,
                          currentTemperature: widget.currentTemperature,
                          maxTemperature: _maxTemperature,
                          accent: widget.accent,
                          enabled: _canEdit,
                          onSelected: _selectPoint,
                          onPointChanged: _changePoint,
                        ),
                    ],
                  ),
          ),
          if (!sharedCurve) ...[
            const SizedBox(height: 12),
            if (widget.curve.points.isNotEmpty)
              _FanCurveSummary(
                point: widget.curve.points[_selectedIndex],
                selectedIndex: _selectedIndex,
                pointCount: widget.curve.points.length,
                channel: widget.channel,
                accent: widget.accent,
              ),
          ],
          if (!sharedCurve && widget.curve.points.isNotEmpty) ...[
            const SizedBox(height: 12),
            SurfaceCard(
              padding: EdgeInsets.zero,
              child: YaruExpandable(
                key: const ValueKey('fan-precise-controls'),
                isExpanded: false,
                expandButtonPosition: YaruExpandableButtonPosition.end,
                header: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  child: Text('Precise point controls'),
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  child: _FanPointControls(
                    curve: widget.curve,
                    channel: widget.channel,
                    selectedIndex: _selectedIndex,
                    maxTemperature: _maxTemperature,
                    enabled: _canEdit,
                    onSelected: _selectPoint,
                    onPointChanged: _changePoint,
                  ),
                ),
              ),
            ),
          ],
          if (sharedCurve && widget.curve.canEdit) ...[
            const SizedBox(height: 12),
            SurfaceCard(
              padding: const EdgeInsets.all(16),
              child: _SharedLevelControls(
                curve: widget.curve,
                channel: widget.channel,
                selectedIndex: _selectedIndex,
                enabled: _canEdit,
                onPointSelected: _selectPoint,
                onLevelSelected: (level) =>
                    _selectSharedLevel(widget.curve, _selectedIndex, level),
              ),
            ),
          ],
          if ((!sharedCurve && widget.curve.points.isNotEmpty) ||
              (sharedCurve && widget.curve.canEdit)) ...[
            const SizedBox(height: 12),
            SurfaceCard(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: _SaveRow(
                dirty: widget.dirty,
                isApplying: widget.isApplying,
                accent: widget.accent,
                onSave:
                    widget.enabled &&
                        widget.curve.canEdit &&
                        widget.dirty &&
                        !widget.isApplying
                    ? widget.onSave
                    : null,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SharedLevelControls extends StatelessWidget {
  const _SharedLevelControls({
    required this.curve,
    required this.channel,
    required this.selectedIndex,
    required this.enabled,
    required this.onPointSelected,
    required this.onLevelSelected,
  });

  final FanCurve curve;
  final FanChannel channel;
  final int selectedIndex;
  final bool enabled;
  final ValueChanged<int> onPointSelected;
  final ValueChanged<int> onLevelSelected;

  String _levelLabel(int level) {
    final rpm = curve.rpmAtLevel(level, channel);
    return rpm == null ? 'Level $level' : 'Level $level · $rpm RPM';
  }

  @override
  Widget build(BuildContext context) {
    final selectedLevel = curve.points[selectedIndex].fan1Level!;
    return Wrap(
      spacing: 12,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        YaruPopupMenuButton<int>(
          key: const ValueKey('fan-level-point'),
          initialValue: selectedIndex,
          enabled: enabled,
          tooltip: 'Choose a fan point',
          itemBuilder: (_) => [
            for (var point = 0; point < curve.points.length; point++)
              YaruCheckedPopupMenuItem(
                value: point,
                checked: point == selectedIndex,
                child: Text('Point ${point + 1}'),
              ),
          ],
          onSelected: onPointSelected,
          child: Text('Point ${selectedIndex + 1}'),
        ),
        YaruPopupMenuButton<int>(
          key: const ValueKey('fan-level-value'),
          initialValue: selectedLevel,
          enabled: enabled,
          tooltip: 'Choose a shared fan speed level',
          itemBuilder: (_) => [
            for (final level in curve.levelChoices(selectedIndex))
              PopupMenuItem(value: level, child: Text(_levelLabel(level))),
          ],
          onSelected: onLevelSelected,
          child: Text('Level $selectedLevel'),
        ),
      ],
    );
  }
}

class _FanStepChart extends StatelessWidget {
  const _FanStepChart({
    required this.curve,
    required this.channel,
    required this.currentRpm,
    required this.accent,
    this.platformProfile,
  });

  static const _compatibleModelsUrl =
      'https://github.com/johnfanv2/LenovoLegionLinux/blob/main/docs/compatible-models.md';

  final FanCurve curve;
  final FanChannel channel;
  final int? currentRpm;
  final Color accent;
  final String? platformProfile;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final steps = [
      for (final point in curve.points)
        channel == FanChannel.cpu ? point.fan1Rpm : point.fan2Rpm,
    ];
    final highestRpm = steps.whereType<int>().fold<int>(
      0,
      (a, b) => a > b ? a : b,
    );
    final axisStep = highestRpm >= 2000 ? 1000.0 : 500.0;
    final chartMaxY = ((highestRpm * 1.15) / axisStep).ceil() * axisStep;
    final inactiveCustom = curve.isInactiveCustomTable(
      platformProfile: platformProfile,
    );
    final activeModeLabel = _nonCustomModeLabel(platformProfile);
    final estimatedIndex = inactiveCustom
        ? null
        : nearestStepIndex(curve, channel, currentRpm);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Text(
                inactiveCustom
                    ? 'Saved Custom fan speed steps'
                    : 'Fan speed steps',
                style: theme.textTheme.titleSmall,
              ),
            ),
            const SizedBox(width: 12),
            _ChannelPill(channel: channel),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          switch (curve.writeStatus) {
            FanCurveWriteStatus.supported =>
              curve.canEdit ? 'Each point sets one speed level for both fans.' : 'Editing requires a complete RPM table with distinct speed levels.',
            FanCurveWriteStatus.requiresAc =>
              inactiveCustom && activeModeLabel != null
                  ? '$activeModeLabel mode controls the fans now. Connect AC power and select Custom mode on the Power page to use or edit these saved levels.'
                  : 'Connect AC power to edit the fan levels.',
            FanCurveWriteStatus.requiresCustom =>
              activeModeLabel != null
                  ? '$activeModeLabel mode controls the fans now. Select Custom mode on the Power page to use or edit these saved levels.'
                  : 'These saved levels apply only in Custom mode. Select Custom mode on the Power page to use or edit them.',
            FanCurveWriteStatus.readOnly =>
              'The driver is running in read-only mode.',
            FanCurveWriteStatus.unvalidated =>
              'The driver requires fan-table write validation for this model.',
            _ =>
              'The installed driver hasn’t confirmed write support for this '
                  'table. See the LenovoLegionLinux compatible models list.',
          },
          style: theme.textTheme.bodySmall?.copyWith(
            color: scheme.onSurface.withValues(alpha: 0.7),
          ),
        ),
        if (curve.writeStatus == FanCurveWriteStatus.unsupported ||
            curve.writeStatus == FanCurveWriteStatus.unreadable) ...[
          const SizedBox(height: 2),
          SelectableText(
            _compatibleModelsUrl,
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurface.withValues(alpha: 0.7),
            ),
          ),
        ],
        const SizedBox(height: 14),
        if (highestRpm == 0)
          Text(
            'Fan speed readings are unavailable for ${channel.label.toLowerCase()}.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          )
        else
          Semantics(
            label: _stepsDescription(steps, inactiveCustom: inactiveCustom),
            container: true,
            child: SizedBox(
              key: const ValueKey('fan-step-chart'),
              height: 190,
              child: BarChart(
                BarChartData(
                  minY: 0,
                  maxY: chartMaxY,
                  alignment: BarChartAlignment.spaceAround,
                  barTouchData: BarTouchData(enabled: false),
                  titlesData: FlTitlesData(
                    topTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false),
                    ),
                    rightTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false),
                    ),
                    leftTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        interval: axisStep,
                        reservedSize: 42,
                        getTitlesWidget: (value, meta) => Text(
                          '${value.round()}',
                          style: monoMetaStyle(scheme),
                        ),
                      ),
                    ),
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 24,
                        getTitlesWidget: (value, meta) {
                          final index = value.toInt();
                          if (index < 0 || index >= steps.length) {
                            return const SizedBox.shrink();
                          }
                          final isCurrent = index == estimatedIndex;
                          return SideTitleWidget(
                            meta: meta,
                            child: Text(
                              '${index + 1}',
                              style: isCurrent
                                  ? monoMetaStyle(
                                      scheme,
                                      color: accent,
                                      fontWeight: FontWeight.w700,
                                    )
                                  : monoMetaStyle(scheme),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  gridData: FlGridData(
                    drawVerticalLine: false,
                    getDrawingHorizontalLine: (_) => FlLine(
                      color: scheme.onSurface.withValues(alpha: 0.08),
                      strokeWidth: 1,
                    ),
                  ),
                  borderData: FlBorderData(show: false),
                  barGroups: [
                    for (var index = 0; index < steps.length; index++)
                      BarChartGroupData(
                        x: index,
                        barRods: [
                          BarChartRodData(
                            toY: (steps[index] ?? 0).toDouble(),
                            width: 16,
                            color: index == estimatedIndex
                                ? accent
                                : scheme.onSurface.withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ],
                      ),
                  ],
                ),
                duration: Duration.zero,
              ),
            ),
          ),
      ],
    );
  }

  static String? _nonCustomModeLabel(String? platformProfile) {
    if (platformProfile == null) return null;
    final mode = PowerMode.fromRaw(platformProfile);
    if (mode.value.isEmpty || mode.isCustom) return null;
    return mode.label;
  }

  String _stepsDescription(List<int?> steps, {required bool inactiveCustom}) {
    final values = [
      for (var index = 0; index < steps.length; index++)
        'step ${index + 1}: ${steps[index] == null ? 'unknown' : '${steps[index]} RPM'}',
    ];
    final prefix = inactiveCustom
        ? '${channel.label} saved Custom fan speed steps (inactive).'
        : '${channel.label} fan speed steps.';
    return '$prefix ${values.join(', ')}.';
  }
}

class _FanCurveChart extends StatefulWidget {
  const _FanCurveChart({
    super.key,
    required this.curve,
    required this.channel,
    required this.selectedIndex,
    required this.currentTemperature,
    required this.maxTemperature,
    required this.accent,
    required this.enabled,
    required this.onSelected,
    required this.onPointChanged,
  });

  final FanCurve curve;
  final FanChannel channel;
  final int selectedIndex;
  final double? currentTemperature;
  final int maxTemperature;
  final Color accent;
  final bool enabled;
  final ValueChanged<int> onSelected;
  final void Function(int index, FanCurvePoint point) onPointChanged;

  @override
  State<_FanCurveChart> createState() => _FanCurveChartState();
}

class _FanCurveChartState extends State<_FanCurveChart> {
  int? _draggingIndex;
  Offset? _dragPosition;

  int get _maxRpm => widget.channel.maxRpm(widget.curve);

  void _selectNearest(Offset position, Size size) {
    var nearest = 0;
    var distance = double.infinity;
    for (var i = 0; i < widget.curve.points.length; i++) {
      final point = widget.curve.points[i];
      final pointPosition = Offset(
        widget.channel.temperature(point) / widget.maxTemperature * size.width,
        (1 - widget.channel.rpm(point) / _maxRpm) * size.height,
      );
      final candidate = (pointPosition - position).distanceSquared;
      if (candidate < distance) {
        nearest = i;
        distance = candidate;
      }
    }
    setState(() => _draggingIndex = nearest);
    widget.onSelected(nearest);
  }

  void _updateFromPosition(Offset position, Size size) {
    final index = _draggingIndex;
    if (!widget.enabled || index == null || size.isEmpty) return;
    final percent = ((1 - position.dy / size.height) * 100).clamp(0, 100);
    widget.onPointChanged(
      index,
      widget.channel.updatePoint(
        widget.curve,
        index,
        temperature: (position.dx / size.width * widget.maxTemperature).round(),
        rpm: (percent * _maxRpm / 100).round(),
        maxTemperature: widget.maxTemperature,
      ),
    );
    setState(() {
      _dragPosition = Offset(
        position.dx.clamp(0, size.width),
        position.dy.clamp(0, size.height),
      );
    });
  }

  void _endDrag() {
    setState(() {
      _draggingIndex = null;
      _dragPosition = null;
    });
  }

  @override
  void didUpdateWidget(covariant _FanCurveChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled ||
        (_draggingIndex != null &&
            _draggingIndex! >= widget.curve.points.length)) {
      _draggingIndex = null;
      _dragPosition = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final currentTemperature = widget.currentTemperature?.clamp(
      0,
      widget.maxTemperature,
    );
    final selectedPoint = widget.curve.points[widget.selectedIndex];
    final selectedPercent = widget.channel.rpm(selectedPoint) / _maxRpm * 100;

    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 620;
        final chartHeight = compact ? 274.0 : 326.0;
        const plotLeft = 42.0;
        const plotRight = 14.0;
        const plotTop = 30.0;
        const plotBottom = 42.0;

        return Semantics(
          label:
              '${widget.channel.label} curve. Drag points with the mouse or use the point controls below.',
          child: Container(
            height: chartHeight,
            decoration: BoxDecoration(
              color: scheme.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: scheme.onSurface.withValues(alpha: 0.08),
              ),
            ),
            child: Stack(
              children: [
                Positioned(
                  left: 10,
                  top: 8,
                  child: Text(
                    'Fan speed %',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: scheme.onSurface.withValues(alpha: 0.6),
                    ),
                  ),
                ),
                Positioned(
                  left: 4,
                  top: plotTop,
                  bottom: plotBottom,
                  width: 32,
                  child: const _YAxisLabels(),
                ),
                Positioned(
                  left: plotLeft,
                  right: plotRight,
                  top: plotTop,
                  bottom: plotBottom,
                  child: LayoutBuilder(
                    builder: (context, plotConstraints) {
                      final plotSize = plotConstraints.biggest;
                      return GestureDetector(
                        key: const ValueKey('fan-curve-chart-plot'),
                        behavior: HitTestBehavior.opaque,
                        onPanStart: widget.enabled
                            ? (details) {
                                _selectNearest(details.localPosition, plotSize);
                                _updateFromPosition(
                                  details.localPosition,
                                  plotSize,
                                );
                              }
                            : null,
                        onPanUpdate: widget.enabled
                            ? (details) => _updateFromPosition(
                                details.localPosition,
                                plotSize,
                              )
                            : null,
                        onPanEnd: widget.enabled ? (_) => _endDrag() : null,
                        onPanCancel: widget.enabled ? _endDrag : null,
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            Positioned.fill(
                              child: LineChart(
                                _chartData(
                                  scheme,
                                  currentTemperature?.toDouble(),
                                ),
                                duration: Duration.zero,
                              ),
                            ),
                            if (_dragPosition case final position?)
                              _DragTooltip(
                                position: position,
                                plotSize: plotSize,
                                temperature: widget.channel.temperature(
                                  selectedPoint,
                                ),
                                percent: selectedPercent.round(),
                              ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
                Positioned(
                  left: plotLeft,
                  right: plotRight,
                  bottom: 19,
                  child: _XAxisLabels(maxTemperature: widget.maxTemperature),
                ),
                Positioned(
                  right: plotRight,
                  bottom: 3,
                  child: Text(
                    'Temperature ->',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: scheme.onSurface.withValues(alpha: 0.6),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  LineChartData _chartData(ColorScheme scheme, double? currentTemperature) {
    return LineChartData(
      minX: 0,
      maxX: widget.maxTemperature.toDouble(),
      minY: 0,
      maxY: 100,
      clipData: const FlClipData.all(),
      backgroundColor: scheme.surface,
      titlesData: const FlTitlesData(show: false),
      borderData: FlBorderData(
        show: true,
        border: Border(
          left: BorderSide(color: scheme.onSurface.withValues(alpha: 0.18)),
          bottom: BorderSide(color: scheme.onSurface.withValues(alpha: 0.18)),
        ),
      ),
      gridData: FlGridData(
        show: true,
        horizontalInterval: 25,
        verticalInterval: widget.maxTemperature == 100 ? 20 : 25,
        getDrawingHorizontalLine: (_) => FlLine(
          color: scheme.onSurface.withValues(alpha: 0.08),
          strokeWidth: 1,
        ),
        getDrawingVerticalLine: (_) => FlLine(
          color: scheme.onSurface.withValues(alpha: 0.06),
          strokeWidth: 1,
        ),
      ),
      extraLinesData: currentTemperature == null
          ? const ExtraLinesData()
          : ExtraLinesData(
              verticalLines: [
                VerticalLine(
                  x: currentTemperature,
                  color: const Color(0xFFEC5F2A),
                  strokeWidth: 1.5,
                  dashArray: const [5, 4],
                  label: VerticalLineLabel(
                    show: true,
                    alignment: Alignment.topRight,
                    padding: const EdgeInsets.only(left: 5, bottom: 4),
                    style: const TextStyle(
                      color: Color(0xFFEC5F2A),
                      fontWeight: FontWeight.w700,
                      fontSize: 12,
                    ),
                    labelResolver: (_) => '${currentTemperature.round()}°C',
                  ),
                ),
              ],
            ),
      lineTouchData: const LineTouchData(enabled: false),
      lineBarsData: [
        LineChartBarData(
          spots: [
            for (final point in widget.curve.points)
              FlSpot(
                widget.channel.temperature(point).toDouble(),
                widget.channel.rpm(point) / _maxRpm * 100,
              ),
          ],
          color: widget.accent,
          barWidth: 3,
          isCurved: false,
          isStrokeCapRound: true,
          isStrokeJoinRound: true,
          belowBarData: BarAreaData(
            show: true,
            color: widget.accent.withValues(alpha: 0.11),
          ),
          dotData: FlDotData(
            show: true,
            getDotPainter: (_, _, _, index) {
              final active =
                  index == widget.selectedIndex || index == _draggingIndex;
              return FlDotCirclePainter(
                radius: active ? 6 : 4.5,
                color: active ? widget.accent : scheme.surface,
                strokeColor: active ? scheme.surface : widget.accent,
                strokeWidth: active ? 2.5 : 2,
              );
            },
          ),
        ),
      ],
    );
  }
}

class _FullCurveHeader extends StatelessWidget {
  const _FullCurveHeader({required this.channel, this.trailing});

  final FanChannel channel;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    if (trailing == null) {
      return Align(
        alignment: Alignment.centerRight,
        child: _ChannelPill(channel: channel),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final pill = _ChannelPill(channel: channel);
        if (constraints.maxWidth < 560) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [pill, const SizedBox(height: 10), trailing!],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            pill,
            const SizedBox(width: 16),
            Expanded(
              child: Align(alignment: Alignment.centerRight, child: trailing!),
            ),
          ],
        );
      },
    );
  }
}

class _ChannelPill extends StatelessWidget {
  const _ChannelPill({required this.channel});

  final FanChannel channel;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      key: const ValueKey('fan-editor-channel-pill'),
      decoration: BoxDecoration(
        color: scheme.onSurface.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: scheme.onSurface.withValues(alpha: 0.12)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Text(
          channel.label,
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: scheme.onSurface.withValues(alpha: 0.78)),
        ),
      ),
    );
  }
}

class _FanCurveSummary extends StatelessWidget {
  const _FanCurveSummary({
    required this.point,
    required this.selectedIndex,
    required this.pointCount,
    required this.channel,
    required this.accent,
  });

  final FanCurvePoint point;
  final int selectedIndex;
  final int pointCount;
  final FanChannel channel;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final hysteresis = channel.hysteresis(point);
    final cards = [
      _FanSummaryCard(
        title: 'Selected point',
        value: '${channel.temperature(point)}°C · ${channel.rpm(point)}',
        unit: 'RPM',
        subtitle: 'Point ${selectedIndex + 1} of $pointCount',
      ),
      _FanSummaryCard(
        title: 'Hysteresis',
        value: '$hysteresis°C',
        subtitle: 'Ramp ${point.accel}/${point.decel}',
        accent: accent,
      ),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 720) {
          return Column(
            children: [
              for (var i = 0; i < cards.length; i++) ...[
                cards[i],
                if (i != cards.length - 1) const SizedBox(height: 10),
              ],
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < cards.length; i++) ...[
              Expanded(child: cards[i]),
              if (i != cards.length - 1) const SizedBox(width: 12),
            ],
          ],
        );
      },
    );
  }
}

class _FanPointControls extends StatelessWidget {
  const _FanPointControls({
    required this.curve,
    required this.channel,
    required this.selectedIndex,
    required this.maxTemperature,
    required this.enabled,
    required this.onSelected,
    required this.onPointChanged,
  });

  final FanCurve curve;
  final FanChannel channel;
  final int selectedIndex;
  final int maxTemperature;
  final bool enabled;
  final ValueChanged<int> onSelected;
  final void Function(int index, FanCurvePoint point) onPointChanged;

  @override
  Widget build(BuildContext context) {
    final point = curve.points[selectedIndex];
    final temperature = channel.temperature(point);
    final rpm = channel.rpm(point);
    final maxRpm = channel.maxRpm(curve);
    final percent = rpm / maxRpm * 100;
    final hysteresis = channel.hysteresis(point);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              'Selected point',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            Wrap(
              key: const ValueKey('fan-point-selector'),
              spacing: 6,
              runSpacing: 6,
              children: [
                for (var i = 0; i < curve.points.length; i++)
                  ChoiceChip(
                    label: Text('${i + 1}'),
                    selected: selectedIndex == i,
                    onSelected: enabled ? (_) => onSelected(i) : null,
                  ),
              ],
            ),
            Text(
              'Hysteresis $hysteresis°C  ·  Ramp ${point.accel}/${point.decel}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
        const SizedBox(height: 10),
        LayoutBuilder(
          builder: (context, constraints) {
            final controls = [
              _CurveValueControl(
                controlKey: const ValueKey('fan-temperature-slider'),
                label: 'Temperature',
                valueLabel: '$temperature°C',
                value: temperature.toDouble(),
                maxValue: maxTemperature.toDouble(),
                divisions: maxTemperature,
                enabled: enabled,
                onChanged: (value) => onPointChanged(
                  selectedIndex,
                  channel.updatePoint(
                    curve,
                    selectedIndex,
                    temperature: value.round(),
                    maxTemperature: maxTemperature,
                  ),
                ),
              ),
              _CurveValueControl(
                controlKey: const ValueKey('fan-speed-slider'),
                label: 'Fan speed',
                valueLabel: '${percent.round()}%  ·  $rpm RPM',
                value: percent,
                enabled: enabled,
                onChanged: (value) => onPointChanged(
                  selectedIndex,
                  channel.updatePoint(
                    curve,
                    selectedIndex,
                    rpm: (value * maxRpm / 100).round(),
                  ),
                ),
              ),
            ];
            if (constraints.maxWidth < 620) {
              return Column(
                children: [
                  controls.first,
                  const SizedBox(height: 8),
                  controls.last,
                ],
              );
            }
            return Row(
              children: [
                Expanded(child: controls.first),
                const SizedBox(width: 20),
                Expanded(child: controls.last),
              ],
            );
          },
        ),
      ],
    );
  }
}

/// Maps full-table fields and bounds for both chart and slider edits.
extension _FanChannelEditing on FanChannel {
  int maxRpm(FanCurve curve) =>
      (this == FanChannel.cpu ? curve.fan1MaxRpm : curve.fan2MaxRpm)!;

  int temperature(FanCurvePoint point) =>
      (this == FanChannel.cpu ? point.cpuUpperTemp : point.gpuUpperTemp)!;

  int rpm(FanCurvePoint point) =>
      (this == FanChannel.cpu ? point.fan1Rpm : point.fan2Rpm)!;

  int lowerTemperature(FanCurvePoint point) =>
      (this == FanChannel.cpu ? point.cpuLowerTemp : point.gpuLowerTemp)!;

  int hysteresis(FanCurvePoint point) =>
      (temperature(point) - lowerTemperature(point))
          .clamp(0, FanCurve.maxTemperatureC);

  FanCurvePoint updatePoint(
    FanCurve curve,
    int index, {
    int? temperature,
    int? rpm,
    int maxTemperature = 100,
  }) {
    final point = curve.points[index];
    final boundedTemperature = temperature == null
        ? this.temperature(point)
        : _boundedTemperature(curve, index, temperature, maxTemperature);
    final boundedRpm = rpm == null
        ? this.rpm(point)
        : _boundedRpm(curve, index, rpm);
    return this == FanChannel.cpu
        ? point.copyWith(cpuUpperTemp: boundedTemperature, fan1Rpm: boundedRpm)
        : point.copyWith(gpuUpperTemp: boundedTemperature, fan2Rpm: boundedRpm);
  }

  int _boundedTemperature(
    FanCurve curve,
    int index,
    int value,
    int maxTemperature,
  ) {
    final points = curve.points;
    var minimum = lowerTemperature(points[index]).clamp(0, maxTemperature);
    if (index > 0) {
      final previous = temperature(points[index - 1]).clamp(0, maxTemperature);
      if (previous > minimum) minimum = previous;
    }
    var maximum = maxTemperature;
    if (index < points.length - 1) {
      maximum = temperature(points[index + 1]).clamp(0, maxTemperature);
    }
    if (minimum > maximum) return temperature(points[index]);
    return value.clamp(minimum, maximum);
  }

  int _boundedRpm(FanCurve curve, int index, int value) {
    final points = curve.points;
    final maximumRpm = maxRpm(curve);
    final minimum = index == 0
        ? 0
        : rpm(points[index - 1]).clamp(0, maximumRpm);
    final maximum = index == points.length - 1
        ? maximumRpm
        : rpm(points[index + 1]).clamp(0, maximumRpm);
    if (minimum > maximum) return rpm(points[index]);
    return value.clamp(minimum, maximum);
  }
}

class _FanSummaryCard extends StatelessWidget {
  const _FanSummaryCard({
    required this.title,
    required this.value,
    this.subtitle,
    this.unit,
    this.accent,
  });

  final String title;
  final String value;
  final String? subtitle;
  final String? unit;
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SurfaceCard(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: Theme.of(context).textTheme.bodySmall),
                const SizedBox(height: 5),
                Wrap(
                  spacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.end,
                  children: [
                    Text(
                      value,
                      style: monoBarStyle(
                        accent ?? scheme.onSurface,
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (unit != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 2),
                        child: Text(unit!, style: monoMetaStyle(scheme)),
                      ),
                  ],
                ),
                if (subtitle case final text?) ...[
                  const SizedBox(height: 2),
                  Text(text, style: Theme.of(context).textTheme.bodySmall),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SaveRow extends StatelessWidget {
  const _SaveRow({
    required this.dirty,
    required this.isApplying,
    required this.accent,
    required this.onSave,
  });

  final bool dirty;
  final bool isApplying;
  final Color accent;
  final VoidCallback? onSave;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 12,
      runSpacing: 10,
      children: [
        Text(
          dirty
              ? 'Unsaved changes · review the curve before applying.'
              : 'No unsaved curve changes.',
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: dirty ? accent : null),
        ),
        FilledButton.icon(
          key: const ValueKey('fan-curve-save'),
          onPressed: onSave,
          icon: isApplying
              ? const SizedBox.square(
                  dimension: 16,
                  child: YaruCircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.save_outlined),
          label: const Text('Apply to hardware'),
        ),
      ],
    );
  }
}

class _CurveValueControl extends StatelessWidget {
  const _CurveValueControl({
    required this.controlKey,
    required this.label,
    required this.valueLabel,
    required this.value,
    this.maxValue = 100,
    this.divisions = 100,
    required this.enabled,
    required this.onChanged,
  });

  final Key controlKey;
  final String label;
  final String valueLabel;
  final double value;
  final double maxValue;
  final int divisions;
  final bool enabled;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: Theme.of(context).textTheme.labelMedium,
              ),
            ),
            Text(valueLabel, style: monoBarStyle(scheme.onSurface)),
          ],
        ),
        Slider(
          key: controlKey,
          value: value.clamp(0, maxValue),
          min: 0,
          max: maxValue,
          divisions: divisions,
          label: valueLabel,
          onChanged: enabled ? onChanged : null,
        ),
      ],
    );
  }
}

class _YAxisLabels extends StatelessWidget {
  const _YAxisLabels();

  @override
  Widget build(BuildContext context) {
    final style = monoMetaStyle(Theme.of(context).colorScheme);
    return Column(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        for (final value in const [100, 75, 50, 25, 0])
          Text('$value', style: style),
      ],
    );
  }
}

class _XAxisLabels extends StatelessWidget {
  const _XAxisLabels({required this.maxTemperature});

  final int maxTemperature;

  @override
  Widget build(BuildContext context) {
    final style = monoMetaStyle(Theme.of(context).colorScheme);
    return LayoutBuilder(
      builder: (context, constraints) {
        final values = maxTemperature > 100
            ? (constraints.maxWidth < 220
                  ? const [0, 64, 127]
                  : const [0, 25, 50, 75, 100, 127])
            : (constraints.maxWidth < 220
                  ? const [0, 50, 100]
                  : const [0, 20, 40, 60, 80, 100]);
        return Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [for (final value in values) Text('$value°', style: style)],
        );
      },
    );
  }
}

class _DragTooltip extends StatelessWidget {
  const _DragTooltip({
    required this.position,
    required this.plotSize,
    required this.temperature,
    required this.percent,
  });

  final Offset position;
  final Size plotSize;
  final int temperature;
  final int percent;

  @override
  Widget build(BuildContext context) {
    const width = 96.0;
    const height = 34.0;
    final left = (position.dx - width / 2)
        .clamp(0.0, plotSize.width - width)
        .toDouble();
    final top = (position.dy - height - 10)
        .clamp(0.0, plotSize.height - height)
        .toDouble();
    return Positioned(
      left: left,
      top: top,
      width: width,
      height: height,
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.inverseSurface,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Center(
            child: Text(
              '$temperature°  ·  $percent%',
              style: monoBarStyle(
                Theme.of(context).colorScheme.onInverseSurface,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
