# Model support and diagnostics

Development and daily hardware testing currently use one laptop: a **Legion Slim 7 16APH8 (`82Y4`, BIOS `M1CN48WW`)**. Other models and BIOS versions remain untested.

## Check kernel driver compatibility

The upstream `legion-laptop` kernel module matches laptops by BIOS version prefix rather than marketing name. Check the LenovoLegionLinux [compatible models guide](https://github.com/johnfanv2/LenovoLegionLinux/blob/main/docs/compatible-models.md) and the DMI table in [`kernel_module/legion-laptop.c`](https://github.com/johnfanv2/LenovoLegionLinux/blob/main/kernel_module/legion-laptop.c). Driver support means the kernel recognizes your laptop, not that every feature in this app is verified on it.

## Share a diagnostic report

1. Open **Settings → About → Diagnostics**, refresh, and click **Copy report JSON**.
2. Review the JSON before sharing. The exporter omits serial numbers, UUIDs, hostnames, usernames, and raw local paths, but you should still check it.
3. [Open a GitHub issue](https://github.com/Prn-Ice/LenovoLegionLinuxFrontend/issues/new/choose) with your laptop model, BIOS, kernel, `legion-laptop` and `legion_cli` versions, and the diagnostic JSON.
4. List read-only sensor results separately from any hardware writes you tested. Diagnostics only inspect readable files; they never change hardware settings.

## Add device or keyboard support

Write hardware-free unit tests for every new path or profile—never guess values for untested hardware:

- **Sysfs sensors (`lib/core/services/legion_sysfs_service.dart`):** Inject temporary `sysRoot` and `procRoot` directories in `test/core/services/` using minimal sanitized fixture files (see `test/fixtures/sysfs/`).
- **Power reference limits (`lib/features/power/models/power_model_defaults.dart`):** Gate reference values on an exact product and BIOS match. The Power page shows these as **Reference** for comparison only, not as verified factory defaults. Test exact matching in `test/features/power/power_model_defaults_test.dart`.
- **Native Spectrum keyboards (`lib/features/lighting/models/`):** Add USB IDs and protocol limits in `spectrum_keyboard_profile.dart`, key-to-LED addresses in `spectrum_led_map.dart`, and preview geometry in `keyboard_layout.dart`. Add a `uevent` fixture under `test/fixtures/lighting/spectrum/` and run `flutter test test/features/lighting`.
