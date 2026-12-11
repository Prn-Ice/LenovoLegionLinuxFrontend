# Model support and testing

Development and hardware testing currently use one physical laptop: the project
owner's **Legion Slim 7 16APH8 (82Y4, BIOS M1CN48WW)**. Not every feature has
been verified on it. Other models and BIOS versions have not been tested.
See [feature readiness](../README.md#features-and-readiness)
and the [community backlog](../BACKLOG.md) for current limits and work.

Diagnostics help identify available readings and missing support; they do not
certify a model or verify hardware writes.

## Driver-supported models

The `legion-laptop` kernel driver matches laptops by BIOS version prefix rather
than marketing name. Check the upstream LenovoLegionLinux
[compatible models guide](https://github.com/johnfanv2/LenovoLegionLinux/blob/main/docs/compatible-models.md)
and [`kernel_module/legion-laptop.c`](https://github.com/johnfanv2/LenovoLegionLinux/blob/main/kernel_module/legion-laptop.c)
to see whether your BIOS family is in the driver's DMI allowlist.

Driver support means the kernel module recognizes the hardware; it does not
verify every feature in this app.

## Collect a discovery report

Open **Diagnostics**, refresh, then choose **Copy report JSON** in Environment.
The existing report includes the model family, model identifier, BIOS, kernel,
module and CLI versions, plus the results of reading hardware files. Each check
exports
`read.outcome`, `read.selected_path`, and ordered `read.attempts` with paths and
outcomes. Invalid file contents are omitted. Fan checks name the driver used for
the reading when its name is available. The first 32 hwmon driver names, sorted
by path, help identify layouts the app does not yet recognize. Reading a driver
name does not tell us whether its sensors work.

- `readable`: the selected file returned a value in the expected format.
- `missing`: the checked path does not exist.
- `unreadable`: access was denied or the path could not be read as a file.
- `malformed`: the content was empty, invalid UTF-8, too long, or not in the
  expected value format.
- `unknown`: no matching hardware provider was found, or an unexpected file error
  prevented a result. The directory checks show whether the search location was
  missing or could not be read. Unknown does not mean unsupported.

`frontend_write_available` means the app has code to change that setting. The
driver may still reject it, and the control may be disabled. Writes are marked
`unverified`: diagnostics do not change settings or test whether a previous
command changed the hardware. Report schema 5 omits `control_service_active`
because the app starts its privileged control helper on demand. It also omits
`python_available`: the app checks the installed CLI itself rather than assuming
which interpreter it uses.

The report includes hardware identifiers, versions, probe results, and command
history. Serial-number, UUID, and host/user-name fields are excluded;
the export omits the local CLI path and raw CLI errors. Paths in command arguments
are replaced with `<path>`. Review the report before posting it, and describe any
settings you tested manually alongside it.

`test/fixtures/sysfs/alternate-layout.json` contains **synthetic test data** chosen
to exercise alternate Ideapad, LED, mains and `yogafan` paths. It was not recorded
from a laptop. Tests create files under `Directory.systemTemp` and point the
service's sys/proc roots there. To test an unreadable file even when running as
root, they put a directory where a file should be.

```bash
flutter test test/core/services/legion_sysfs_diagnostics_test.dart test/features/about/about_repository_test.dart
```

## Report or fix a problem

1. Open a GitHub issue with your laptop model and the problem. Attach diagnostics
   if available. Remove serial numbers, usernames, and other personal information.
2. Include your BIOS, kernel, driver, and CLI versions. List what you tested and
   the results.
3. Add a test using a small sample of the diagnostic data, with personal
   information removed. The test should run without the laptop.
4. Fix the problem in the driver, app, or keyboard mapping, as needed. Do not
   guess settings for unknown hardware.
5. If possible, test the fix on the affected laptop. Link the issue and test
   results in your pull request, and fill in the template below. Note anything
   you could not test.

For keyboard lighting, include the USB vendor and product IDs, protocol, key
layout, and brightness test results. For sysfs features, report reading and
writing separately.

## Example: missing fan reading

Suppose diagnostics show a fan sensor that the app does not detect.

1. Inspect `lib/core/services/legion_sysfs_service.dart`, starting with
   `readFan1Rpm` and its discovery helpers. Compare the reported provider name,
   paths, and readable inputs with the selection rule.
2. Add a regression case to
   `test/core/services/legion_sysfs_service_fan_discovery_test.dart`. Follow its
   temporary-directory setup and teardown: copy only the relevant sanitized
   provider name and `fan1_input` value, recreate required links inside the
   temporary tree, and inject the fixture paths into `LegionSysfsService`.
   Assert the expected RPM and that an unrelated provider is not selected.
3. Update detection only when the diagnostics identify the correct sensor.
   Keep unknown results for unidentified sensors.
4. Run the focused test from the repository root:

   ```bash
   flutter test test/core/services/legion_sysfs_service_fan_discovery_test.dart
   ```

5. Ask the owner to check the fan reading and post the result in the issue.
   Record only the features they tested.

Use the `sysRoot` and `procRoot` constructor inputs for broader discovery fixtures:
`LegionSysfsService(sysRoot: '${root.path}/sys', procRoot: '${root.path}/proc')`.
Fixture files under `sys/class/hwmon/` belong inside
that temporary `sys` directory, not the host `/sys`. The narrower fan tests can
also use `hwmonRoot` and `fanHwmonRoot`. Keep all fixture writes and symlink
targets inside the test tree.

## Add model-specific data

Power and temperature readings recorded from an `82Y4` laptop with `M1CN48WW`
BIOS serve as comparison values for that exact model and BIOS. They live in
`lib/features/power/models/power_model_defaults.dart`. The Power page shows them
beside current settings as **Reference**, not verified factory defaults or values
to restore. See [the capture notes](power-defaults-evidence.md) for where the
numbers came from. Add another entry only with its model, BIOS, recorded
values, and an explanation of why those values should be used. Extend
`test/features/power/power_model_defaults_test.dart` so nearby BIOS versions and
unknown models do not inherit them.

Native keyboard data lives in `lib/features/lighting/models/`:

- `spectrum_keyboard_profile.dart`: USB IDs, packet format, brightness range,
  and Direct-mode LED power limit for each supported keyboard.
- `spectrum_led_map.dart`: the LED address controlled by each key name.
- `keyboard_layout.dart`: key positions and sizes used in the preview.

Lighting shows the Legion ANSI layout with a numpad pictured on the reference
laptop. Its navigation keys share the function row. Diagnostics reports the
preview layout for a matched Spectrum profile. USB IDs identify the controller
but cannot distinguish ANSI, ISO, and JIS key positions. ISO and JIS per-key
maps still need verification.

The owner confirmed that the Legion Slim 7 16APH8 (82Y4) has no chassis
accent lights. Lighting hides the accent strip and its Neon color control on
this keyboard. Saved profiles still use the controller's full LED order.

Diagnostics also read Linux HID `uevent` files under `/sys/class/hidraw` to
record the vendor/product IDs, selected hidraw node, known profile, protocol,
and a clear missing/unsupported/unreadable/malformed result. This discovery is
read-only and does not open the device or send keyboard packets. Copied report
JSON includes normal `/dev/hidrawN` paths, hides custom directory names, and
omits serial and `HID_UNIQ` data.

For a new keyboard, record its exact USB IDs and verify its LED addresses,
layout, and brightness behavior. Add a profile and a small `uevent` sample under
`test/fixtures/lighting/spectrum/`, explaining whether the sample was recorded or
invented for the test. Test unknown IDs as well as the new keyboard. The native
service currently targets `048d:c987` with the Gen 7/8 protocol: static per-key
colors and built-in animations run on the keyboard's calibrated firmware profile
(`0xCB`), while software region animations and layouts exceeding one profile
packet stream Direct frames (`0xA1`). Selecting another profile also requires
passing its IDs to `SpectrumHidService`.

Run the data and keyboard tests without connecting hardware:

```bash
flutter test test/features/power/power_model_defaults_test.dart test/features/lighting
```

## Recorded read-only check: 82Y4 / M1CN48WW

On 2026-11-04, we checked the app's readers on the project owner's Legion Slim
7 16APH8 with kernel `7.3.1`, running on battery in `low-power` mode. They found
both fan readings through `legion_hwmon`, the selected CPU/GPU power files, and
the adapter and battery-conservation state. Native keyboard discovery found
`048d:c987` at `/dev/hidraw0` using the Gen 7/8 profile without opening the device.

The control and telemetry services were active. The module version file was
absent, and the installed CLI rejected `--version`, so their versions remain
unknown. `minifancurve` was unreadable; camera and white-backlight files were
absent.

A separately approved battery-conservation test used `LegionControlClient` over
system D-Bus to change the setting from off to on, read back on, then restore
off and read back off. Authorization and both writes succeeded.

Later that day, with the laptop on AC, two more separately approved tests used
the same system D-Bus client and the production sysfs readers:

| Setting | Confirmed readback sequence | Restored value |
| --- | --- | --- |
| Fn-lock | off → on → off | off |
| Always-on USB charging | on → off → on | on |

We tested and restored each setting before starting the next test. These checks
confirm authorization, command execution, and the driver's reported value. They
did not measure USB charging current or test physical Fn-key behavior. Rapid
charging had no readable value, so it was not changed. Other hardware write
operations remain untested.

On 2026-11-19, we ran a read-only check on the same laptop running NixOS
generation `26.11.20261117.0490633`, kernel `7.3.4`,
`lenovo-legion-module-0.1.8-unstable-2026-11-17`, and
`lenovo-legion-app-0.1.8-unstable-2026-11-17` (`baafe12`), in `low-power` on
battery:

- `PNP0C09:00` stayed bound to `acpi-ec`, and the synthetic `legion` platform
  device bound to `legion` (`legion_laptop`).
- `LegionSysfsService.readFanCurve()` returned a 10-point `speedOnly`/`level`
  read-only curve (`1..8,8,8` → `0, 1800, 1900, 2100, 2400, 2800, 2900, 3600,
  3600, 3600` RPM from the `0..4700` ladders). `1,2,3,4,5,6,7,8,8,8` matches
  the firmware `CFST` initializer before any custom curve write.
- `minifancurve` and `lockfancontroller` are absent in sysfs and exited `2`
  through `legion_cli`.
- `fan_fullspeed` read `0`, `rapidcharge` read `0`, `gpu_ppab_powerlimit` read
  `20` W, and `cpu_longterm_powerlimit_defaults` and
  `cpu_shortterm_powerlimit_defaults` reported per-mode CPU defaults.
- `legion_cli graphics-mode status --json` exited `0` (`hybrid`, `attached`,
  `settled`).
- Hardware writes, fan-table writes (`allow_unvalidated_fancurve` stayed
  disabled), graphics transitions, and sleep remain untested on this build
  (`lllf-5kk`, `lllf-em2`, `lllf-dok`).

[The 2026-11-04 Kernel 7.3.1 sample](../test/fixtures/sysfs/82y4-m1cn48ww-readonly.json),
[the 2026-11-19 Kernel 7.3.4 sample](../test/fixtures/sysfs/82y4-m1cn48ww-kernel734-readonly.json),
and [capture notes](../test/fixtures/sysfs/README.md) preserve the paths and
readings used by the hardware-free replay tests.

### Daily-use confirmation: 2026-12-05

The project owner runs the app daily on the same **Legion Slim 7 16APH8 (`82Y4`,
BIOS `M1CN48WW`)** via the NixOS module (`inputs.legion.nixosModules.default`)
and has also tested the AppImage build. Confirmed working on this hardware:

- **Desktop integration:** tray icon (**Open** / **Quit**), close-to-tray
  behavior, and **Settings → Startup → Start at login**.
- **Dashboard and power:** live telemetry, power-mode switching, opt-in CPU
  power readings in watts, and the earlier controlled CPU PL1 write/readback/restore.
- **Battery and device controls:** conservation mode, rapid charging, Fn-lock,
  touchpad toggle, and the earlier always-on USB charging check.
- **Graphics switching:** live **Integrated graphics only** switching and
  next-boot iGPU-only mode on the internal Wayland display.
- **Fans:** live dual-fan RPM readings, read-only Custom speed-step display, and
  device-supported fan controls.
- **Lighting and automation:** native Spectrum (`048d:c987`) lighting,
  automatic power-mode keyboard profile switching, and idle lighting dimming.

Open items on this laptop:

- Complete one more post-hibernate graphics recovery test.
- Test boot logo apply, restore, and next-boot behavior on hardware.
- Keep `M1CN` custom fan-curve writes blocked until driver validation clears
  `allow_unvalidated_fancurve`.
- Check external displays, X11, full factory power-default restoration, and the
  remaining individual power limits.

## Tested-model entry template

Use `unknown` or `not tested` where needed.

```markdown
### <manufacturer and model identifier>

- BIOS/firmware: <version or unknown>
- Kernel: <version and distribution>
- Module: <name and version/commit, or not installed>
- Backend/CLI: <name and version/commit, or not installed>
- Frontend: <release or commit>
- Test date: <YYYY-MM-DD>
- Features tested: <feature — observed result; include read/write distinction>
- Known gaps: <unsupported, failed, or not tested>
- Evidence: <linked issue/PR and sanitized diagnostics or fixture>
```
