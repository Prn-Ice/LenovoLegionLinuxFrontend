import 'dart:convert';

import 'package:equatable/equatable.dart';

enum GraphicsMode {
  hybrid('hybrid', 'Hybrid', 'Keep integrated and NVIDIA graphics available.'),
  hybridIgpuOnly(
    'hybrid-igpu-only',
    'Integrated graphics only',
    'Disable NVIDIA graphics to reduce power use. Displays connected through NVIDIA may stop working.',
  ),
  hybridAuto('hybrid-auto', 'Hybrid Auto', 'Unsupported on this desktop.'),
  discrete(
    'discrete',
    'NVIDIA graphics only',
    'Use NVIDIA graphics. Switching to this mode requires a restart.',
  );

  const GraphicsMode(this.wireValue, this.label, this.description);

  final String wireValue;
  final String label;
  final String description;

  static GraphicsMode parse(Object? value) => switch (value) {
    'hybrid' => hybrid,
    'hybrid-igpu-only' => hybridIgpuOnly,
    'hybrid-auto' => hybridAuto,
    'discrete' => discrete,
    _ => throw FormatException('Unknown graphics mode: $value'),
  };
}

enum DgpuTopology {
  attached('attached', 'Detected'),
  detached('detached', 'Not detected'),
  partial('partial', 'Partly detected'),
  unknown('unknown', 'Unknown');

  const DgpuTopology(this.wireValue, this.label);

  final String wireValue;
  final String label;

  static DgpuTopology parse(Object? value) => switch (value) {
    'attached' => attached,
    'detached' => detached,
    'partial' => partial,
    'unknown' => unknown,
    _ => throw FormatException('Unknown dGPU topology: $value'),
  };
}

enum GraphicsReconciliation {
  settled('settled', null),
  blocked('blocked', 'Change blocked'),
  needed('needed', 'Switch incomplete'),
  unknown('unknown', 'Status unavailable');

  const GraphicsReconciliation(this.wireValue, this.label);

  final String wireValue;
  final String? label;

  static GraphicsReconciliation parse(Object? value) => switch (value) {
    'settled' => settled,
    'blocked' => blocked,
    'needed' => needed,
    'unknown' => unknown,
    _ => throw FormatException('Unknown reconciliation state: $value'),
  };
}

enum GraphicsBootSetupUnavailable {
  unsupportedModel,
  missingSystemd,
  missingLsof;

  static GraphicsBootSetupUnavailable? parse(Object? value) => switch (value) {
    null => null,
    'unsupported-model' => unsupportedModel,
    'missing-systemd' => missingSystemd,
    'missing-lsof' => missingLsof,
    _ => throw const FormatException('Unknown graphics boot setup status.'),
  };
}

class GraphicsBootSupport extends Equatable {
  const GraphicsBootSupport({
    required this.enabled,
    required this.appImageEnabled,
    required this.setupUnavailable,
    this.alwaysStartIgpuOnly,
  });

  final bool enabled;
  final bool appImageEnabled;
  final GraphicsBootSetupUnavailable? setupUnavailable;
  final bool? alwaysStartIgpuOnly;

  factory GraphicsBootSupport.parse(Object? value) {
    if (value case {
      'enabled': final bool enabled,
      'appimage_enabled': final bool appImage,
      'setup_unavailable': final reason,
    }) {
      final alwaysStart = value['always_start_igpu_only'];
      if (alwaysStart is! bool?) {
        throw const FormatException('Invalid graphics boot support status.');
      }
      return GraphicsBootSupport(
        enabled: enabled,
        appImageEnabled: appImage,
        setupUnavailable: GraphicsBootSetupUnavailable.parse(reason),
        alwaysStartIgpuOnly: alwaysStart,
      );
    }
    throw const FormatException('Invalid graphics boot support status.');
  }

  @override
  List<Object?> get props => [
    enabled,
    appImageEnabled,
    setupUnavailable,
    alwaysStartIgpuOnly,
  ];
}

class GraphicsModeClient extends Equatable {
  const GraphicsModeClient({
    required this.pid,
    required this.command,
    required this.devices,
  });

  final int pid;
  final String command;
  final List<String> devices;

  static GraphicsModeClient parse(Object? value) {
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Graphics client must be an object.');
    }
    final pid = value['pid'];
    final command = value['comm'];
    final rawDevices = value['devices'];
    if (pid is! int || command is! String || rawDevices is! List) {
      throw const FormatException('Graphics client has invalid fields.');
    }
    final devices = rawDevices
        .map((device) {
          if (device is! String) {
            throw const FormatException(
              'Graphics client device must be a string.',
            );
          }
          return device;
        })
        .toList(growable: false);
    return GraphicsModeClient(pid: pid, command: command, devices: devices);
  }

  @override
  List<Object?> get props => [pid, command, devices];
}

class GraphicsModeStatus extends Equatable {
  const GraphicsModeStatus({
    required this.selectedMode,
    required this.effectiveState,
    required this.expectedState,
    required this.reconciliation,
    required this.clientInspectionComplete,
    required this.activeClients,
    required this.availableModes,
    required this.reconciliationAttempts,
    this.pendingMode,
    this.bootSupport,
    this.supportsLiveSwitch = false,
  });

  final GraphicsMode selectedMode;
  final DgpuTopology effectiveState;
  final DgpuTopology expectedState;
  final GraphicsReconciliation reconciliation;
  final bool clientInspectionComplete;
  final List<GraphicsModeClient> activeClients;
  final List<GraphicsMode> availableModes;
  final int? reconciliationAttempts;
  final GraphicsMode? pendingMode;
  final GraphicsBootSupport? bootSupport;
  final bool supportsLiveSwitch;

  bool get canScheduleAtStartup =>
      bootSupport?.enabled == true && bootSupport?.setupUnavailable == null;

  bool get supportsAlwaysStartIntegrated =>
      bootSupport?.alwaysStartIgpuOnly != null &&
      availableModes.contains(GraphicsMode.hybridIgpuOnly);

  GraphicsMode? get scheduledMode =>
      bootSupport?.enabled == false ? null : pendingMode;

  bool get canTryLiveSwitch =>
      supportsLiveSwitch &&
      selectedMode == GraphicsMode.hybrid &&
      effectiveState == DgpuTopology.attached &&
      availableModes.contains(GraphicsMode.hybridIgpuOnly);

  static GraphicsModeStatus _parseStartupStatus(
    Map<String, dynamic> decoded, {
    List<GraphicsMode>? fallbackAvailableModes,
    bool requireBootSupport = true,
  }) {
    final rawModes = decoded['available_modes'];
    final List<GraphicsMode> availableModes;
    if (rawModes is List) {
      availableModes = rawModes.map(GraphicsMode.parse).toList(growable: false);
    } else if (fallbackAvailableModes != null &&
        fallbackAvailableModes.isNotEmpty) {
      availableModes = List.unmodifiable(fallbackAvailableModes);
    } else {
      throw const FormatException('Graphics status has invalid modes.');
    }
    final mode = GraphicsMode.parse(decoded['selected_mode']);
    final effective = DgpuTopology.parse(decoded['dgpu_state']);
    final expected = mode == GraphicsMode.hybridIgpuOnly
        ? DgpuTopology.detached
        : DgpuTopology.attached;
    final pending = decoded['pending_mode'];
    final rawBootSupport = decoded['boot_support'];
    return GraphicsModeStatus(
      selectedMode: mode,
      effectiveState: effective,
      expectedState: expected,
      reconciliation: effective == expected
          ? GraphicsReconciliation.settled
          : GraphicsReconciliation.needed,
      clientInspectionComplete: false,
      activeClients: const [],
      availableModes: availableModes,
      reconciliationAttempts: null,
      pendingMode: pending == null ? null : GraphicsMode.parse(pending),
      supportsLiveSwitch: decoded['live_igpu_switch'] == true,
      bootSupport: rawBootSupport == null && !requireBootSupport
          ? null
          : GraphicsBootSupport.parse(rawBootSupport),
    );
  }

  /// Parses unversioned `legion_cli graphics-mode status` JSON combined with
  /// lines from `legion_cli graphics-mode choices`.
  static GraphicsModeStatus parseLegacyStatus(
    String source,
    List<GraphicsMode> availableModes,
  ) {
    final Object? decoded;
    try {
      decoded = jsonDecode(source);
    } on FormatException catch (error) {
      throw FormatException('Invalid graphics status JSON: ${error.message}');
    }
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Graphics status must be a JSON object.');
    }
    if (decoded.containsKey('schema_version')) {
      return parse(source);
    }
    return _parseStartupStatus(
      decoded,
      fallbackAvailableModes: availableModes,
      requireBootSupport: false,
    );
  }

  static GraphicsModeStatus parse(String source) {
    final Object? decoded;
    try {
      decoded = jsonDecode(source);
    } on FormatException catch (error) {
      throw FormatException('Invalid graphics status JSON: ${error.message}');
    }
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Graphics status must be a JSON object.');
    }
    if (decoded['schema_version'] == 2) return _parseStartupStatus(decoded);
    if (decoded['schema_version'] != 1) {
      throw FormatException(
        'Unsupported graphics status schema: ${decoded['schema_version']}',
      );
    }

    final inspectionComplete = decoded['client_inspection_complete'];
    final rawClients = decoded['active_clients'];
    final rawModes = decoded['available_modes'];
    final attempts = decoded['reconciliation_attempts'];
    if (inspectionComplete is! bool ||
        rawClients is! List ||
        rawModes is! List) {
      throw const FormatException('Graphics status has invalid fields.');
    }
    if (attempts != null && (attempts is! int || attempts < 0)) {
      throw const FormatException(
        'Reconciliation attempts must be an integer.',
      );
    }

    return GraphicsModeStatus(
      selectedMode: GraphicsMode.parse(decoded['selected_mode']),
      effectiveState: DgpuTopology.parse(decoded['effective_dgpu_state']),
      expectedState: DgpuTopology.parse(decoded['expected_dgpu_state']),
      reconciliation: GraphicsReconciliation.parse(decoded['reconciliation']),
      clientInspectionComplete: inspectionComplete,
      activeClients: rawClients
          .map(GraphicsModeClient.parse)
          .toList(growable: false),
      availableModes: rawModes.map(GraphicsMode.parse).toList(growable: false),
      reconciliationAttempts: attempts as int?,
    );
  }

  @override
  List<Object?> get props => [
    selectedMode,
    effectiveState,
    expectedState,
    reconciliation,
    clientInspectionComplete,
    activeClients,
    availableModes,
    reconciliationAttempts,
    pendingMode,
    bootSupport,
    supportsLiveSwitch,
  ];
}
