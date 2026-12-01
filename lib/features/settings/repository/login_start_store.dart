import 'dart:io';

/// The desktop reads this entry when the user signs in.
class LoginStartStore {
  LoginStartStore(this._environment);

  final Map<String, String> _environment;
  static const _marker = 'X-Legion-StartAtLogin=true';
  static final _unsupported = RegExp(r'[\x00-\x1f=$`\\]');

  File? get _entry {
    var config = _environment['XDG_CONFIG_HOME'];
    if (config == null || !config.startsWith('/')) {
      final home = _environment['HOME'];
      if (home == null || !home.startsWith('/')) return null;
      config = '$home/.config';
    }
    return File(
      '$config/autostart/io.github.prnice.legion_linux_frontend.desktop',
    );
  }

  String? get _command {
    final image = _environment['APPIMAGE'];
    if (image != null || _environment['LEGION_APPIMAGE'] == '1') {
      if (image == null ||
          !image.startsWith('/') ||
          _unsupported.hasMatch(image) ||
          !_executable(image)) {
        return null;
      }
      return image;
    }
    for (final directory in (_environment['PATH'] ?? '').split(':')) {
      if (directory.startsWith('/') &&
          _executable('$directory/legion_frontend')) {
        return 'legion_frontend';
      }
    }
    return null;
  }

  String get unavailableReason {
    final image = _environment['APPIMAGE'];
    if (_entry == null) {
      return 'Set a home or configuration directory for this user.';
    }
    if (image != null && _unsupported.hasMatch(image)) {
      return 'Move the AppImage to a simpler path, such as ~/Applications/Legion.AppImage, then open it again.';
    }
    if (_command == null) {
      return 'Install legion_frontend on your PATH or open the executable AppImage.';
    }
    return 'Manage your existing login entry in the desktop’s startup settings.';
  }

  static bool _executable(String path) {
    final stat = FileStat.statSync(path);
    return stat.type == FileSystemEntityType.file && stat.mode & 0x49 != 0;
  }

  /// A moved AppImage repairs its enabled entry the next time it opens.
  bool? load({bool refreshPath = false}) {
    final entry = _entry;
    final command = _command;
    if (entry == null || command == null) return null;
    if (!entry.existsSync()) return false;
    final contents = entry.readAsStringSync();
    final lines = contents.split('\n');
    if (!lines.contains(_marker)) return null;
    if (lines.contains('Hidden=true') ||
        lines.contains('X-GNOME-Autostart-enabled=false')) {
      return false;
    }
    if (refreshPath) {
      final exec = _execLine(command);
      if (!lines.contains(exec) || !lines.contains('TryExec=$command')) {
        _write(entry, _desktopEntry(command));
      }
    }
    return true;
  }

  bool setEnabled(bool enabled) {
    final entry = _entry;
    final command = _command;
    if (entry == null || command == null || load() == null) {
      throw StateError(unavailableReason);
    }
    if (enabled) {
      _write(entry, _desktopEntry(command));
    } else if (entry.existsSync()) {
      entry.deleteSync();
    }
    return enabled;
  }

  String _execLine(String command) {
    if (!command.startsWith('/')) return 'Exec=$command --start-hidden';
    // systemd accepts quotes in arguments to env when it builds the login unit.
    // The desktop unescapes string values before parsing Exec arguments.
    final quoted = command.replaceAll('"', r'\\"').replaceAll('%', '%%');
    return 'Exec=env "$quoted" --start-hidden';
  }

  String _desktopEntry(String command) =>
      '[Desktop Entry]\n'
      'Type=Application\nName=Lenovo Legion Linux\n'
      '${_execLine(command)}\nTryExec=$command\n'
      'X-GNOME-Autostart-enabled=true\n$_marker\n';

  void _write(File entry, String contents) {
    entry.parent.createSync(recursive: true);
    final temp = entry.parent.createTempSync('.legion-');
    try {
      File('${temp.path}/entry').writeAsStringSync(contents, flush: true);
      File('${temp.path}/entry').renameSync(entry.path);
    } finally {
      temp.deleteSync(recursive: true);
    }
  }
}
