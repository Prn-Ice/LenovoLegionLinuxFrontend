# Community backlog

Last reviewed: **2026-12-05**, against current code, automated checks, and
daily use via the NixOS module (plus AppImage testing) on the project owner's
**Legion Slim 7 16APH8 (82Y4, BIOS M1CN48WW)**. This is a manually maintained
summary of open work, not a release schedule or a promise that every item will
ship. Update it when priorities, feature readiness, or hardware evidence change.

For verified features, see [feature readiness](README.md#features-and-readiness).
Some features remain unverified on the `82Y4` test device; other models and BIOS
versions are untested. Automated tests and synthetic hardware samples do not
establish real-device support.

## In progress

- **Hibernate and sleep reliability:** finish one more post-hibernate graphics
  recovery test on the test device, validate suspend-to-hibernate on newer
  systemd, and investigate remaining MediaTek Wi-Fi restore timeouts, NVIDIA
  firmware-query errors, and legitimate Hybrid clients rejected after hibernation.
- **Graphics switching edge cases:** live iGPU-only switching and next-boot
  iGPU-only setup work on the test device's internal Wayland display across
  NixOS, Debian, and AppImage packaging. Complete external-display, X11, and
  BIOS recovery checks. Hybrid Auto remains hidden as a desktop action because
  unplugging AC can detach the GPU while applications still use it.
- **Fan curve write validation:** read-only speed-only Custom speed steps passed
  on Kernel `7.3.4` (`baafe12`). Safe curve writes, readback, and restoration on
  `M1CN` still depend on driver qualification (`allow_unvalidated_fancurve`
  remains off); full-curve editing needs verification on a model with writable
  curves.
- **Release packaging follow-ups:** Nix (package and NixOS module), Debian
  `.deb`, and AppImage with the bundled session-scoped helper
  ([control-helper architecture](docs/architecture/control-helper.md)) ship in
  alpha prereleases and pass VM acceptance. Remaining work: test `.deb`
  installation on real Debian or Ubuntu hardware, verify exact upstream AppImage
  runtime Alpine revisions, and track the deferred shutdown and startup-storage
  issues ([release notes and open items](docs/releases.md)).

## Next work

- **Safe power defaults:** Kernel `7.3.4` (`baafe12`) exposed per-mode CPU
  PL1/PL2 defaults and readable `gpu_ppab_powerlimit` (`20` W), but complete
  firmware-backed defaults for every limit remain unresolved before offering
  restoration.
- **Desktop OSD and notifications:** the tray, **Start at login**, and tray
  quick actions (power mode, battery conservation, and rapid charging) are
  connected; quick actions need a live desktop click-through check. Connect the
  existing on-screen display (OSD) and desktop notification components
  ([desktop integrations](docs/platform-surfaces.md)) to confirmed app state and
  saved preferences.
- **Boot logo hardware verification:** record applying a boot logo, restoring
  the original image, and checking the next boot on real hardware.
- **Remaining native Linux app tests:** Dashboard, Power, Fans, Battery,
  Lighting, Automation, Settings/Diagnostics, and restart persistence are covered
  ([native coverage matrix](docs/native-journey-coverage.md)); extend safe
  automated coverage to GPU write flows where practical.

## Further backlog

- Make GPU process and PCI actions safe in the privileged control helper before
  enabling them; reject changed targets rather than acting on stale process
  lists.
- Polish keyboard automation layout and verify guidance contrast in light mode;
  retire legacy manual accent preferences.
- Record additional model/BIOS and keyboard evidence, including ISO and JIS
  layouts and separate reading and writing results. Do not infer support from a
  similar model name.
- Finish release-source provenance records, recheck blocked dependency upgrades,
  and resolve vendor-logo/reference-image permissions.
- Verify the PipeWire logout crash fix after upgrading past PipeWire `1.6.9`;
  analysis traced the crash to an upstream X11-bell bug fixed in `1.6.10`
  ([PipeWire logout crash](docs/architecture/pipewire-logout-crash.md)).

## Help test another device

Open a [GitHub issue](https://github.com/Prn-Ice/LenovoLegionLinuxFrontend/issues)
with your model, BIOS, kernel, driver/CLI versions, and what you actually tested.
The [model-support guide](docs/model-support.md) explains how to copy a read-only
diagnostic report and remove personal information. Report readings separately
from changes you applied and checked on the hardware. A diagnostic report alone
does not verify writes; you do not need to perform risky changes to contribute.
