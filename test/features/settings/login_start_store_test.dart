import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:legion_frontend/features/settings/repository/login_start_store.dart';

void main() {
  late Directory home;
  late File entry;
  late Map<String, String> env;

  setUp(() {
    home = Directory.systemTemp.createTempSync('legion-login-');
    entry = File(
      '${home.path}/.config/autostart/io.github.prnice.legion_linux_frontend.desktop',
    );
    env = {'HOME': home.path, 'PATH': home.path};
  });
  tearDown(() => home.deleteSync(recursive: true));

  test('login entry follows the installed command across launches', () {
    Link('${home.path}/legion_frontend')
        .createSync(Platform.resolvedExecutable);
    expect(LoginStartStore(env).load(), isFalse);
    LoginStartStore(env).setEnabled(true);
    final text = entry.readAsStringSync();
    expect(text, contains('Exec=legion_frontend --start-hidden\n'));
    expect(text, contains('TryExec=legion_frontend\n'));
    expect(LoginStartStore(env).load(), isTrue);
    LoginStartStore(env).setEnabled(false);
    expect(entry.existsSync(), isFalse);
  });

  test('the AppImage path is escaped and follows a moved image', () {
    final name = 'Legion "50"%.AppImage';
    final file = Link('${home.path}/$name')
      ..createSync(Platform.resolvedExecutable);
    env['APPIMAGE'] = file.path;
    LoginStartStore(env).setEnabled(true);
    final text = entry.readAsStringSync();
    expect(
      text,
      contains(
        'Exec=env "${home.path}/'
        r'Legion \\"50\\"%%.AppImage" --start-hidden',
      ),
    );
    expect(
      text,
      contains(
        'TryExec=${home.path}/'
        'Legion "50"%.AppImage',
      ),
    );
    env['APPIMAGE'] = file.renameSync('${home.path}/Moved.AppImage').path;
    expect(LoginStartStore(env).load(refreshPath: true), isTrue);
    expect(entry.readAsStringSync(), contains('TryExec=${env['APPIMAGE']}\n'));
  });

  test('explains filenames rejected by desktop login launchers', () {
    for (final name in [
      'Legion=test.AppImage',
      r'Legion\test.AppImage',
      r'Legion$5.AppImage',
      'Legion`test.AppImage',
    ]) {
      final image = Link('${home.path}/$name')
        ..createSync(Platform.resolvedExecutable);
      env['APPIMAGE'] = image.path;
      final store = LoginStartStore(env);
      expect(store.load(), isNull);
      expect(store.unavailableReason, contains('Move the AppImage'));
      expect(entry.existsSync(), isFalse);
    }
  });

  test('honors desktop overrides and preserves an entry created elsewhere', () {
    Link('${home.path}/legion_frontend')
        .createSync(Platform.resolvedExecutable);
    final store = LoginStartStore(env);
    store.setEnabled(true);
    entry.writeAsStringSync('Hidden=true\n', mode: FileMode.append);
    expect(store.load(refreshPath: true), isFalse);
    const custom = '[Desktop Entry]\nType=Application\nExec=custom\n';
    entry.writeAsStringSync(custom);
    expect(store.load(refreshPath: true), isNull);
    expect(() => store.setEnabled(false), throwsStateError);
    expect(entry.readAsStringSync(), custom);
  });

  test(
    'an extracted image or missing installed command disables the switch',
    () {
      expect(LoginStartStore(env).load(), isNull);
      Link('${home.path}/legion_frontend')
          .createSync(Platform.resolvedExecutable);
      env['LEGION_APPIMAGE'] = '1';
      expect(LoginStartStore(env).load(), isNull);
      env['APPIMAGE'] = 'relative.AppImage';
      expect(LoginStartStore(env).load(), isNull);
    },
  );
}
