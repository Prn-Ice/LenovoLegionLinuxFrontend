import 'package:equatable/equatable.dart';

import '../services/legion_control_client.dart';
import '../services/legion_frontend_bridge_service.dart';

enum AppFailureKind {
  generic,
  permissionDenied,
  helperSetup,
  unavailable,
  busy,
  timeout,
  graphicsBlocked,
  graphicsScheduledForRestart,
  graphicsPending,
  commandFailed,
}

/// A labeled state fact displayed in an error or status dialog.
class AppFailureFact extends Equatable {
  const AppFailureFact({required this.label, required this.value});

  final String label;
  final String value;

  @override
  List<Object?> get props => [label, value];
}

/// A single recovery step displayed under an [AppFailureSection].
class AppFailureStep extends Equatable {
  const AppFailureStep({this.lead, required this.text});

  final String? lead;
  final String text;

  @override
  List<Object?> get props => [lead, text];
}

/// A titled guidance block with optional body text and bulleted steps.
class AppFailureSection extends Equatable {
  const AppFailureSection({
    required this.heading,
    this.body,
    this.steps = const [],
  });

  final String heading;
  final String? body;
  final List<AppFailureStep> steps;

  @override
  List<Object?> get props => [heading, body, steps];
}

/// A displayable failure whose recovery meaning does not depend on its wording.
class AppFailure extends Equatable implements Exception {
  const AppFailure(
    this.message, {
    this.kind = AppFailureKind.generic,
    this.facts = const [],
    this.sections = const [],
    this.details,
  });

  final String message;
  final AppFailureKind kind;
  final List<AppFailureFact> facts;
  final List<AppFailureSection> sections;
  final String? details;

  /// Include structured facts, next steps, and raw diagnostics unless the
  /// action message already contains the raw diagnostics.
  String get displayText {
    final rawDetails = details;
    final hasRawDetails =
        rawDetails != null &&
        rawDetails.trim().isNotEmpty &&
        !message.contains(rawDetails);
    if (facts.isEmpty && sections.isEmpty) {
      return hasRawDetails ? '$message\n\n$rawDetails' : message;
    }

    final blocks = <String>[
      message,
      if (facts.isNotEmpty)
        [for (final fact in facts) '${fact.label}: ${fact.value}'].join('\n'),
      for (final section in sections)
        [
          section.heading,
          if (section.body != null && section.body!.trim().isNotEmpty)
            section.body!,
          for (final step in section.steps)
            step.lead != null
                ? '- ${step.lead}: ${step.text}'
                : '- ${step.text}',
        ].join('\n'),
      if (hasRawDetails) rawDetails,
    ];
    return blocks.join('\n\n');
  }

  /// Normalize unclassified errors without guessing their cause from text.
  factory AppFailure.from(Object error, {String? message}) {
    if (error is AppFailure) {
      if (message == null) return error;
      return AppFailure(
        message,
        kind: error.kind,
        facts: error.facts,
        sections: error.sections,
        details: error.details,
      );
    }
    final kind = switch (error) {
      LegionBridgeException(:final code) => switch (code) {
        LegionBridgeErrorCode.startupDenied ||
        LegionBridgeErrorCode.permissionDenied =>
          AppFailureKind.permissionDenied,
        LegionBridgeErrorCode.helperSetup => AppFailureKind.helperSetup,
        LegionBridgeErrorCode.sessionExpired ||
        LegionBridgeErrorCode.unavailable => AppFailureKind.unavailable,
        LegionBridgeErrorCode.busy => AppFailureKind.busy,
        LegionBridgeErrorCode.timeout => AppFailureKind.timeout,
        LegionBridgeErrorCode.graphicsBlocked => AppFailureKind.graphicsBlocked,
        LegionBridgeErrorCode.graphicsPending => AppFailureKind.graphicsPending,
        LegionBridgeErrorCode.commandFailed => AppFailureKind.commandFailed,
      },
      LegionControlSetupException() => AppFailureKind.helperSetup,
      LegionControlPermissionDeniedException() =>
        AppFailureKind.permissionDenied,
      LegionControlBusyException() => AppFailureKind.busy,
      LegionControlTimeoutException() => AppFailureKind.timeout,
      LegionControlGraphicsBlockedException() => AppFailureKind.graphicsBlocked,
      LegionControlGraphicsPendingException() => AppFailureKind.graphicsPending,
      LegionControlUnavailableException() ||
      LegionControlNotSupportedException() => AppFailureKind.unavailable,
      LegionControlCommandFailedException() => AppFailureKind.commandFailed,
      _ => AppFailureKind.generic,
    };
    return AppFailure(
      message ?? error.toString(),
      kind: kind,
      details: error is LegionBridgeException
          ? error.details
          : error.toString(),
    );
  }

  static AppFailure? optional(Object? error) =>
      error == null ? null : AppFailure.from(error);

  @override
  String toString() => message;

  @override
  List<Object?> get props => [message, kind, facts, sections, details];
}
