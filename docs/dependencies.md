# Dependencies and upgrades

Commit `pubspec.lock` alongside `pubspec.yaml` and prefer mutually compatible stable releases. Project tools use Dart, Nix, or shell—do not add Python code (see `AGENTS.md`).

## Flutter SDK and Linux workarounds

- **Pinned SDK:** Flutter stable **3.50.1** (Dart **3.14.0**), using `material_ui` with `yaru` 12. Nix builds pin official SDK hashes in `packaging/nix/flutter.json` with `packaging/nix/flutter-tools.patch`.
- **Engine shutdown lifetime:** The Linux runner retains its `FlEngine` reference until `MyApplication.dispose` after `g_application_run` returns ([Flutter #193742](https://github.com/flutter/flutter/issues/193742)). Keep this until a stable SDK ships [PR #194525](https://github.com/flutter/flutter/pull/194525) and passes repeated window-close checks.

### Linux window corners

`handy_window` 0.4.2 draws native window decorations, but Flutter 3.50 renders OpenGL content on a separate Wayland subsurface that bypasses libhandy's GTK corner mask. `AppWindowFrame` (`lib/app/view/app_window_frame.dart`) clips restored window content to matching 8-pixel corners while keeping maximized and fullscreen views square. Keep the native Flutter view transparent, and remove `AppWindowFrame` only after a released toolkit fix passes Wayland startup, maximize, fullscreen, and restore checks.

## Held-back dependencies

- **`equatable: ^2.1.0`** — Equatable 3 drops `runtimeType` from equality, causing distinct zero-field Bloc events (such as `AboutStarted` and `AboutRefreshRequested`) to compare equal. Enforced by `test/core/event_equality_test.dart`.
- **`window_manager: 0.5.2`** — Constrained by `yaru_window_manager ^0.1.3` (`^0.5.1`). Wait for compatible Yaru support rather than overriding constraints.
- **`test: 1.32.0` / `test_core: 0.6.20`** — Constrained by Flutter 3.50's `flutter_test` (`test_api` 0.7.14).
- **Code generation (`hive_ce_generator` 1.12.1, `build_runner` 2.17.1, `analyzer` 14.7.0)** — Mutually compatible stable versions for Dart 3.14. Run the real generator after model edits; never hand-edit `*.g.dart` files.
- **AppImage runtime (`20251108`)** — Versioned type-2 runtime pinned by SHA-256 in `packaging/appimage/build-inputs.json` (avoid upstream's mutable `continuous` tag).

## Upgrade checklist

Test major upgrades in a disposable checkout first, review changes to equality, Hive storage, and Riverbloc disposal (`test/core/riverbloc_contract_test.dart`), and run:

```bash
flutter pub upgrade
flutter pub outdated --transitive
flutter pub get --enforce-lockfile
dart run build_runner build
git diff --exit-code -- 'lib/**/*.g.dart'
flutter analyze
flutter test
flutter build linux --release
```

When `pubspec.yaml` or `pubspec.lock` changes, refresh the Nix manifests too:

```bash
nix develop -c bash tool/packaging/update_nix_metadata.sh
nix build .#checks.x86_64-linux.nix-metadata
```
