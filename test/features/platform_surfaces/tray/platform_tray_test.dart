import 'dart:async';
import 'dart:io';

import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:legion_frontend/features/platform_surfaces/tray/app_window_tray.dart';
import 'package:legion_frontend/features/platform_surfaces/tray/dbus_tray_transport.dart';
import 'package:legion_frontend/features/platform_surfaces/tray/platform_tray.dart';
import 'package:legion_frontend/features/platform_surfaces/tray/tray_menu.dart';

class FakeTransport implements TrayTransport {
  final events = StreamController<bool>.broadcast(sync: true);
  final hosts = StreamController<void>.broadcast(sync: true);
  final registrations = <Completer<void>>[];
  final opened = Completer<void>();
  List<TrayMenuItem> menu = [];
  bool present = false;
  bool hosted = false;
  bool closed = false;
  @override
  Stream<bool> get watcherChanges => events.stream;
  @override
  Stream<void> get hostChanges => hosts.stream;
  @override
  Future<void> open({Future<bool> Function(int id)? onAboutToShow}) async {
    aboutToShow = onAboutToShow;
    return opened.future;
  }
  Future<bool> Function(int id)? aboutToShow;
  @override
  Future<bool> watcherPresent() async => present;
  @override
  Future<bool> hostPresent() async => hosted;
  @override
  Future<void> register() {
    final result = Completer<void>();
    registrations.add(result);
    return result.future;
  }

  @override
  Future<void> updateMenu(List<TrayMenuItem> items) async => menu = items;
  @override
  Future<void> close() async {
    closed = true;
    await events.close();
    await hosts.close();
  }
}

class FakeWatcher extends DBusObject {
  FakeWatcher({this.storeRawService = false})
    : super(DBusObjectPath('/StatusNotifierWatcher'));
  final bool storeRawService;
  final registration = Completer<DBusMethodCall>();
  final items = <String>[];

  @override
  Future<DBusMethodResponse> getProperty(String interface, String name) async {
    if (interface != 'org.kde.StatusNotifierWatcher') {
      return DBusMethodErrorResponse.unknownInterface();
    }
    return switch (name) {
      'IsStatusNotifierHostRegistered' => DBusGetPropertyResponse(
        DBusBoolean(true),
      ),
      'RegisteredStatusNotifierItems' => DBusGetPropertyResponse(
        DBusArray.string(items),
      ),
      _ => DBusMethodErrorResponse.unknownProperty(),
    };
  }

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    if (call.interface == 'org.kde.StatusNotifierWatcher' &&
        call.name == 'RegisterStatusNotifierItem' &&
        call.signature == DBusSignature('s')) {
      final service = call.values.single.asString();
      items.add(storeRawService ? service : '${call.sender}$service');
      registration.complete(call);
      return DBusMethodSuccessResponse();
    }
    return DBusMethodErrorResponse.unknownMethod();
  }
}

void main() {
  test(
    'hidden startup shows the window when no watcher is available',
    () async {
      final transport = FakeTransport()..opened.complete();
      final tray = PlatformTray(transport);
      addTearDown(tray.dispose);
      var showCount = 0;
      var closed = false;
      final windowTray = AppWindowTray(
        tray: tray,
        showWindow: () async => showCount++,
        presentWindow: () async => fail('The menu did not request Open'),
        hideWindow: () async => fail('The app must be able to exit'),
        closeWindow: () async => closed = true,
      );

      await windowTray.start(startHidden: true);
      expect(showCount, 1);
      await windowTray.onWindowClose();
      expect(closed, isTrue);
    },
  );

  test('tray keeps the window reachable through Open and host loss', () async {
    final transport = FakeTransport()..present = true;
    final tray = PlatformTray(transport);
    addTearDown(tray.dispose);
    final operations = <String>[];
    final quit = Completer<bool>();
    late final AppWindowTray windowTray;
    windowTray = AppWindowTray(
      tray: tray,
      showWindow: () async => operations.add('show'),
      presentWindow: () async => operations.add('present'),
      hideWindow: () async => operations.add('hide'),
      closeWindow: () async => quit.complete(true),
    );
    transport.opened.complete();
    final start = windowTray.start(startHidden: true);
    await Future<void>.delayed(Duration.zero);
    transport.registrations.single.complete();
    await tray.changes.firstWhere(
      (state) => state == TrayRegistration.registered,
    );
    expect(operations, isEmpty);
    transport.hosted = true;
    transport.hosts.add(null);
    await start;
    expect(operations, isEmpty);

    transport.menu.firstWhere((item) => item.label == 'Open').onActivate!();
    await Future<void>.delayed(Duration.zero);
    expect(operations, ['present']);
    await windowTray.onWindowClose();
    expect(operations, ['present', 'hide']);

    final lostHost = tray.changes.firstWhere(
      (state) => state == TrayRegistration.registered,
    );
    transport.hosted = false;
    transport.hosts.add(null);
    await lostHost;
    expect(operations, ['present', 'hide', 'show']);

    final restoredHost = tray.changes.firstWhere(
      (state) => state == TrayRegistration.hosted,
    );
    transport.hosted = true;
    transport.hosts.add(null);
    await restoredHost;
    transport.menu.firstWhere((item) => item.label == 'Quit').onActivate!();
    expect(await quit.future, isTrue);
    expect(operations, ['present', 'hide', 'show']);
  });

  test(
    'watcher replacement ignores stale registration and disposal closes',
    () async {
      final transport = FakeTransport();
      final tray = PlatformTray(transport);
      transport.opened.complete();
      await tray.start();
      transport.events.add(true);
      transport.events.add(false);
      transport.events.add(true);
      transport.registrations.first.complete();
      await Future<void>.delayed(Duration.zero);
      expect(tray.state, TrayRegistration.unavailable);
      transport.registrations.last.complete();
      await Future<void>.delayed(Duration.zero);
      expect(tray.state, TrayRegistration.registered);
      await tray.dispose();
      expect(transport.closed, isTrue);
      expect(tray.state, TrayRegistration.disposed);
    },
  );

  test('dispose waits for opening and never registers afterwards', () async {
    final transport = FakeTransport()..present = true;
    final tray = PlatformTray(transport);
    final starting = tray.start();
    final disposing = tray.dispose();
    expect(transport.closed, isFalse);
    transport.opened.complete();
    await starting;
    await disposing;
    expect(transport.registrations, isEmpty);
    expect(transport.closed, isTrue);
  });

  test(
    'requires a host on the bus before the registered tray can hide the window',
    () async {
      final directory = await Directory.systemTemp.createTemp('tray-');
      addTearDown(() => directory.delete(recursive: true));
      final server = DBusServer();
      addTearDown(server.close);
      final address = await server.listenAddress(
        DBusAddress.unix(dir: directory),
      );
      final watcherClient = DBusClient(address);
      addTearDown(watcherClient.close);
      final watcher = FakeWatcher();
      await watcherClient.registerObject(watcher);
      await watcherClient.requestName('org.kde.StatusNotifierWatcher');
      final client = DBusClient(address);
      final tray = PlatformTray(DBusTrayTransport(client: client));
      addTearDown(tray.dispose);
      final registered = tray.changes.firstWhere(
        (state) => state == TrayRegistration.registered,
      );
      await tray.start();
      final call = await watcher.registration.future;
      await registered;
      expect(call.sender, client.uniqueName);
      expect(call.values.single.asString(), '/StatusNotifierItem');

      final host = DBusClient(address);
      addTearDown(host.close);
      final hosted = tray.changes.firstWhere(
        (state) => state == TrayRegistration.hosted,
      );
      await host.requestName('org.kde.StatusNotifierHost-1');
      await hosted;

      final lostHost = tray.changes.firstWhere(
        (state) => state == TrayRegistration.registered,
      );
      await host.releaseName('org.kde.StatusNotifierHost-1');
      await lostHost;
    },
  );

  test('exported menu has native layout and ignores disabled clicks', () async {
    final directory = await Directory.systemTemp.createTemp('tray-');
    addTearDown(() => directory.delete(recursive: true));
    final server = DBusServer();
    addTearDown(server.close);
    final address = await server.listenAddress(
      DBusAddress.unix(dir: directory),
    );
    final client = DBusClient(address);
    final peer = DBusClient(address);
    final transport = DBusTrayTransport(client: client);
    addTearDown(() async {
      await transport.close();
      await peer.close();
    });
    await transport.open();
    var calls = 0;
    await transport.updateMenu([
      TrayMenuItem(id: 1, label: 'Unavailable', onActivate: () => calls++),
      TrayMenuItem(
        id: 2,
        label: 'Mode',
        enabled: true,
        toggleType: TrayMenuToggleType.radio,
        checked: true,
        onActivate: () => calls++,
      ),
    ]);
    final item = DBusRemoteObject(
      peer,
      name: client.uniqueName,
      path: DBusObjectPath('/StatusNotifierItem'),
    );
    expect(
      (await item.getProperty(
        'org.kde.StatusNotifierItem',
        'Menu',
      )).asObjectPath(),
      DBusObjectPath('/MenuBar'),
    );
    final icon = (await item.getProperty(
      'org.kde.StatusNotifierItem',
      'IconName',
    )).asString();
    expect(
      icon,
      endsWith('/data/flutter_assets/assets/branding/legion_app.png'),
    );
    final tooltip = (await item.getProperty(
      'org.kde.StatusNotifierItem',
      'ToolTip',
    )).asStruct();
    expect(tooltip.first.asString(), icon);
    final menu = DBusRemoteObject(
      peer,
      name: client.uniqueName,
      path: DBusObjectPath('/MenuBar'),
    );
    final layout = await menu.callMethod(
      'com.canonical.dbusmenu',
      'GetLayout',
      [DBusInt32(0), DBusInt32(-1), DBusArray.string([])],
    );
    expect(layout.signature, DBusSignature('u(ia{sv}av)'));
    for (final id in [1, 2]) {
      await menu.callMethod('com.canonical.dbusmenu', 'Event', [
        DBusInt32(id),
        DBusString('clicked'),
        DBusVariant(DBusInt32(0)),
        DBusUint32(0),
      ]);
    }
    expect(calls, 1);
  });

  test('recognizes GNOME Shell as host when it owns the watcher and lists /StatusNotifierItem', () async {
    final directory = await Directory.systemTemp.createTemp('tray-');
    addTearDown(() => directory.delete(recursive: true));
    final server = DBusServer();
    addTearDown(server.close);
    final address = await server.listenAddress(
      DBusAddress.unix(dir: directory),
    );
    final gnomeShell = DBusClient(address);
    addTearDown(gnomeShell.close);
    final watcher = FakeWatcher(storeRawService: true);
    await gnomeShell.registerObject(watcher);
    await gnomeShell.requestName('org.gnome.Shell');
    await gnomeShell.requestName('org.kde.StatusNotifierWatcher');

    final client = DBusClient(address);
    final tray = PlatformTray(DBusTrayTransport(client: client));
    addTearDown(tray.dispose);
    final hosted = tray.changes.firstWhere(
      (state) => state == TrayRegistration.hosted,
    );
    await tray.start();
    await watcher.registration.future;
    await hosted;
    expect(tray.state, TrayRegistration.hosted);
  });

  test('does not treat another watcher as hosted merely because GNOME Shell is running', () async {
    final directory = await Directory.systemTemp.createTemp('tray-');
    addTearDown(() => directory.delete(recursive: true));
    final server = DBusServer();
    addTearDown(server.close);
    final address = await server.listenAddress(
      DBusAddress.unix(dir: directory),
    );
    final gnomeShell = DBusClient(address);
    addTearDown(gnomeShell.close);
    await gnomeShell.requestName('org.gnome.Shell');

    final watcherClient = DBusClient(address);
    addTearDown(watcherClient.close);
    final watcher = FakeWatcher();
    await watcherClient.registerObject(watcher);
    await watcherClient.requestName('org.kde.StatusNotifierWatcher');

    final client = DBusClient(address);
    final tray = PlatformTray(DBusTrayTransport(client: client));
    addTearDown(tray.dispose);
    final registered = tray.changes.firstWhere(
      (state) => state == TrayRegistration.registered,
    );
    await tray.start();
    await watcher.registration.future;
    await registered;
    expect(tray.state, TrayRegistration.registered);
  });

  test(
    'exports separators, submenus, radio toggles, and omits unknown check states',
    () async {
      final directory = await Directory.systemTemp.createTemp('tray-');
      addTearDown(() => directory.delete(recursive: true));
      final server = DBusServer();
      addTearDown(server.close);
      final address = await server.listenAddress(
        DBusAddress.unix(dir: directory),
      );
      final client = DBusClient(address);
      final peer = DBusClient(address);
      final transport = DBusTrayTransport(client: client);
      addTearDown(() async {
        await transport.close();
        await peer.close();
      });
      await transport.open();
      var separatorClicks = 0;
      await transport.updateMenu([
        TrayMenuItem(
          id: 10,
          label: 'Power mode',
          enabled: true,
          children: [
            TrayMenuItem(
              id: 100,
              label: 'Balanced',
              enabled: true,
              toggleType: TrayMenuToggleType.radio,
              checked: true,
            ),
            TrayMenuItem(
              id: 101,
              label: 'Quiet',
              enabled: true,
              toggleType: TrayMenuToggleType.radio,
              checked: false,
            ),
            TrayMenuItem(
              id: 102,
              label: 'Unknown',
              enabled: true,
              toggleType: TrayMenuToggleType.radio,
            ),
          ],
        ),
        TrayMenuItem(id: 30, label: '', isSeparator: true, onActivate: () {
          separatorClicks++;
        }),
        const TrayMenuItem.separator(id: 31),
      ]);

      final menu = DBusRemoteObject(
        peer,
        name: client.uniqueName,
        path: DBusObjectPath('/MenuBar'),
      );
      final layout = await menu.callMethod(
        'com.canonical.dbusmenu',
        'GetLayout',
        [DBusInt32(0), DBusInt32(-1), DBusArray.string([])],
      );
      final root = layout.returnValues[1].asStruct();
      final topChildren = root[2].asArray();

      final submenu = topChildren.elementAt(0).asVariant().asStruct();
      final submenuProps = submenu[1].asStringVariantDict();
      expect(submenuProps['children-display']?.asString(), 'submenu');
      final radioChildren = submenu[2].asArray();
      final balancedProps = radioChildren
          .elementAt(0)
          .asVariant()
          .asStruct()[1]
          .asStringVariantDict();
      expect(balancedProps['toggle-type']?.asString(), 'radio');
      expect(balancedProps['toggle-state']?.asInt32(), 1);
      final quietProps = radioChildren
          .elementAt(1)
          .asVariant()
          .asStruct()[1]
          .asStringVariantDict();
      expect(quietProps['toggle-type']?.asString(), 'radio');
      expect(quietProps['toggle-state']?.asInt32(), 0);
      final unknownProps = radioChildren
          .elementAt(2)
          .asVariant()
          .asStruct()[1]
          .asStringVariantDict();
      expect(unknownProps.containsKey('toggle-type'), isFalse);
      expect(unknownProps.containsKey('toggle-state'), isFalse);

      final separatorProps = topChildren
          .elementAt(2)
          .asVariant()
          .asStruct()[1]
          .asStringVariantDict();
      expect(separatorProps['type']?.asString(), 'separator');

      final group = await menu.callMethod(
        'com.canonical.dbusmenu',
        'GetGroupProperties',
        [
          DBusArray.int32([31]),
          DBusArray.string(['type']),
        ],
      );
      final groupEntry = group.returnValues.single.asArray().single.asStruct();
      expect(
        groupEntry[1].asStringVariantDict()['type']?.asString(),
        'separator',
      );

      await menu.callMethod('com.canonical.dbusmenu', 'Event', [
        DBusInt32(30),
        DBusString('clicked'),
        DBusVariant(DBusInt32(0)),
        DBusUint32(0),
      ]);
      expect(separatorClicks, 0);
    },
  );

  test(
    'AboutToShow invokes callback, validates IDs, and handles errors',
    () async {
      final directory = await Directory.systemTemp.createTemp('tray-');
      addTearDown(() => directory.delete(recursive: true));
      final server = DBusServer();
      addTearDown(server.close);
      final address = await server.listenAddress(
        DBusAddress.unix(dir: directory),
      );
      final client = DBusClient(address);
      final peer = DBusClient(address);
      final transport = DBusTrayTransport(client: client);
      addTearDown(() async {
        await transport.close();
        await peer.close();
      });

      final seenIds = <int>[];
      var response = true;
      var shouldThrow = false;
      await transport.open(
        onAboutToShow: (id) async {
          seenIds.add(id);
          if (shouldThrow) throw StateError('refresh failed');
          return response;
        },
      );
      await transport.updateMenu([
        TrayMenuItem(id: 1, label: 'Open', enabled: true),
      ]);

      final menu = DBusRemoteObject(
        peer,
        name: client.uniqueName,
        path: DBusObjectPath('/MenuBar'),
      );

      final updated = await menu.callMethod(
        'com.canonical.dbusmenu',
        'AboutToShow',
        [DBusInt32(0)],
      );
      expect(updated.returnValues.single.asBoolean(), isTrue);

      response = false;
      final unchanged = await menu.callMethod(
        'com.canonical.dbusmenu',
        'AboutToShow',
        [DBusInt32(1)],
      );
      expect(unchanged.returnValues.single.asBoolean(), isFalse);

      shouldThrow = true;
      final errored = await menu.callMethod(
        'com.canonical.dbusmenu',
        'AboutToShow',
        [DBusInt32(0)],
      );
      expect(errored.returnValues.single.asBoolean(), isFalse);

      expect(
        () => menu.callMethod('com.canonical.dbusmenu', 'AboutToShow', [
          DBusInt32(999),
        ]),
        throwsA(isA<DBusMethodResponseException>()),
      );
      expect(seenIds, [0, 1, 0]);
    },
  );

  test(
    'emits ItemsPropertiesUpdated for toggle changes, removals, and LayoutUpdated for structure changes',
    () async {
      final directory = await Directory.systemTemp.createTemp('tray-');
      addTearDown(() => directory.delete(recursive: true));
      final server = DBusServer();
      addTearDown(server.close);
      final address = await server.listenAddress(
        DBusAddress.unix(dir: directory),
      );
      final client = DBusClient(address);
      final peer = DBusClient(address);
      final transport = DBusTrayTransport(client: client);
      addTearDown(() async {
        await transport.close();
        await peer.close();
      });

      await transport.open();
      final signals = <DBusSignal>[];
      final signalSub = DBusSignalStream(
        peer,
        sender: client.uniqueName,
        path: DBusObjectPath('/MenuBar'),
        interface: 'com.canonical.dbusmenu',
      ).listen(signals.add);
      addTearDown(signalSub.cancel);
      List<TrayMenuItem> buildMenu({
        required bool? quietChecked,
        required bool balancedChecked,
        required bool conservationChecked,
        bool includeExtra = false,
      }) => [
        TrayMenuItem(
          id: 10,
          label: 'Power mode',
          enabled: true,
          children: [
            TrayMenuItem(
              id: 100,
              label: 'Quiet',
              enabled: true,
              toggleType: TrayMenuToggleType.radio,
              checked: quietChecked,
            ),
            TrayMenuItem(
              id: 101,
              label: 'Balanced',
              enabled: true,
              toggleType: TrayMenuToggleType.radio,
              checked: balancedChecked,
            ),
          ],
        ),
        TrayMenuItem(
          id: 20,
          label: 'Battery conservation',
          enabled: true,
          toggleType: TrayMenuToggleType.checkmark,
          checked: conservationChecked,
        ),
        if (includeExtra) TrayMenuItem(id: 99, label: 'Extra', enabled: true),
      ];

      await transport.updateMenu(
        buildMenu(
          quietChecked: true,
          balancedChecked: false,
          conservationChecked: false,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      signals.clear();

      // Updating an identical menu emits no signals.
      await transport.updateMenu(
        buildMenu(
          quietChecked: true,
          balancedChecked: false,
          conservationChecked: false,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(signals, isEmpty);

      // Flipping toggle states emits ItemsPropertiesUpdated without LayoutUpdated.
      await transport.updateMenu(
        buildMenu(
          quietChecked: false,
          balancedChecked: true,
          conservationChecked: true,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(signals.map((s) => s.name), ['ItemsPropertiesUpdated']);
      final updated = signals.single.values[0]
          .asArray()
          .map((e) => e.asStruct())
          .toList();
      final updatedById = {
        for (final entry in updated)
          entry[0].asInt32(): entry[1].asStringVariantDict(),
      };
      expect(updatedById[100]?['toggle-type']?.asString(), 'radio');
      expect(updatedById[100]?['toggle-state']?.asInt32(), 0);
      expect(updatedById[101]?['toggle-type']?.asString(), 'radio');
      expect(updatedById[101]?['toggle-state']?.asInt32(), 1);
      expect(updatedById[20]?['toggle-type']?.asString(), 'checkmark');
      expect(updatedById[20]?['toggle-state']?.asInt32(), 1);
      expect(signals.single.values[1].asArray(), isEmpty);
      signals.clear();

      // Clearing checked removes toggle-type and toggle-state.
      await transport.updateMenu(
        buildMenu(
          quietChecked: null,
          balancedChecked: true,
          conservationChecked: true,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(signals.map((s) => s.name), ['ItemsPropertiesUpdated']);
      final removed = signals.single.values[1]
          .asArray()
          .map((e) => e.asStruct())
          .toList();
      expect(removed.single[0].asInt32(), 100);
      expect(
        removed.single[1].asStringArray().toSet(),
        {'toggle-type', 'toggle-state'},
      );
      signals.clear();

      // Adding an item emits LayoutUpdated (plus ItemsPropertiesUpdated for changes).
      await transport.updateMenu(
        buildMenu(
          quietChecked: false,
          balancedChecked: true,
          conservationChecked: true,
          includeExtra: true,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(
        signals.map((s) => s.name),
        ['ItemsPropertiesUpdated', 'LayoutUpdated'],
      );
    },
  );

  test('Event accepts root ID 0 opened and closed events', () async {
    final directory = await Directory.systemTemp.createTemp('tray-');
    addTearDown(() => directory.delete(recursive: true));
    final server = DBusServer();
    addTearDown(server.close);
    final address = await server.listenAddress(
      DBusAddress.unix(dir: directory),
    );
    final client = DBusClient(address);
    final peer = DBusClient(address);
    final transport = DBusTrayTransport(client: client);
    addTearDown(() async {
      await transport.close();
      await peer.close();
    });
    await transport.open();
    final menu = DBusRemoteObject(
      peer,
      name: client.uniqueName,
      path: DBusObjectPath('/MenuBar'),
    );
    for (final eventId in ['opened', 'closed']) {
      await menu.callMethod('com.canonical.dbusmenu', 'Event', [
        DBusInt32(0),
        DBusString(eventId),
        DBusVariant(DBusInt32(0)),
        DBusUint32(0),
      ]);
    }
  });
}
