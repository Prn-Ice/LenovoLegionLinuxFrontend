# Nix frontend

Use this package for NixOS. It links the desktop app and privileged control helper
to their Nix store libraries and needs no FUSE mount or AppImage extraction.
From the project directory, build or launch it on x86_64 Linux:

```bash
nix build .#frontend
nix run .#frontend
```

The flake pins Flutter 3.50.1, Dart 3.14.0, Nixpkgs, and the pub.dev dependency
hashes. Nix downloads these inputs first, then builds the app in its offline
sandbox. The package contains the desktop launcher, icons, notices, and privileged
control helper. Installing it enables no persistent Legion service.

For a system install with iGPU-only boot support, add
`inputs.legion.nixosModules.default` to your NixOS modules, where `inputs.legion`
is this repository's flake. The module installs the app, `lsof` for checking
which processes have NVIDIA open, the one-shot boot unit, and the
post-hibernate graphics hook. Use a pinned revision or release tag for your
configuration. Remove any manually configured `legion-graphics` unit when adding
the module.

Remove the module and rebuild to uninstall it. Run
`sudo legion_cli graphics-mode boot-support cleanup` after the rebuild to clear
a pending switch if no other installation provides boot support.

## Local AppImage

Build an AppImage without Docker or an Ubuntu container:

```bash
nix build .#appimage --print-out-paths
```

The command prints the image's path in the Nix store, and `./result` links to
the same file. On NixOS, run `appimage-run ./result`. On other distributions,
execute it directly where FUSE is available. The image bundles the desktop
libraries from the flake's Nixpkgs. Core system libraries and the graphics
driver interfaces come from the host, so the host needs glibc 2.44 or newer.

This image is for local testing, not distribution. The release workflow builds
the published image in a pinned Ubuntu 22.04 container and adds a source
companion. Use the release AppImage when you need the documented glibc 2.35
baseline or the matching source archive.

## Hardware access

Choose **Allow** at startup or turn on **CPU power readings** in Settings to
see CPU watts on hardware with a Linux powercap energy counter. The app
remembers the setting and requests administrator access each time it opens
with readings enabled. Both the Nix package and the AppImage include the reader.
When upgrading, remove the old Legion module import and the
`services.legionTelemetry` and `services.legionControl` settings from your
configuration. The app starts its bundled helper when you approve a request.

Install the Lenovo Legion driver and `legion_cli` on the host. The helper
requires systemd, Polkit, and a desktop authentication agent. On NixOS,
install the CLI through `environment.systemPackages` so the helper can discover
it through the root-controlled system profile. A user profile cannot supply the
privileged backend.

The app uses the bundled helper from its first launch. The first privileged
action requests approval to start a temporary systemd unit; exiting the app ends
that unit. With a driver that supports live switching,
choose **Integrated graphics only** on the **GPU** page. The Nix package
supplies `lsof` to the helper, including when you launch with `nix run .`.
If NVIDIA stays in use, close the listed apps and choose **Try again now**.
If your desktop session still holds NVIDIA open, restart with startup support
enabled to finish a scheduled switch, or sign out and switch from a text console.

For a desktop trial, launch from a regular desktop terminal. Change one
reversible setting, such as Conservation mode, and approve the desktop password
prompt. Confirm the readback, restore the original value, and close the app.
This tests the installed driver, actual CLI, and desktop authentication together;
the VM checks below use a synthetic CLI.

## Source and dependency updates

```bash
nix build .#frontend-source
ls result/*-source.tar.gz
```

The archive contains the project, hosted Dart dependency sources, their licenses,
and a manifest of immutable Nix source paths and pub.dev archive hashes. The
project's flake lock pins the native libraries and SDK obtained during rebuilding.
The archive's README explains rebuilding and the dependency copies.

After changing `pubspec.yaml` or `pubspec.lock`, refresh the JSON files used by
Nix's pure evaluator. The development shell supplies Mike Farah's `yq`
(`yq-go` in Nixpkgs) and jq to convert YAML to sorted JSON:

```bash
nix develop -c bash tool/packaging/update_nix_metadata.sh
nix build .#checks.x86_64-linux.nix-metadata
```

## Verification

```bash
nix build .#checks.x86_64-linux.frontend-package --print-build-logs
```

This disposable NixOS VM launches the installed desktop to its first Flutter
frame and tests the actual bundled helper with a synthetic CLI. It checks CLI
discovery, approval, write/readback/restore, cleanup, and the absence of installed
Legion services. The guest has no Legion driver. Hardware readback and desktop
password dialogs need separate testing.

CI runs analysis, unit tests, and native tests on every PR. Each packaging,
desktop integration, and VM job has its own changed-path selection. Merging does
not repeat CI; release tags run every check for the tagged commit.
See [CI checks and caching](ci.md).
