import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yaru/yaru.dart';

import '../../../core/services/cpu_activity_service.dart';
import '../../../core/widgets/metric_text.dart';
import '../../../core/widgets/surface_card.dart';

class CpuActivityCard extends StatelessWidget {
  const CpuActivityCard({super.key, required this.activity});

  final AsyncValue<CpuActivity> activity;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final sample = activity.value;
    final busy = sample?.busyPercent;
    final accent = busy != null && busy >= 90 ? scheme.error : scheme.primary;
    final border = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(13),
    );
    return SurfaceCard(
      padding: EdgeInsets.zero,
      child: ExpansionTile(
        key: const PageStorageKey('power-cpu-activity'),
        shape: border,
        collapsedShape: border,
        tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        leading: ExcludeSemantics(
          child: SizedBox.square(
            dimension: 38,
            child: Stack(
              alignment: Alignment.center,
              children: [
                SizedBox.expand(
                  child: CircularProgressIndicator(
                    value: (busy ?? 0) / 100,
                    color: accent,
                    backgroundColor: scheme.outlineVariant,
                    strokeWidth: 3,
                    strokeCap: StrokeCap.round,
                  ),
                ),
                Icon(YaruIcons.chip, size: 19, color: scheme.onSurface),
              ],
            ),
          ),
        ),
        title: Wrap(
          spacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('CPU activity', style: theme.textTheme.titleMedium),
            if (busy != null)
              Text(
                '${busy.round()}%',
                style: monoStatValueStyle.copyWith(fontSize: 19, color: accent),
              ),
          ],
        ),
        subtitle: Text(
          sample == null
              ? activity.hasError
                    ? 'CPU readings unavailable. Retrying…'
                    : 'Measuring CPU use…'
              : _summary(sample),
          style: theme.textTheme.bodySmall?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
        children: [
          if (sample != null) ...[
            const Divider(height: 20),
            _Rankings(sample: sample),
            if (sample.interruptPercent >= 1) ...[
              const Divider(height: 20),
              Text(
                'Handling interrupts used ${_percent(sample.interruptPercent)} of total CPU.',
              ),
              if (sample.busiestInterrupt case final irq?)
                Text(
                  'Most frequent interrupt · IRQ ${irq.irq}${irq.handlers == null ? '' : ' (${irq.handlers})'} · ${irq.count} events',
                  style: theme.textTheme.bodySmall,
                ),
            ],
          ],
        ],
      ),
    );
  }

  String _summary(CpuActivity sample) {
    final group = sample.workloads.firstOrNull;
    final process = sample.processes.firstOrNull;
    if (sample.interruptPercent > (group?.percent ?? 0) &&
        sample.interruptPercent > (process?.percent ?? 0) &&
        sample.interruptPercent >= 1 &&
        sample.interruptPercent >= sample.busyPercent / 2) {
      return 'Handling interrupts used ${_percent(sample.interruptPercent)} of total CPU';
    }
    if (sample.busyPercent < 0.5) return 'CPU idle';
    if (group != null &&
        group.percent >= (process?.percent ?? 0) &&
        sample.workloads.fold(0.0, (sum, item) => sum + item.percent) >=
            sample.busyPercent / 2) {
      final worker = group.commands.lastOrNull;
      final name = _groupName(group.group);
      return '$name used ${_percent(group.percent)} of total CPU${worker == null || worker == name ? '' : ' · $worker'}';
    }
    if (process != null && process.percent >= sample.busyPercent / 2) {
      return '${process.name} used ${_percent(process.percent)} of total CPU';
    }
    if (process != null &&
        sample.processes.fold(0.0, (s, p) => s + p.percent) >=
            sample.busyPercent / 2) {
      return 'Busiest process · ${process.name} · ${_percent(process.percent)}';
    }
    return 'Most CPU time is outside the visible readings';
  }
}

class _Rankings extends StatelessWidget {
  const _Rankings({required this.sample});

  final CpuActivity sample;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final groups = sample.workloads;
    final processes = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Processes', style: theme.textTheme.titleSmall),
        for (final process in sample.processes)
          _UsageRow(
            name: process.name,
            percent: process.percent,
            detail: 'PID ${process.pid}',
          ),
        if (sample.processes.isEmpty)
          const Text('No CPU time measured for visible processes.'),
      ],
    );
    final workloads = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Apps and services', style: theme.textTheme.titleSmall),
        Text(
          'Includes workers that finished between readings.',
          style: theme.textTheme.bodySmall,
        ),
        for (final group in groups)
          Tooltip(
            message: group.group,
            child: _UsageRow(
              name: _groupName(group.group),
              percent: group.percent,
              detail: group.commands.join(' → '),
              highlight: group == groups.first,
              showBar: true,
            ),
          ),
      ],
    );
    final listed = groups.isEmpty
        ? sample.processes.fold(0.0, (sum, p) => sum + p.percent)
        : groups.fold(0.0, (sum, g) => sum + g.percent);
    final remaining = sample.busyPercent - listed;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            if (groups.isEmpty) return processes;
            if (constraints.maxWidth >= 640) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: workloads),
                  const SizedBox(width: 32),
                  Expanded(child: processes),
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [workloads, const Divider(height: 24), processes],
            );
          },
        ),
        if (remaining >= 1) ...[
          const SizedBox(height: 12),
          Text(
            groups.isEmpty
                ? '${_percent(remaining)} of total CPU was outside the listed processes. Short-lived or hidden processes can account for this time.'
                : '${_percent(remaining)} of total CPU was outside the listed apps and services.',
            style: theme.textTheme.bodySmall,
          ),
        ],
      ],
    );
  }
}

String _groupName(String path) {
  final parts = path.split('/');
  final parent = parts[parts.length - 2];
  final name = _unitName(parts.last);
  return parent.endsWith('.scope') ? '${_unitName(parent)} / $name' : name;
}

String _unitName(String unit) {
  final name = unit
      .replaceFirst(RegExp(r'\.(service|scope)$'), '')
      .replaceFirst(RegExp(r'^app-(?:org\.kde\.)?'), '')
      .replaceFirst(RegExp(r'(@[0-9a-f]{32}|@autostart|-\d+)$'), '')
      .replaceAll(r'\x2d', '-');
  return name.isEmpty ? unit : name;
}

String _percent(double value) =>
    value > 0 && value < 0.1 ? '<0.1%' : '${value.toStringAsFixed(1)}%';

class _UsageRow extends StatelessWidget {
  const _UsageRow({
    required this.name,
    required this.percent,
    required this.detail,
    this.highlight = false,
    this.showBar = false,
  });

  final String name;
  final double percent;
  final String detail;
  final bool highlight;
  final bool showBar;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  name,
                  style: highlight
                      ? theme.textTheme.titleMedium
                      : theme.textTheme.bodyMedium,
                ),
              ),
              const SizedBox(width: 8),
              Text(_percent(percent), style: monoStatValueStyle),
            ],
          ),
          if (showBar)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: LinearProgressIndicator(
                value: percent / 100,
                minHeight: 3,
                color: highlight
                    ? theme.colorScheme.primary
                    : theme.colorScheme.outline,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          if (detail.isNotEmpty)
            Text(
              detail,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
        ],
      ),
    );
  }
}
