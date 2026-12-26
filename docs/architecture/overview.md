# Architecture overview

Legion Linux Frontend is a Flutter desktop app for Linux. Read-only sysfs and telemetry readings run unprivileged as the current user. Privileged hardware writes go through the bundled C++ control helper (`io.github.prnice.LegionControl1`), which checks authorization with Polkit and runs only allow-listed operations. Keyboard lighting uses native Spectrum HID or OpenRGB directly, without the control helper.

## Code layout

- `lib/core/` — shared sysfs, CLI, D-Bus, and control-helper clients, plus shared Yaru widgets and theme utilities.
- `lib/features/<feature>/` — feature models, repositories, Blocs/Cubits, Riverbloc providers, and views.
- `lib/features/navigation/` — window shell, sidebar navigation, and title-bar actions.
- `control/` — C++ privileged control helper (`legion-control-helper`) and CPU package-power sampler.
- `packaging/` and `tool/` — Nix, Debian, and AppImage packaging definitions, CI runners, and release scripts.
- `test/` and `integration_test/` — hardware-free unit, widget, tooling, and native Linux desktop tests.

## Data and control flow

- **Reads:** service (`LegionSysfsService` or telemetry reader) → repository → Bloc/Cubit state → UI.
- **Writes:** UI → Bloc/Cubit → `PrivilegedRepository` → `LegionFrontendBridgeService` → `LegionControlClient` → bundled control helper → readback into state.

Commands use typed Dart enums in `lib/core/models/control_selectors.dart` and convert to protocol strings only at the D-Bus boundary. `LegionFrontendBridgeService` serializes requests, prevents duplicate writes, enforces timeouts, and maps helper errors to typed `AppFailure` results.

## Privileged control helper

When an action needs administrator access and no helper session is active:

1. `ControlLauncher` seals a memory snapshot of `libexec/legion-control-helper` and asks `systemd` (authorized via Polkit) to start a transient root service from that snapshot.
2. Both peers verify each other's UID, PID, and `systemd` unit over a private Unix socket before exchanging commands.
3. The helper validates a root-owned `legion_cli` on the host (`control/trusted_executable.cc`) and runs each allow-listed command (`control/control_commands.cc`) inside an isolated transient unit under a shared write lock (`/run/legion-control/operation.lock`).
4. Quitting the app—or hitting the helper's idle or session timeout—stops the helper and removes its private socket.
