import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/services/cpu_activity_service.dart';
import '../../../core/widgets/metric_format.dart';
import '../../../core/widgets/metric_text.dart';
import '../../../core/widgets/surface_card.dart';

class CpuActivityCard extends StatelessWidget {
  const CpuActivityCard({super.key, required this.activity});

  final AsyncValue<CpuActivity> activity;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SurfaceCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('CPU activity', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          ...activity.when(
            loading: () => [const Text('Measuring CPU use…')],
            error: (_, _) => [
              const Text(
                'CPU readings are unavailable. Retrying in a few seconds.',
              ),
            ],
            data: (sample) => [
              Text(
                'Total CPU use ${formatMetric(sample.busyPercent)}%',
                style: theme.textTheme.titleSmall,
              ),
              const SizedBox(height: 4),
              const Text(
                'Up to five processes, ranked by their share of CPU time across all cores.',
              ),
              if (sample.processes.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: Text(
                    'No visible process used measurable CPU time during this sample.',
                  ),
                ),
              for (final process in sample.processes)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(process.name),
                            Text(
                              'PID ${process.pid}',
                              style: theme.textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Text(
                        process.percent < 0.1
                            ? '<0.1%'
                            : '${formatMetric(process.percent, fractionDigits: 1)}%',
                        style: monoFactStyle(theme.colorScheme),
                      ),
                    ],
                  ),
                ),
              if (sample.busiestInterrupt case final interrupt?) ...[
                const Divider(height: 24),
                Text(
                  'Most frequent hardware interrupt',
                  style: theme.textTheme.titleSmall,
                ),
                Text(
                  [
                    if (interrupt.handlers != null) interrupt.handlers,
                    'IRQ ${interrupt.irq}',
                    '${interrupt.count} ${interrupt.count == 1 ? 'event' : 'events'}',
                  ].join(' · '),
                ),
                const SizedBox(height: 4),
                Text(
                  'The count shows how often the interrupt fired during this sample. A frequent interrupt can take little CPU time.',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
