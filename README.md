# Legion Linux Frontend

A Linux desktop app for controlling Lenovo Legion laptops with [LenovoLegionLinux](https://github.com/johnfanv2/LenovoLegionLinux).

> **Status:** Alpha. Tested daily on one physical laptop so far: a **Legion Slim 7 16APH8 (`82Y4`, BIOS `M1CN48WW`)**. Check the LenovoLegionLinux [compatible models guide](https://github.com/johnfanv2/LenovoLegionLinux/blob/main/docs/compatible-models.md) to see whether the kernel driver recognizes your laptop, and see [model support](docs/model-support.md) for what is verified in this app.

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

## What it does

- **Dashboard and telemetry:** Live temperatures, fan speeds, CPU and GPU usage, optional CPU power in watts, and history charts.
- **Power and battery:** Power-mode switching, custom power limits, battery conservation, rapid charging, Fn-lock, touchpad toggle, and always-on USB charging.
- **Fans:** Dual-fan (and optional third-fan) RPM readings, fan controls, and curve presets or editing on models with writable curves.
- **GPU switching:** Integrated and discrete GPU activity, active process lists, live **Integrated graphics only** switching, and next-boot iGPU-only setup.
- **Keyboard lighting and automation:** Per-key colors and effects through native Spectrum HID or OpenRGB, automatic profiles per power mode, Wayland idle dimming, and scheduled brightness.
- **Desktop integration:** System tray icon (**Open** / **Quit**), close-to-tray behavior, and **Start at login**.

### Current limits

- Hardware testing covers only the `82Y4` (`M1CN48WW`) laptop so far.
- Custom fan-curve writes stay disabled on speed-only fan tables (including `82Y4`) where the kernel driver blocks unvalidated writes.
- Boot-logo changes, factory power-limit resets, external-display GPU switching, and time-of-day keyboard brightness still need hardware verification.
- Lighting automation works while the app stays open or hidden in the system tray; choosing **Quit** stops it.

## Install

Hardware controls require:

- The `legion-laptop` kernel module and a root-owned `legion_cli` from [LenovoLegionLinux](https://github.com/johnfanv2/LenovoLegionLinux)
- `systemd`, Polkit, and a desktop authentication agent (the app starts its bundled helper when you approve a privileged change and stops it when you quit)
- NVIDIA drivers for discrete GPU readings and graphics switching

Pick an install format:

- **AppImage:** Download the `.AppImage` from [Releases](https://github.com/Prn-Ice/LenovoLegionLinuxFrontend/releases), make it executable, and run it (`appimage-run` on NixOS):

  ```bash
  chmod +x legion-frontend-*.AppImage
  ./legion-frontend-*.AppImage
  ```

  See the [AppImage guide](docs/appimage.md).
- **NixOS:** Add `inputs.legion.nixosModules.default` to your NixOS configuration, or run `nix run .#frontend`. See the [Nix guide](docs/nix.md).
- **Debian / Ubuntu:** Download the `.deb` from [Releases](https://github.com/Prn-Ice/LenovoLegionLinuxFrontend/releases) and install it with `sudo apt install ./legion-linux-frontend_*.deb`. See the [Debian guide](docs/debian.md).

## Help wanted

Much of this app is AI-generated code. I need as much help as I can get with the
backend and system interactions.

If you see something wrong, or the model making code more complicated than it
needs to be (it does that a lot), please
[open an issue](https://github.com/Prn-Ice/LenovoLegionLinuxFrontend/issues/new/choose).
If something is broken on your Legion, please open an issue too.

## Development

```bash
flutter pub get
flutter run -d linux
flutter test
flutter analyze
```

- [Contributing and test setup](CONTRIBUTING.md)
- [Architecture overview](docs/architecture/overview.md)
- [Project documentation](docs/README.md)

## License

Legion Linux Frontend is free software under the GNU General Public License,
version 2 or (at your option) any later version (`GPL-2.0-or-later`). It is
distributed WITHOUT ANY WARRANTY, including the implied warranties of
MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See [LICENSE](LICENSE) for
the full terms and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for OpenRGB
attribution and separately licensed materials.
