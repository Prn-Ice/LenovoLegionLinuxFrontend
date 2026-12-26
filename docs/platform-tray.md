# Desktop tray

Select **Settings → Startup → Start at login** to launch Legion when you sign
in. The setting starts off. On a desktop with a tray, login starts the app with
its window hidden. A manual launch opens the window, including when Legion is
already running.

The tray shows the Legion icon and provides quick actions alongside window
controls:

- **Power mode** submenu lists the laptop's available modes as radio options.
  On battery, **Custom** and **Extreme** stay disabled and show
  `(AC required)`.
- **Battery conservation** and **Rapid charging** appear as checkmarks when
  the laptop exposes those controls.
- **Open** shows and focuses the window.
- **Quit** exits the app and ends its privileged control session.

When hardware state is unavailable, the menu omits quick actions and shows
**Open** and **Quit**. An unknown power mode or charging value leaves its menu
check unset rather than guessing.

Opening the tray menu or the **Power mode** submenu refreshes power and battery
readings on demand, so changes made with `Fn+Q` appear even while the window is
hidden. No periodic polling runs while hidden.

Selecting a quick action sends the request through the existing Power Profiles
Daemon or Polkit control-helper path and waits for readback confirmation. If a
tray action fails, Legion opens the main window on the matching page so the
error dialog can explain what happened.

The desktop may put the tray icon in its overflow menu.

Closing the window hides it while the tray is available. Minimize uses the
desktop's normal taskbar behavior. If the tray disappears while Legion is
hidden, the window opens. On a desktop without a tray, startup shows the
window and Close exits the app.

## Login entry

Settings manages an XDG desktop entry in the user's autostart directory.
The installed package starts through `legion_frontend` on the desktop's PATH,
so upgrades use the current package. An AppImage starts from its executable
file. After moving it, open it once to update the login entry. Turning the
setting off removes the entry that Legion created.

## Desktop integration

Legion exports a StatusNotifierItem at `/StatusNotifierItem` and its menu at
`/MenuBar` on the session bus. Before hiding the window, it checks that the
watcher lists the item, reports a host, and that a host owns a bus name (or
that GNOME Shell owns the watcher directly). The desktop controls icon placement
and visibility.

The menu uses the [Status Notifier Item specification](https://specifications.freedesktop.org/status-notifier-item/latest-single)
and the [DBusMenu interface](https://github.com/Alexays/Waybar/blob/master/protocol/dbus-menu.xml).
