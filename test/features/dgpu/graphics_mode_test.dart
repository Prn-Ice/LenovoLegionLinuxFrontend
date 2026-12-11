import 'package:flutter_test/flutter_test.dart';
import 'package:legion_frontend/features/dgpu/models/graphics_mode.dart';

void main() {
  group('GraphicsModeStatus.parse', () {
    test('parses authoritative combined status', () {
      final status = GraphicsModeStatus.parse('''
{
  "schema_version": 1,
  "selected_mode": "hybrid-auto",
  "effective_dgpu_state": "detached",
  "expected_dgpu_state": "detached",
  "reconciliation": "settled",
  "client_inspection_complete": true,
  "active_clients": [
    {
      "pid": 4242,
      "comm": "renderer",
      "devices": ["/dev/nvidia0", "/dev/dri/card0"]
    }
  ],
  "available_modes": [
    "hybrid",
    "hybrid-igpu-only",
    "hybrid-auto",
    "discrete"
  ],
  "reconciliation_attempts": 2
}
''');

      expect(status.selectedMode, GraphicsMode.hybridAuto);
      expect(status.effectiveState, DgpuTopology.detached);
      expect(status.expectedState, DgpuTopology.detached);
      expect(status.reconciliation, GraphicsReconciliation.settled);
      expect(status.clientInspectionComplete, isTrue);
      expect(status.availableModes, GraphicsMode.values);
      expect(status.reconciliationAttempts, 2);
      expect(status.activeClients, [
        const GraphicsModeClient(
          pid: 4242,
          command: 'renderer',
          devices: ['/dev/nvidia0', '/dev/dri/card0'],
        ),
      ]);
    });

    test('accepts missing optional reconciliation attempts', () {
      final status = GraphicsModeStatus.parse(_statusJson);

      expect(status.reconciliationAttempts, isNull);
    });

    test('keeps the scheduled mode separate from the current GPU state', () {
      final status = GraphicsModeStatus.parse('''
{
  "schema_version": 2,
  "selected_mode": "hybrid",
  "pending_mode": "hybrid-igpu-only",
  "dgpu_state": "attached",
  "available_modes": ["hybrid", "hybrid-igpu-only", "hybrid-auto", "discrete"],
  "boot_support": {"enabled": true, "appimage_enabled": true, "setup_unavailable": null}
}
''');
      expect(status.selectedMode, GraphicsMode.hybrid);
      expect(status.pendingMode, GraphicsMode.hybridIgpuOnly);
      expect(status.effectiveState, DgpuTopology.attached);
      expect(status.bootSupport?.enabled, isTrue);
      expect(status.bootSupport?.appImageEnabled, isTrue);
      expect(status.bootSupport?.alwaysStartIgpuOnly, isNull);
      expect(status.supportsAlwaysStartIntegrated, isFalse);
    });

    test('parses always_start_igpu_only inside boot_support', () {
      for (final enabled in [true, false]) {
        final status = GraphicsModeStatus.parse('''
{
  "schema_version": 2,
  "selected_mode": "hybrid",
  "dgpu_state": "attached",
  "available_modes": ["hybrid", "hybrid-igpu-only"],
  "boot_support": {
    "enabled": true,
    "appimage_enabled": false,
    "setup_unavailable": null,
    "always_start_igpu_only": $enabled
  }
}
''');
        expect(status.bootSupport?.alwaysStartIgpuOnly, enabled);
        expect(status.supportsAlwaysStartIntegrated, isTrue);
      }

      final noIgpuMode = GraphicsModeStatus.parse('''
{
  "schema_version": 2,
  "selected_mode": "hybrid",
  "dgpu_state": "attached",
  "available_modes": ["hybrid", "discrete"],
  "boot_support": {
    "enabled": true,
    "appimage_enabled": false,
    "setup_unavailable": null,
    "always_start_igpu_only": true
  }
}
''');
      expect(noIgpuMode.supportsAlwaysStartIntegrated, isFalse);

      expect(
        () => GraphicsModeStatus.parse('''
{
  "schema_version": 2,
  "selected_mode": "hybrid",
  "dgpu_state": "attached",
  "available_modes": ["hybrid", "hybrid-igpu-only"],
  "boot_support": {
    "enabled": true,
    "appimage_enabled": false,
    "setup_unavailable": null,
    "always_start_igpu_only": "yes"
  }
}
'''),
        throwsFormatException,
      );
    });

    test('offers a live switch when startup recovery is unavailable', () {
      final status = GraphicsModeStatus.parse('''
{
  "schema_version": 2,
  "selected_mode": "hybrid",
  "dgpu_state": "attached",
  "available_modes": ["hybrid", "hybrid-igpu-only"],
  "live_igpu_switch": true,
  "boot_support": {"enabled": true, "appimage_enabled": false, "setup_unavailable": "missing-lsof"}
}
''');
      expect(status.canTryLiveSwitch, isTrue);
      expect(status.canScheduleAtStartup, isFalse);
    });

    test('rejects unknown selected mode', () {
      expect(
        () => GraphicsModeStatus.parse(
          _statusJson.replaceFirst('"hybrid"', '"future-mode"'),
        ),
        throwsFormatException,
      );
    });

    test('rejects unknown topology', () {
      expect(
        () => GraphicsModeStatus.parse(
          _statusJson.replaceFirst('"attached"', '"mostly-attached"'),
        ),
        throwsFormatException,
      );
    });

    test('rejects malformed client records', () {
      expect(
        () => GraphicsModeStatus.parse(
          _statusJson.replaceFirst('"active_clients": []', '''
"active_clients": [{"pid": "4242", "comm": "renderer", "devices": []}]
'''),
        ),
        throwsFormatException,
      );
    });
  });
}

const _statusJson = '''
{
  "schema_version": 1,
  "selected_mode": "hybrid",
  "effective_dgpu_state": "attached",
  "expected_dgpu_state": "attached",
  "reconciliation": "settled",
  "client_inspection_complete": false,
  "active_clients": [],
  "available_modes": ["hybrid", "hybrid-igpu-only", "hybrid-auto", "discrete"]
}
''';
