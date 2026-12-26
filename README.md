# Legion Linux Frontend

A Linux desktop app for controlling Lenovo Legion laptops with [LenovoLegionLinux](https://github.com/johnfanv2/LenovoLegionLinux).

**In development, with only one physical device used for development and testing:**
the project owner's **Legion Slim 7 16APH8 (82Y4, BIOS M1CN48WW)**. Not every
feature has been verified even on that laptop. Other models and BIOS versions
have not been tested. See [model support and recorded checks](docs/model-support.md).

## Supported devices

The `legion-laptop` kernel driver matches laptops by BIOS version prefix. Check
the upstream LenovoLegionLinux
[compatible models guide](https://github.com/johnfanv2/LenovoLegionLinux/blob/main/docs/compatible-models.md)
and the DMI allowlist in
[`kernel_module/legion-laptop.c`](https://github.com/johnfanv2/LenovoLegionLinux/blob/main/kernel_module/legion-laptop.c)
for laptops the driver recognizes.

Driver support does not verify every feature in this app. Only the
**Legion Slim 7 16APH8 (82Y4, BIOS M1CN48WW)** has been tested with Legion
Linux Frontend. See [model support and recorded checks](docs/model-support.md).

## Install

Choose an installation format:

- **AppImage:** Download the `.AppImage` from [Releases](https://github.com/Prn-Ice/LenovoLegionLinuxFrontend/releases) (currently an **alpha prerelease** for testing), mark it executable, and open it:

```bash
chmod +x legion-frontend-0.1.0-alpha.6+1-x86_64.AppImage
./legion-frontend-0.1.0-alpha.6+1-x86_64.AppImage
```

  Use the filename you downloaded. See the [AppImage guide](docs/appimage.md) for NixOS launch instructions, hardware requirements, checksum verification, and known issues.
- **NixOS:** Add `inputs.legion.nixosModules.default` to your NixOS configuration for the full system install (app, `lsof`, iGPU-only boot unit, and post-hibernate hook), or run `nix run .#frontend`. See the [Nix guide](docs/nix.md).
- **Debian / Ubuntu:** Download the `.deb` from [Releases](https://github.com/Prn-Ice/LenovoLegionLinuxFrontend/releases) and install it with `apt`. See the [Debian guide](docs/debian.md).

## Help wanted

Much of this app is AI-generated code. I need as much help as I can get with the
backend and system interactions.

If you see something wrong, or the model making code more complicated than it
needs to be (it does that a lot), please
[open an issue](https://github.com/Prn-Ice/LenovoLegionLinuxFrontend/issues/new/choose).
If something is broken on your Legion, please open an issue too.

## Screenshots

Captured with Spectacle on my Legion Slim 7 16APH8.

![Dashboard showing power modes, temperatures, fan speeds, system usage, and quick controls](docs/screenshots/dashboard.png)

<details>
<summary>More screenshots: Power, Fans, Battery, Lighting, GPU, Automation, and Settings</summary>

### Power

![Power page showing Performance mode, CPU policy details, CPU activity, and power limits](docs/screenshots/power.png)

### Fans

![Fans page showing the dual-fan cooling deck, saved Custom fan speed steps, history chart, and fan controls](docs/screenshots/fans.png)

### Battery

![Battery page showing charge state, health, history chart, battery and energy details, and conservation controls](docs/screenshots/battery.png)

### Lighting

![Lighting page showing per-key keyboard colors, target zones, color picker, and effects](docs/screenshots/lighting.png)

### GPU

![GPU page showing discrete and integrated GPU tabs, usage history, active processes, and graphics modes](docs/screenshots/gpu.png)

### Automation

![Automation page showing keyboard lighting profile assignments for each power mode](docs/screenshots/automation.png)

### Settings

![Settings page showing appearance, general, display, and boot logo options](docs/screenshots/settings.png)

</details>

## Features and readiness

Summary reviewed on **2026-12-05** against the current code, automated checks,
and daily use on the project owner's **Legion Slim 7 16APH8 (82Y4, BIOS M1CN48WW)**
(NixOS module in daily use; AppImage also tested). “Implemented” means the app
has the feature; other models and BIOS versions remain untested.

| Feature | Current state | Remaining limits |
| --- | --- | --- |
| Real-time dashboard | Live telemetry, quick controls, and opt-in CPU power readings in watts; verified in daily use on the test device | Available readings depend on the driver and hardware; other models remain untested. |
| Power modes and power limits | Mode switching, opt-in CPU watts, supported power-limit controls, clamped-write readback, and model reference values; mode switching, CPU watts, and a controlled CPU PL1 write/readback/restore verified on the test device | Other individual power limits still need recorded checks; verified factory-default restoration is not ready. |
| Fan monitoring and curve controls | Live dual-fan (plus optional third-fan) RPM readings, read-only Custom speed steps on speed-only tables, full-curve editor and presets for full-curve models, and supported fan controls; readings, speed-step display, and device-supported controls verified on the test device | Custom curve writes on the `82Y4` (`M1CN`) driver remain blocked by the kernel's unvalidated-write guard; full-curve editing needs verification on a model with writable curves. |
| Battery conservation and rapid charging | Conservation and rapid-charge controls share confirmed state across Dashboard and Battery with mutual-exclusion readback; both verified in daily use on the test device | Other models remain untested. |
| Fn-lock, touchpad, USB charging, and camera status | Controls and read-only camera status implemented; Fn-lock, touchpad, and always-on USB charging verified on the test device | The camera status file is absent on the test device; camera control is unsupported. |
| GPU monitoring and graphics switching | Opt-in live NVIDIA readings, integrated GPU telemetry, active compute-process list, live **Integrated graphics only** switching (with blocker-process list and retry), and next-boot iGPU-only setup (NixOS module, `.deb`, and AppImage); live switching and iGPU-only boot verified on the test device | Always-start iGPU-only frontend toggle awaits matching `legion_cli` `boot-default` support; post-hibernate graphics recovery needs one more test; Hybrid Auto stays hidden as a desktop action; process killing and PCI restart are unsupported by the privileged control helper; external displays and X11 remain untested. |
| Keyboard lighting through Spectrum HID or OpenRGB | Native Spectrum (`048d:c987` Gen 7/8 calibrated firmware profiles `0xCB`, built-in effects, and Direct `0xA1` software region effects) and OpenRGB backends implemented; native Spectrum verified in daily use on the test device | Other Spectrum USB IDs and ISO/JIS layouts need verification; OpenRGB covers other keyboards when configured. |
| [Keyboard lighting profiles for each power mode](docs/keyboard-automation.md) | Saved profiles switch automatically on power-mode changes, including while minimized or hidden in the tray; verified in daily use on the test device | Requires the app to stay running (window or tray); choosing **Quit** stops automatic switching; visual polish remains. |
| [Turn off keyboard lighting when idle](docs/keyboard-automation.md#idle-lighting) | Configurable idle timeout (30 seconds to 10 minutes) dims keyboard lighting and restores colors, brightness, and effects on keyboard or pointer activity; verified in daily use on the test device | Requires the app to stay running (window or tray) on a Wayland desktop with `ext_idle_notifier_v1` idle notifications. |
| [Time-of-day keyboard brightness](docs/keyboard-automation.md#time-of-day-brightness) | Fixed schedule (100% daytime at 07:00, 50% evening at 19:00, 10% night at 22:00) implemented for Spectrum HID and OpenRGB | Requires the app to stay running (window or tray); manual slider changes hold until the next period; needs hardware verification. |
| [Desktop tray and startup at login](docs/platform-tray.md) | StatusNotifierItem tray icon (**Power mode** submenu, **Battery conservation**, **Rapid charging**, **Open**, and **Quit**), close-to-tray behavior, and **Settings → Startup → Start at login**; window controls verified in daily use on the test device | Requires a desktop tray host; desktops without a tray open the window normally and exit on Close; tray quick actions are tested with fakes and a private D-Bus server and await manual desktop click-through. |
| Boot logo customization | Image upload and restore paths implemented | Applying a logo, restoring it, and checking the next boot remain untested on hardware. |

See the **[public backlog](BACKLOG.md)** for work in progress, known gaps, and
ways to help.

## Requirements

### Build and test

- Flutter stable 3.50.1 ([dependency notes](docs/dependencies.md))
- CMake 3.16 or newer, Ninja, a C/C++ compiler, and pkg-config
- GTK 3 and C++ standard-library development files
- GLib/GIO development files for native services
- Polkit development files for the privileged control helper

See [Contributing](CONTRIBUTING.md) for installation commands.

### Hardware features

- Supported `legion_linux` kernel module
- Administrator-controlled `legion_cli` installation
- Systemd and the privileged control helper bundled with the app
- Polkit and a desktop authentication agent
- NVIDIA drivers for NVIDIA dGPU features

The app requests administrator approval for privileged hardware changes.
Its privileged control helper performs those changes; closing the app ends
administrator access.
On NixOS, enable Polkit and install the CLI in the system profile:

```nix
security.polkit.enable = true;
environment.systemPackages = [ pkgs.lenovo-legion ];
```

## Running

Enable **Settings → Startup → Start at login** to start Legion when you sign in.
With a tray, Close hides the window, Minimize sends it to the taskbar, and
**Quit** in the tray menu exits the app. Without a tray, Legion opens its
window and Close exits. See the [desktop tray guide](docs/platform-tray.md).

Hardware controls discover `legion_cli` in fixed host locations. The privileged
control helper checks root ownership before executing privileged commands.
Persistent service management and next-boot graphics changes are unavailable through the
helper. Choose **Allow** at startup or turn on **CPU power readings** in
Settings to show CPU power in watts on supported hardware. The app remembers
the setting and requests administrator access when the window first opens while readings
are enabled. Keyboard access requires separate host setup.
On NixOS, use the [native Nix package](docs/nix.md):

```bash
nix run .#frontend
```

For a local AppImage built from the same flake, run
`nix build .#appimage --print-out-paths` and see
[the Nix guide](docs/nix.md#local-appimage).

The Nix package supplies its library dependencies. The AppImage bundles its
desktop libraries and uses host graphics and core system libraries. On NixOS,
enable standard AppImage support as described in the
[AppImage instructions](docs/appimage.md), then run:

```bash
appimage-run ./legion-frontend.AppImage
```

See the [Debian package](docs/debian.md),
[AppImage build and trial instructions](docs/appimage.md), or
[run tests with synthetic hardware](CONTRIBUTING.md#test-without-hardware).

```bash
flutter run -d linux
```

Or build a release binary:

```bash
flutter build linux --release
```

To build the binary, add its resolved notices, and create a matching source
companion in one command (the worktree must be clean):

```bash
tool/packaging/package_release.sh --output build/release/legion-frontend-source.tar.gz
```

The command resolves packages with `--enforce-lockfile`, records their contents,
then builds with `--no-pub`. It rejects source changes during the build. The
archive contains tracked application source and the resolved runtime dependency
sources, including local package edits and `handy_window/linux/libhandy`.
`SOURCE-MANIFEST.json` records the commit, lockfile checksum, bundle checksums,
package contents, SDK-reported Flutter framework/engine versions, and (for a
Nix-installed SDK) the public source archive URL/ref/hash, derivation IDs, and
patch identifiers/content hashes. `REBUILD.md` and
`dependency-overrides.yaml` explain how to rebuild using the archived packages.

Application source follows `.gitattributes`: private `.beads` and `.env` files,
machine-local `.agent` links, and inspiration screenshots are excluded.
Dependency-root `.git`, `.beads`,
`.dart_tool`, `build`, `coverage`, `.env`, and `.env.*` are excluded; nested build
directories, `.envrc`, file modes, and internal symlinks are retained. Links
escaping a dependency root stop packaging.

Flutter SDK source is identified by its reported version and revisions rather
than included. For the tested Nix SDK, the manifest also records the exact
distributor archive ref and Nix hash of the unpacked source tree (NAR format).
Check that hash with `nix hash path` on the unpacked directory. Distributor builds
can report a placeholder framework revision
(the tested Nix SDK does), so the framework Git commit remains unknown. If Nix
derivations have been garbage-collected, or the SDK is not Nix-installed,
Nix provenance is marked unavailable or not applicable rather than inferred.
Obtain SDK source separately using its recorded source information.
Host libraries are obtained separately; downstream packages must add source and
notices for any extra libraries they redistribute. Publish the source companion
alongside the binary from `build/linux/x64/release/bundle`.

## Development

Maintainers can publish releases through [tag pushes](docs/releases.md).

- [Contributor setup and tests](CONTRIBUTING.md)
- [Adding model support](docs/model-support.md)
- [Project documentation](docs/README.md)

```bash
flutter test
flutter analyze
```

## Architecture

The app reads hardware data through sysfs and D-Bus. Privileged changes go through
the bundled privileged control helper, which checks permissions with Polkit.

See the [architecture overview](docs/architecture/overview.md).

## License

Legion Linux Frontend is free software: you may redistribute it and/or modify
it under the GNU General Public License as published by the Free Software
Foundation, either version 2 of the License, or (at your option) any later
version (`GPL-2.0-or-later`). It is distributed WITHOUT ANY WARRANTY, including
the implied warranties of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
See [LICENSE](LICENSE) for the full terms and
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for OpenRGB attribution
and separately licensed materials.
