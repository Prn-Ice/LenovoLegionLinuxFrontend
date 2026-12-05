import '../../../core/models/app_failure.dart';
import 'graphics_mode.dart';

/// Refines a failed graphics switch using the authoritative status read back
/// afterward.
///
/// `DgpuBloc._onGraphicsModeSetRequested` calls this once `_reloadGraphicsMode`
/// succeeds so the dialog reflects what actually changed, such as a blocked
/// live switch falling back to a scheduled switch at the next restart.
AppFailure resolveGraphicsSwitchFailure({
  required AppFailure failure,
  required GraphicsMode requestedMode,
  required bool triedLive,
  required GraphicsModeStatus? status,
}) {
  if (status == null || failure.kind == AppFailureKind.helperSetup) {
    return failure;
  }

  final scheduled = status.scheduledMode;
  if (failure.kind == AppFailureKind.graphicsBlocked &&
      scheduled == requestedMode) {
    return AppFailure(
      'The NVIDIA GPU is still in use, so Legion could not disconnect it now. '
      '${status.selectedMode.label} stays active for this session.',
      kind: AppFailureKind.graphicsScheduledForRestart,
      facts: [
        AppFailureFact(label: 'Current mode', value: status.selectedMode.label),
        AppFailureFact(label: 'Next restart', value: requestedMode.label),
      ],
      sections: [
        AppFailureSection(
          heading: 'What you can do',
          steps: [
            AppFailureStep(
              lead: 'Restart when ready',
              text:
                  'Save your work and restart the laptop. '
                  '${requestedMode.label} takes effect before you sign in.',
            ),
            if (status.canTryLiveSwitch)
              const AppFailureStep(
                lead: 'Switch now instead',
                text:
                    'Close apps using NVIDIA graphics or HDMI audio, '
                    'disconnect displays plugged into NVIDIA, then choose Try again now.',
              ),
            AppFailureStep(
              lead: 'Keep ${status.selectedMode.label}',
              text:
                  'Choose ${status.selectedMode.label} on the GPU page to cancel the scheduled switch.',
            ),
          ],
        ),
      ],
      details: failure.details,
    );
  }

  if (failure.kind == AppFailureKind.graphicsBlocked && triedLive) {
    final bootSupport = status.bootSupport;
    final message = scheduled == null
        ? 'The NVIDIA GPU is still in use, so Legion could not disconnect it. '
              '${status.selectedMode.label} stays active, and no switch was scheduled for restart.'
        : 'The NVIDIA GPU is still in use, so Legion could not disconnect it. '
              '${status.selectedMode.label} stays active.';
    final secondStep =
        bootSupport != null &&
            !bootSupport.enabled &&
            bootSupport.setupUnavailable == null
        ? const AppFailureStep(
            lead: 'Set up restart switching',
            text: 'Choose Set up iGPU-only at startup on the GPU page to finish blocked switches when you restart.',
          )
        : bootSupport?.setupUnavailable ==
              GraphicsBootSetupUnavailable.missingLsof
        ? const AppFailureStep(
            lead: 'Use a text console',
            text: 'Install lsof system-wide to enable switching at restart, or sign out and switch from a text console.',
          )
        : const AppFailureStep(
            lead: 'Use a text console',
            text: 'If your desktop session keeps NVIDIA open, sign out and switch from a text console.',
          );
    return AppFailure(
      message,
      kind: AppFailureKind.graphicsBlocked,
      facts: [
        AppFailureFact(label: 'Current mode', value: status.selectedMode.label),
        AppFailureFact(label: 'Next restart', value: _nextRestartLabel(status)),
      ],
      sections: [
        AppFailureSection(
          heading: 'What you can do',
          steps: [
            const AppFailureStep(
              lead: 'Try again now',
              text: 'Close apps using NVIDIA graphics or HDMI audio, disconnect displays plugged into NVIDIA, then choose Try again now.',
            ),
            secondStep,
          ],
        ),
      ],
      details: failure.details,
    );
  }

  if (failure.kind == AppFailureKind.graphicsBlocked) {
    return AppFailure(
      failure.message,
      kind: failure.kind,
      facts: [
        AppFailureFact(label: 'Current mode', value: status.selectedMode.label),
        AppFailureFact(label: 'Requested mode', value: requestedMode.label),
        if (scheduled != null)
          AppFailureFact(label: 'Next restart', value: scheduled.label),
      ],
      sections: failure.sections,
      details: failure.details,
    );
  }

  if (failure.kind == AppFailureKind.graphicsPending) {
    final gpuState = status.effectiveState == status.expectedState
        ? status.effectiveState.label
        : '${status.effectiveState.label} (expected ${status.expectedState.label})';
    final sections = triedLive && status.effectiveState != status.expectedState
        ? const [
            AppFailureSection(
              heading: 'What you can do',
              steps: [
                AppFailureStep(
                  lead: 'Restart the laptop',
                  text: 'Save your work and restart the laptop before trying another mode.',
                ),
                AppFailureStep(
                  lead: 'BIOS recovery',
                  text: 'If the problem continues, restore Hybrid/Switchable graphics in BIOS.',
                ),
              ],
            ),
          ]
        : failure.sections;
    return AppFailure(
      failure.message,
      kind: failure.kind,
      facts: [
        AppFailureFact(
          label: 'Selected mode',
          value: status.selectedMode.label,
        ),
        AppFailureFact(label: 'NVIDIA GPU', value: gpuState),
        if (scheduled != null)
          AppFailureFact(label: 'Next restart', value: scheduled.label),
      ],
      sections: sections,
      details: failure.details,
    );
  }

  return AppFailure(
    failure.message,
    kind: failure.kind,
    facts: [
      AppFailureFact(label: 'Current mode', value: status.selectedMode.label),
      if (scheduled != null)
        AppFailureFact(label: 'Next restart', value: scheduled.label),
    ],
    sections: failure.sections,
    details: failure.details,
  );
}

String _nextRestartLabel(GraphicsModeStatus status) {
  final scheduled = status.scheduledMode;
  if (scheduled != null) return scheduled.label;
  final bootSupport = status.bootSupport;
  if (bootSupport != null && !bootSupport.enabled) {
    return switch (bootSupport.setupUnavailable) {
      null => 'Startup support not set up',
      GraphicsBootSetupUnavailable.unsupportedModel =>
        'Unavailable on this model',
      GraphicsBootSetupUnavailable.missingSystemd => 'Requires systemd',
      GraphicsBootSetupUnavailable.missingLsof => 'Requires system-wide lsof',
    };
  }
  return 'Unchanged';
}
