import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:yaru/yaru.dart';

import '../models/app_failure.dart';
import 'metric_text.dart';

class AppPageBody extends StatelessWidget {
  const AppPageBody({
    super.key,
    this.title,
    this.subtitle,
    this.headerAction,
    this.errorMessage,
    this.onErrorDismissed,
    required this.children,
  });

  final String? title;
  final Widget? subtitle;

  /// Optional action shown at the top-right of the page header (e.g. refresh).
  final Widget? headerAction;

  /// Prefer [AppFailure]. Legacy text is displayed as an unclassified failure.
  final Object? errorMessage;
  final ValueChanged<AppFailure>? onErrorDismissed;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return AppErrorDialogListener(
      errorMessage: errorMessage,
      onErrorDismissed: onErrorDismissed,
      child: ListView(
        padding: const EdgeInsets.all(kYaruPagePadding),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1200),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (title != null) ...[
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                title!,
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              if (subtitle != null) ...[
                                const SizedBox(height: 4),
                                DefaultTextStyle(
                                  style: textTheme.bodySmall!,
                                  child: subtitle!,
                                ),
                              ],
                            ],
                          ),
                        ),
                        ?headerAction,
                      ],
                    ),
                    const SizedBox(height: 16),
                  ],
                  ...children,
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class AppErrorDialogListener extends StatefulWidget {
  const AppErrorDialogListener({
    super.key,
    this.errorMessage,
    this.onErrorDismissed,
    required this.child,
  });

  final Object? errorMessage;
  final ValueChanged<AppFailure>? onErrorDismissed;
  final Widget child;

  @override
  State<AppErrorDialogListener> createState() => _AppErrorDialogListenerState();
}

class _AppErrorDialogListenerState extends State<AppErrorDialogListener> {
  bool _dialogVisible = false;
  AppFailure? _pendingMessage;

  @override
  void initState() {
    super.initState();
    _scheduleDialog(widget.errorMessage);
  }

  @override
  void didUpdateWidget(covariant AppErrorDialogListener oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.errorMessage != widget.errorMessage) {
      _scheduleDialog(widget.errorMessage);
    }
  }

  void _scheduleDialog(Object? error) {
    final message = AppFailure.optional(error);
    if (message == null || message.message.trim().isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _showDialog(message);
    });
  }

  Future<void> _showDialog(AppFailure message) async {
    if (_dialogVisible) {
      _pendingMessage = message;
      return;
    }

    _dialogVisible = true;
    await showAppErrorDialog(context, message);
    if (!mounted) return;
    _dialogVisible = false;
    widget.onErrorDismissed?.call(message);

    final pendingMessage = _pendingMessage;
    _pendingMessage = null;
    if (pendingMessage != null && pendingMessage != message) {
      _scheduleDialog(pendingMessage);
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

Future<void> showAppErrorDialog(BuildContext context, Object message) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => AppErrorDialog(message: message),
  );
}

class AppErrorDialog extends StatefulWidget {
  const AppErrorDialog({super.key, required this.message});

  /// Accepts [AppFailure] or legacy text without inferring a cause from words.
  final Object message;

  @override
  State<AppErrorDialog> createState() => _AppErrorDialogState();
}

class _AppErrorDialogState extends State<AppErrorDialog> {
  bool _detailsCopied = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final failure = AppFailure.from(widget.message);
    final errorKind = failure.kind;
    final (title, icon, iconColor) = switch (errorKind) {
      AppFailureKind.helperSetup => (
        'Administrator access needs setup',
        Icons.error_outline,
        scheme.error,
      ),
      AppFailureKind.graphicsScheduledForRestart => (
        'Switch scheduled for next restart',
        YaruIcons.warning,
        scheme.warning,
      ),
      AppFailureKind.graphicsBlocked => (
        'Graphics mode was not changed',
        Icons.error_outline,
        scheme.error,
      ),
      AppFailureKind.graphicsPending => (
        'Graphics mode switch incomplete',
        Icons.error_outline,
        scheme.error,
      ),
      _ => ('Action could not be completed', Icons.error_outline, scheme.error),
    };

    return AlertDialog(
      title: YaruDialogTitleBar(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 20, color: iconColor),
            const SizedBox(width: 8),
            Flexible(child: Text(title)),
          ],
        ),
      ),
      titlePadding: EdgeInsets.zero,
      contentPadding: const EdgeInsets.fromLTRB(
        kYaruPagePadding,
        kYaruPagePadding,
        kYaruPagePadding,
        0,
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: SingleChildScrollView(
          child: SelectionArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: errorKind == AppFailureKind.helperSetup
                  ? _buildHelperSetupContent(context, failure)
                  : _buildFailureContent(context, failure),
            ),
          ),
        ),
      ),
      actionsPadding: const EdgeInsets.all(kYaruPagePadding),
      actions: [
        TextButton.icon(
          onPressed: _copyDetails,
          icon: Icon(
            _detailsCopied ? Icons.check : Icons.copy_outlined,
            size: 18,
          ),
          label: Text(_detailsCopied ? 'Copied' : 'Copy details'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }

  List<Widget> _buildFailureContent(BuildContext context, AppFailure failure) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final details = failure.details;
    final hasDetails =
        details != null &&
        details.trim().isNotEmpty &&
        !failure.message.contains(details);

    return [
      Text(failure.message),
      if (failure.facts.isNotEmpty) ...[
        const SizedBox(height: 12),
        _FailureFactsCard(
          facts: failure.facts,
          accentColor:
              failure.kind == AppFailureKind.graphicsScheduledForRestart
              ? scheme.warning
              : null,
        ),
      ],
      for (final section in failure.sections) ...[
        const SizedBox(height: 16),
        Text(
          section.heading,
          style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 6),
        if (section.body case final body? when body.trim().isNotEmpty) ...[
          Text(body),
          if (section.steps.isNotEmpty) const SizedBox(height: 6),
        ],
        for (var i = 0; i < section.steps.length; i++) ...[
          if (i > 0) const SizedBox(height: 6),
          _FailureStepRow(step: section.steps[i]),
        ],
      ],
      if (hasDetails) ...[
        const SizedBox(height: 16),
        if (failure.kind == AppFailureKind.graphicsScheduledForRestart)
          YaruExpandable(
            isExpanded: false,
            expandIconSemanticLabel: 'Toggle technical details',
            expandButtonPosition: YaruExpandableButtonPosition.end,
            header: Text('Technical details', style: textTheme.titleSmall),
            child: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: _TechnicalDetailsBox(text: details),
            ),
          )
        else ...[
          Text('Technical details', style: textTheme.titleSmall),
          const SizedBox(height: 6),
          _TechnicalDetailsBox(text: details),
        ],
      ],
    ];
  }

  List<Widget> _buildHelperSetupContent(
    BuildContext context,
    AppFailure failure,
  ) => [
    const Text(
      'Administrator access could not be established. The requested action did not complete. Recheck the current settings before retrying.',
    ),
    const SizedBox(height: 16),
    Text('Before retrying', style: Theme.of(context).textTheme.titleSmall),
    const SizedBox(height: 6),
    const Text(
      'Check the installed legion_cli and app files. Your desktop must provide a Polkit authentication prompt. Then reopen the app and approve the prompt when making a hardware change.',
    ),
    const SizedBox(height: 16),
    Text('Technical details', style: Theme.of(context).textTheme.titleSmall),
    const SizedBox(height: 6),
    _TechnicalDetailsBox(text: failure.displayText),
  ];
  Future<void> _copyDetails() async {
    if (mounted) setState(() => _detailsCopied = true);
    try {
      await Clipboard.setData(
        ClipboardData(text: AppFailure.from(widget.message).displayText),
      );
    } catch (_) {
      if (mounted) setState(() => _detailsCopied = false);
      rethrow;
    }
  }
}

class _FailureFactsCard extends StatelessWidget {
  const _FailureFactsCard({required this.facts, this.accentColor});

  final List<AppFailureFact> facts;
  final Color? accentColor;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return SizedBox(
      width: double.infinity,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color:
                accentColor?.withValues(alpha: 0.35) ??
                scheme.onSurface.withValues(alpha: 0.08),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < facts.length; i++) ...[
                if (i > 0) const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 2,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      '${facts[i].label}:',
                      style: textTheme.bodySmall?.copyWith(
                        color: scheme.onSurface.withValues(alpha: 0.65),
                      ),
                    ),
                    Text(
                      facts[i].value,
                      style: textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _FailureStepRow extends StatelessWidget {
  const _FailureStepRow({required this.step});

  final AppFailureStep step;

  @override
  Widget build(BuildContext context) {
    final bodyStyle = DefaultTextStyle.of(context).style;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(padding: EdgeInsets.only(right: 8), child: Text('•')),
        Expanded(
          child: step.lead != null
              ? Text.rich(
                  TextSpan(
                    style: bodyStyle,
                    children: [
                      TextSpan(
                        text: '${step.lead}: ',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      TextSpan(text: step.text),
                    ],
                  ),
                )
              : Text(step.text),
        ),
      ],
    );
  }
}

class _TechnicalDetailsBox extends StatelessWidget {
  const _TechnicalDetailsBox({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: double.infinity,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest.withValues(alpha: 0.4),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: scheme.onSurface.withValues(alpha: 0.08)),
        ),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Text(
            text,
            style: monoMetaStyle(
              scheme,
              color: scheme.onSurface.withValues(alpha: 0.8),
            ),
          ),
        ),
      ),
    );
  }
}

class AppSectionCard extends StatelessWidget {
  const AppSectionCard({
    super.key,
    required this.title,
    this.description,
    this.trailing,
    required this.children,
  });

  final String title;
  final String? description;
  final Widget? trailing;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return YaruSection(
      headline: Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Row(
          children: [
            Expanded(child: Text(title, style: textTheme.titleMedium)),
            ?trailing,
          ],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (description != null) ...[
            Text(description!),
            const SizedBox(height: 8),
          ],
          if (children.isNotEmpty) ...children,
        ],
      ),
    );
  }
}

class AppRefreshButton extends StatelessWidget {
  const AppRefreshButton({
    super.key,
    required this.isBusy,
    this.onPressed,
    this.label = 'Refresh',
  });

  final bool isBusy;
  final VoidCallback? onPressed;
  final String label;

  @override
  Widget build(BuildContext context) {
    return FilledButton.icon(
      onPressed: isBusy ? null : onPressed,
      icon: isBusy
          ? const SizedBox(
              width: 16,
              height: 16,
              child: YaruCircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.refresh),
      label: Text(label),
    );
  }
}

class AppSwitchTile extends StatelessWidget {
  const AppSwitchTile({
    super.key,
    required this.value,
    required this.title,
    this.subtitle,
    this.onChanged,
    this.contentPadding = EdgeInsets.zero,
  });

  final bool value;
  final String title;
  final String? subtitle;
  final ValueChanged<bool>? onChanged;
  final EdgeInsetsGeometry contentPadding;

  @override
  Widget build(BuildContext context) {
    return YaruSwitchListTile(
      contentPadding: contentPadding,
      value: value,
      onChanged: onChanged,
      title: Text(title),
      subtitle: subtitle == null ? null : Text(subtitle!),
    );
  }
}

String boolEnabledLabel(
  bool? value, {
  String unavailableLabel = 'Unavailable on this device',
}) {
  if (value == null) {
    return unavailableLabel;
  }

  return value ? 'Enabled' : 'Disabled';
}

/// A feature-page section card with a leading icon and optional background tint.
/// Use instead of [AppSectionCard] for interactive control sections.
class AppControlCard extends StatelessWidget {
  const AppControlCard({
    super.key,
    required this.icon,
    required this.title,
    this.description,
    this.trailing,
    this.tint,
    required this.children,
  });

  final IconData icon;
  final String title;
  final String? description;
  final Widget? trailing;
  final Color? tint;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;

    Widget section = YaruSection(
      headline: Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Row(
          children: [
            Icon(icon, size: 18, color: scheme.primary),
            const SizedBox(width: 8),
            Expanded(child: Text(title, style: textTheme.titleMedium)),
            ?trailing,
          ],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (description != null) ...[
            Text(description!, style: textTheme.bodySmall),
            const SizedBox(height: 8),
          ],
          ...children,
        ],
      ),
    );

    if (tint != null) {
      section = ColoredBox(
        color: tint!.withValues(alpha: 0.06),
        child: section,
      );
    }

    return section;
  }
}

/// A dashboard-specific card with an icon, optional background tint,
/// and slightly more visual weight than [AppControlCard].
class DashboardCard extends StatelessWidget {
  const DashboardCard({
    super.key,
    required this.icon,
    required this.title,
    this.trailing,
    this.tint,
    required this.children,
  });

  final IconData icon;
  final String title;
  final Widget? trailing;
  final Color? tint;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;

    return Card(
      elevation: 0,
      color: tint != null
          ? Color.alphaBlend(tint!.withValues(alpha: 0.08), scheme.surface)
          : scheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 20, color: scheme.primary),
                const SizedBox(width: 10),
                Expanded(child: Text(title, style: textTheme.titleMedium)),
                ?trailing,
              ],
            ),
            const SizedBox(height: 12),
            ...children,
          ],
        ),
      ),
    );
  }
}
