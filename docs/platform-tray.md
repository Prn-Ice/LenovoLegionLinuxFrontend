# Desktop tray

Select **Settings → Startup → Start at login** to launch Legion when you sign
in. The setting starts off. On a desktop with a tray, login starts the app with
its window hidden. A manual launch opens the window, including when Legion is
already running.

The tray shows the Legion icon and has two menu items. **Open**
shows the window. **Quit** exits the app and ends its privileged control
session. The desktop may put the icon in its overflow menu.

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
