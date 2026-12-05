import 'package:flutter_test/flutter_test.dart';
import 'package:legion_frontend/core/models/app_failure.dart';
import 'package:legion_frontend/features/dgpu/models/graphics_mode.dart';
import 'package:legion_frontend/features/dgpu/models/graphics_switch_failure.dart';

void main() {
  group('resolveGraphicsSwitchFailure', () {
    test('promotes blocked live switch scheduled for next restart to graphicsScheduledForRestart', () {
      const failure = AppFailure(
        'The NVIDIA GPU is still in use.',
        kind: AppFailureKind.graphicsBlocked,
        details: 'kwin_wayland open handle',
      );
      const status = GraphicsModeStatus(
        selectedMode: GraphicsMode.hybrid,
        effectiveState: DgpuTopology.attached,
        expectedState: DgpuTopology.attached,
        reconciliation: GraphicsReconciliation.settled,
        clientInspectionComplete: false,
        activeClients: [],
        availableModes: GraphicsMode.values,
        reconciliationAttempts: null,
        pendingMode: GraphicsMode.hybridIgpuOnly,
        supportsLiveSwitch: true,
        bootSupport: GraphicsBootSupport(
          enabled: true,
          appImageEnabled: false,
          setupUnavailable: null,
        ),
      );

      final resolved = resolveGraphicsSwitchFailure(
        failure: failure,
        requestedMode: GraphicsMode.hybridIgpuOnly,
        triedLive: true,
        status: status,
      );

      expect(resolved.kind, AppFailureKind.graphicsScheduledForRestart);
      expect(resolved.message, contains('Hybrid stays active'));
      expect(resolved.facts, const [
        AppFailureFact(label: 'Current mode', value: 'Hybrid'),
        AppFailureFact(
          label: 'Next restart',
          value: 'Integrated graphics only',
        ),
      ]);
      expect(resolved.sections.single.steps.map((step) => step.lead), [
        'Restart when ready',
        'Switch now instead',
        'Keep Hybrid',
      ]);
      expect(resolved.details, 'kwin_wayland open handle');
    });

    test('omits Switch now instead when live retry is unavailable', () {
      const failure = AppFailure(
        'Blocked.',
        kind: AppFailureKind.graphicsBlocked,
      );
      const status = GraphicsModeStatus(
        selectedMode: GraphicsMode.hybrid,
        effectiveState: DgpuTopology.attached,
        expectedState: DgpuTopology.attached,
        reconciliation: GraphicsReconciliation.settled,
        clientInspectionComplete: false,
        activeClients: [],
        availableModes: GraphicsMode.values,
        reconciliationAttempts: null,
        pendingMode: GraphicsMode.hybridIgpuOnly,
        supportsLiveSwitch: false,
        bootSupport: GraphicsBootSupport(
          enabled: true,
          appImageEnabled: false,
          setupUnavailable: null,
        ),
      );

      final resolved = resolveGraphicsSwitchFailure(
        failure: failure,
        requestedMode: GraphicsMode.hybridIgpuOnly,
        triedLive: true,
        status: status,
      );

      expect(resolved.kind, AppFailureKind.graphicsScheduledForRestart);
      expect(resolved.sections.single.steps.map((step) => step.lead), [
        'Restart when ready',
        'Keep Hybrid',
      ]);
    });

    for (final testCase in [
      (
        label: 'startup support disabled and available',
        bootSupport: const GraphicsBootSupport(
          enabled: false,
          appImageEnabled: false,
          setupUnavailable: null,
        ),
        expectedRestart: 'Startup support not set up',
        expectedLead: 'Set up restart switching',
        expectedText: 'Set up iGPU-only at startup',
      ),
      (
        label: 'missing system-wide lsof',
        bootSupport: const GraphicsBootSupport(
          enabled: false,
          appImageEnabled: false,
          setupUnavailable: GraphicsBootSetupUnavailable.missingLsof,
        ),
        expectedRestart: 'Requires system-wide lsof',
        expectedLead: 'Use a text console',
        expectedText: 'Install lsof system-wide',
      ),
      (
        label: 'unsupported model',
        bootSupport: const GraphicsBootSupport(
          enabled: false,
          appImageEnabled: false,
          setupUnavailable: GraphicsBootSetupUnavailable.unsupportedModel,
        ),
        expectedRestart: 'Unavailable on this model',
        expectedLead: 'Use a text console',
        expectedText: 'text console',
      ),
      (
        label: 'missing systemd',
        bootSupport: const GraphicsBootSupport(
          enabled: false,
          appImageEnabled: false,
          setupUnavailable: GraphicsBootSetupUnavailable.missingSystemd,
        ),
        expectedRestart: 'Requires systemd',
        expectedLead: 'Use a text console',
        expectedText: 'text console',
      ),
      (
        label: 'missing boot support metadata',
        bootSupport: null,
        expectedRestart: 'Unchanged',
        expectedLead: 'Use a text console',
        expectedText: 'text console',
      ),
      (
        label: 'boot support enabled but no switch scheduled',
        bootSupport: const GraphicsBootSupport(
          enabled: true,
          appImageEnabled: false,
          setupUnavailable: null,
        ),
        expectedRestart: 'Unchanged',
        expectedLead: 'Use a text console',
        expectedText: 'text console',
      ),
    ]) {
      test(
        'blocked live switch without scheduled fallback reports truthful restart state (${testCase.label})',
        () {
          const failure = AppFailure(
            'Blocked.',
            kind: AppFailureKind.graphicsBlocked,
            details: 'open handle',
          );
          final status = GraphicsModeStatus(
            selectedMode: GraphicsMode.hybrid,
            effectiveState: DgpuTopology.attached,
            expectedState: DgpuTopology.attached,
            reconciliation: GraphicsReconciliation.settled,
            clientInspectionComplete: false,
            activeClients: const [],
            availableModes: GraphicsMode.values,
            reconciliationAttempts: null,
            pendingMode: null,
            supportsLiveSwitch: true,
            bootSupport: testCase.bootSupport,
          );

          final resolved = resolveGraphicsSwitchFailure(
            failure: failure,
            requestedMode: GraphicsMode.hybridIgpuOnly,
            triedLive: true,
            status: status,
          );

          expect(resolved.kind, AppFailureKind.graphicsBlocked);
          expect(
            resolved.message,
            contains('no switch was scheduled for restart'),
          );
          expect(resolved.facts, [
            const AppFailureFact(label: 'Current mode', value: 'Hybrid'),
            AppFailureFact(
              label: 'Next restart',
              value: testCase.expectedRestart,
            ),
          ]);
          expect(resolved.sections.single.steps.map((step) => step.lead), [
            'Try again now',
            testCase.expectedLead,
          ]);
          expect(
            resolved.sections.single.steps.last.text,
            contains(testCase.expectedText),
          );
          expect(resolved.details, 'open handle');
        },
      );
    }

    test(
      'blocked non-live switch keeps message and attaches requested mode',
      () {
        const failure = AppFailure(
          'Integrated graphics only was not applied.',
          kind: AppFailureKind.graphicsBlocked,
          sections: [
            AppFailureSection(
              heading: 'What you can do',
              steps: [AppFailureStep(text: 'Close apps.')],
            ),
          ],
          details: 'raw error',
        );
        const status = GraphicsModeStatus(
          selectedMode: GraphicsMode.hybrid,
          effectiveState: DgpuTopology.attached,
          expectedState: DgpuTopology.attached,
          reconciliation: GraphicsReconciliation.settled,
          clientInspectionComplete: false,
          activeClients: [],
          availableModes: GraphicsMode.values,
          reconciliationAttempts: null,
          pendingMode: GraphicsMode.discrete,
        );

        final resolved = resolveGraphicsSwitchFailure(
          failure: failure,
          requestedMode: GraphicsMode.hybridIgpuOnly,
          triedLive: false,
          status: status,
        );

        expect(resolved.kind, AppFailureKind.graphicsBlocked);
        expect(resolved.message, failure.message);
        expect(resolved.sections, failure.sections);
        expect(resolved.facts, const [
          AppFailureFact(label: 'Current mode', value: 'Hybrid'),
          AppFailureFact(
            label: 'Requested mode',
            value: 'Integrated graphics only',
          ),
          AppFailureFact(label: 'Next restart', value: 'NVIDIA graphics only'),
        ]);
        expect(resolved.details, 'raw error');
      },
    );

    test('pending live switch with mismatched topology gives restart and BIOS steps', () {
      const failure = AppFailure(
        'The live switch did not finish.',
        kind: AppFailureKind.graphicsPending,
        sections: [
          AppFailureSection(
            heading: 'What you can do',
            steps: [AppFailureStep(text: 'Use Refresh.')],
          ),
        ],
        details: 'exit 3',
      );
      const status = GraphicsModeStatus(
        selectedMode: GraphicsMode.hybridIgpuOnly,
        effectiveState: DgpuTopology.attached,
        expectedState: DgpuTopology.detached,
        reconciliation: GraphicsReconciliation.needed,
        clientInspectionComplete: false,
        activeClients: [],
        availableModes: GraphicsMode.values,
        reconciliationAttempts: null,
      );

      final resolved = resolveGraphicsSwitchFailure(
        failure: failure,
        requestedMode: GraphicsMode.hybridIgpuOnly,
        triedLive: true,
        status: status,
      );

      expect(resolved.kind, AppFailureKind.graphicsPending);
      expect(resolved.facts, const [
        AppFailureFact(
          label: 'Selected mode',
          value: 'Integrated graphics only',
        ),
        AppFailureFact(
          label: 'NVIDIA GPU',
          value: 'Detected (expected Not detected)',
        ),
      ]);
      expect(resolved.sections.single.steps.map((step) => step.lead), [
        'Restart the laptop',
        'BIOS recovery',
      ]);
    });

    test('pending switch with matched topology preserves original steps', () {
      const failure = AppFailure(
        'The live switch did not finish.',
        kind: AppFailureKind.graphicsPending,
        sections: [
          AppFailureSection(
            heading: 'What you can do',
            steps: [AppFailureStep(text: 'Use Refresh.')],
          ),
        ],
      );
      const status = GraphicsModeStatus(
        selectedMode: GraphicsMode.hybridIgpuOnly,
        effectiveState: DgpuTopology.detached,
        expectedState: DgpuTopology.detached,
        reconciliation: GraphicsReconciliation.settled,
        clientInspectionComplete: false,
        activeClients: [],
        availableModes: GraphicsMode.values,
        reconciliationAttempts: null,
      );

      final resolved = resolveGraphicsSwitchFailure(
        failure: failure,
        requestedMode: GraphicsMode.hybridIgpuOnly,
        triedLive: true,
        status: status,
      );

      expect(resolved.facts, const [
        AppFailureFact(
          label: 'Selected mode',
          value: 'Integrated graphics only',
        ),
        AppFailureFact(label: 'NVIDIA GPU', value: 'Not detected'),
      ]);
      expect(resolved.sections, failure.sections);
    });

    test('other failures attach current and scheduled mode facts', () {
      const failure = AppFailure(
        'Switching timed out.',
        kind: AppFailureKind.timeout,
        sections: [
          AppFailureSection(
            heading: 'What you can do',
            steps: [AppFailureStep(text: 'Reopen the app.')],
          ),
        ],
        details: 'timeout detail',
      );
      const status = GraphicsModeStatus(
        selectedMode: GraphicsMode.hybrid,
        effectiveState: DgpuTopology.attached,
        expectedState: DgpuTopology.attached,
        reconciliation: GraphicsReconciliation.settled,
        clientInspectionComplete: false,
        activeClients: [],
        availableModes: GraphicsMode.values,
        reconciliationAttempts: null,
        pendingMode: GraphicsMode.hybridIgpuOnly,
      );

      final resolved = resolveGraphicsSwitchFailure(
        failure: failure,
        requestedMode: GraphicsMode.hybridIgpuOnly,
        triedLive: false,
        status: status,
      );

      expect(resolved.kind, AppFailureKind.timeout);
      expect(resolved.facts, const [
        AppFailureFact(label: 'Current mode', value: 'Hybrid'),
        AppFailureFact(
          label: 'Next restart',
          value: 'Integrated graphics only',
        ),
      ]);
      expect(resolved.sections, failure.sections);
      expect(resolved.details, 'timeout detail');
    });

    test('returns helperSetup and missing status failures unchanged', () {
      const helperFailure = AppFailure(
        'Setup required',
        kind: AppFailureKind.helperSetup,
      );
      const genericFailure = AppFailure(
        'Blocked',
        kind: AppFailureKind.graphicsBlocked,
      );
      const status = GraphicsModeStatus(
        selectedMode: GraphicsMode.hybrid,
        effectiveState: DgpuTopology.attached,
        expectedState: DgpuTopology.attached,
        reconciliation: GraphicsReconciliation.settled,
        clientInspectionComplete: false,
        activeClients: [],
        availableModes: GraphicsMode.values,
        reconciliationAttempts: null,
        pendingMode: GraphicsMode.hybridIgpuOnly,
      );

      expect(
        resolveGraphicsSwitchFailure(
          failure: helperFailure,
          requestedMode: GraphicsMode.hybridIgpuOnly,
          triedLive: true,
          status: status,
        ),
        same(helperFailure),
      );
      expect(
        resolveGraphicsSwitchFailure(
          failure: genericFailure,
          requestedMode: GraphicsMode.hybridIgpuOnly,
          triedLive: true,
          status: null,
        ),
        same(genericFailure),
      );
    });
  });
}
