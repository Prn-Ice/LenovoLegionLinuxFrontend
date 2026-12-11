# Keyboard profiles by power mode

Save named profiles in **Lighting**, then assign them to Quiet, Balanced,
Performance, or Custom in **Automation**. Each mode starts at **Leave unchanged**.
The app applies assignments when it opens and when its observed power mode
changes. Selecting a profile for the current mode also applies it immediately.

Legion watches the Linux platform profile when you assign a keyboard profile.
Switching works while the window is open, minimized, or in the tray. Choosing
**Quit** stops automatic switching and software animations. Static colors and
firmware effects stay on the keyboard.

Profiles use the native Spectrum or OpenRGB backend. On native Spectrum
(`048d:c987`), static per-key layouts and built-in animations run on the
keyboard's calibrated firmware profile (`0xCB`), while software region
animations stream real-time frames in Direct mode (`0xA1`). The app reports
missing profiles, incompatible keyboards, and failed writes instead of treating
them as successful applications. Use **Apply current profile** to retry after
fixing a problem in Lighting. A manual lighting edit remains in place until the
next assigned mode change or explicit profile application.

## Idle lighting

In **Lighting**, turn on **Turn off when idle** and choose a timeout from 30 seconds
to 10 minutes. The setting starts off. Keep Legion running or close it to the
tray. Typing or moving the pointer restores the lighting. Turning off the
setting or choosing **Quit** also restores it. For OpenRGB, apply a color or profile in Legion first so it has a painting to restore.

Legion uses Wayland desktop idle notifications on KDE Plasma and other
compositors that expose `ext_idle_notifier_v1`. On version 1, applications
that keep the desktop awake can delay the timeout. Lighting shows when the
desktop or keyboard lacks support. Native Spectrum lowers the hardware
brightness. OpenRGB keyboards need Direct mode so Legion can send a black
frame. Your saved lighting and named profiles keep their colors. If a power
mode selects a new profile while the keyboard is dark, that profile appears
when activity resumes.

## Time-of-day brightness

In **Lighting**, turn on **Adjust by time of day** under **Brightness** to step
keyboard brightness automatically through the day:

- **Daytime (07:00):** 100%
- **Evening (19:00):** 50%
- **Night (22:00):** 10%

When this schedule is active, power-mode profile changes keep the scheduled
brightness instead of the brightness saved inside the profile. Moving the
brightness slider manually holds your chosen level until the next scheduled
period starts. Scheduled changes respect idle lighting and do not wake a dark
keyboard; the updated level applies when activity resumes. Keep Legion running
or close it to the tray for automatic updates.

## Previous automation settings

We removed the old fan-preset, conservation, rapid-charging, and shell-command
rules. The app ignores their old enabled flags and reads only `keyboardProfiles`.
The next saved assignment replaces the old file with version 2. The app stores
assignments in
`$XDG_CONFIG_HOME/legion_frontend/automation_rules.json`, defaulting to
`~/.config/legion_frontend/automation_rules.json`. Named profile contents remain
in the existing `rgb_lighting` Hive box.

Use **Rapid charge** on the Dashboard to set the charging preference. You can
set it while unplugged. Fast charging starts when you connect external power.
The upstream `legiond` service can switch fan presets.
