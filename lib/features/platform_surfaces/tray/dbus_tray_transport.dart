import 'dart:async';
import 'dart:io';

import 'package:dbus/dbus.dart';

import 'platform_tray.dart';
import 'tray_menu.dart';

const _watcher = 'org.kde.StatusNotifierWatcher';
const _itemInterface = 'org.kde.StatusNotifierItem';
const _menuInterface = 'com.canonical.dbusmenu';

/// Owns a dedicated session-bus connection. One instance is used per tray.
class DBusTrayTransport implements TrayTransport {
  DBusTrayTransport({DBusClient? client})
    : _client = client ?? DBusClient.session();

  final DBusClient _client;
  final _item = _StatusItem();
  final _menu = _Menu();
  StreamSubscription<DBusNameOwnerChangedEvent>? _subscription;
  StreamSubscription<DBusSignal>? _hostSubscription;
  final _changes = StreamController<bool>.broadcast();
  final _hostChanges = StreamController<void>.broadcast();
  bool _closed = false;

  @override
  Stream<bool> get watcherChanges => _changes.stream;

  @override
  Stream<void> get hostChanges => _hostChanges.stream;

  DBusRemoteObject get _watcherObject => DBusRemoteObject(
    _client,
    name: _watcher,
    path: DBusObjectPath('/StatusNotifierWatcher'),
  );

  @override
  Future<void> open({Future<bool> Function(int id)? onAboutToShow}) async {
    _menu.onAboutToShow = onAboutToShow;
    _subscription = _client.nameOwnerChanged.listen(
      (event) {
        if (_closed) return;
        if (event.name == _watcher) {
          _changes.add(event.newOwner != null);
        } else if (_isHostName(event.name)) {
          _hostChanges.add(null);
        }
      },
      onError: (Object error, StackTrace stack) {
        if (!_closed) _changes.addError(error, stack);
      },
    );
    _hostSubscription =
        DBusSignalStream(
          _client,
          sender: _watcher,
          path: _watcherObject.path,
          interface: _watcher,
        ).listen(
          (signal) {
            if (!_closed &&
                (signal.name == 'StatusNotifierHostRegistered' ||
                    signal.name == 'StatusNotifierHostUnregistered' ||
                    signal.name == 'StatusNotifierItemRegistered' ||
                    signal.name == 'StatusNotifierItemUnregistered')) {
              _hostChanges.add(null);
            }
          },
          onError: (Object error, StackTrace stack) {
            if (!_closed) _changes.addError(error, stack);
          },
        );
    await _client.registerObject(_item);
    await _client.registerObject(_menu);
    _menu.registered = true;
  }

  @override
  Future<bool> watcherPresent() => _client.nameHasOwner(_watcher);

  @override
  Future<bool> hostPresent() async {
    final registered = await _watcherObject.getProperty(
      _watcher,
      'IsStatusNotifierHostRegistered',
      signature: DBusSignature('b'),
    );
    if (!registered.asBoolean()) return false;

    // Plasma's watcher reports true even while the tray process is absent.
    // GNOME's AppIndicator extension hosts the tray inside gnome-shell itself.
    final hasHostName = (await _client.listNames()).any(_isHostName);
    if (!hasHostName && !(await _isGnomeShellWatcher())) {
      return false;
    }

    final items = await _watcherObject.getProperty(
      _watcher,
      'RegisteredStatusNotifierItems',
      signature: DBusSignature('as'),
    );
    final registeredItems = items.asStringArray().toSet();
    return registeredItems.contains(
          '${_client.uniqueName}/StatusNotifierItem',
        ) ||
        registeredItems.contains('/StatusNotifierItem');
  }

  Future<bool> _isGnomeShellWatcher() async {
    final watcherOwner = await _client.getNameOwner(_watcher);
    if (watcherOwner == null) return false;
    final shellOwner = await _client.getNameOwner('org.gnome.Shell');
    return watcherOwner == shellOwner;
  }

  bool _isHostName(String name) =>
      name.startsWith('org.kde.StatusNotifierHost-') ||
      name.startsWith('org.freedesktop.StatusNotifierHost-');

  @override
  Future<void> register() async {
    // The object path form registers the caller's unique bus name.
    await _watcherObject.callMethod(_watcher, 'RegisterStatusNotifierItem', [
      DBusString('/StatusNotifierItem'),
    ], noAutoStart: true);
  }

  @override
  Future<void> updateMenu(List<TrayMenuItem> items) => _menu.update(items);

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _subscription?.cancel();
    await _hostSubscription?.cancel();
    _menu.onAboutToShow = null;
    _menu.registered = false;
    await _client.close();
    await _changes.close();
    await _hostChanges.close();
  }
}

class _StatusItem extends DBusObject {
  _StatusItem() : super(DBusObjectPath('/StatusNotifierItem'));

  // A standalone launch can use the bundled icon before the app is installed.
  final String _iconPath = File(Platform.resolvedExecutable).parent.uri
      .resolve('data/flutter_assets/assets/branding/legion_app.png')
      .toFilePath();

  Map<String, DBusValue> get properties => {
    'Category': DBusString('Hardware'),
    'Id': DBusString('legion-frontend'),
    'Title': DBusString('Legion'),
    'Status': DBusString('Active'),
    'WindowId': DBusUint32(0),
    'IconName': DBusString(_iconPath),
    'IconPixmap': DBusArray(DBusSignature('(iiay)')),
    'OverlayIconName': DBusString(''),
    'OverlayIconPixmap': DBusArray(DBusSignature('(iiay)')),
    'AttentionIconName': DBusString(''),
    'AttentionIconPixmap': DBusArray(DBusSignature('(iiay)')),
    'AttentionMovieName': DBusString(''),
    'ToolTip': DBusStruct([
      DBusString(_iconPath),
      DBusArray(DBusSignature('(iiay)')),
      DBusString('Legion'),
      DBusString(''),
    ]),
    'ItemIsMenu': DBusBoolean(true),
    'Menu': DBusObjectPath('/MenuBar'),
  };

  @override
  Future<DBusMethodResponse> getProperty(String interface, String name) async {
    if (interface != _itemInterface) {
      return DBusMethodErrorResponse.unknownInterface();
    }
    final value = properties[name];
    return value == null
        ? DBusMethodErrorResponse.unknownProperty()
        : DBusGetPropertyResponse(value);
  }

  @override
  Future<DBusMethodResponse> getAllProperties(String interface) async =>
      interface == _itemInterface
      ? DBusGetAllPropertiesResponse(properties)
      : DBusMethodErrorResponse.unknownInterface();
}

class _Menu extends DBusObject {
  _Menu() : super(DBusObjectPath('/MenuBar'));

  List<TrayMenuItem> _items = [
    TrayMenuItem(id: 1, label: 'Status unavailable'),
  ];
  Future<bool> Function(int id)? onAboutToShow;
  bool registered = false;
  int _revision = 0;

  String _structureKey(List<TrayMenuItem> items) => items
      .map((item) => '${item.id}:[${_structureKey(item.children)}]')
      .join(',');

  Map<int, Map<String, DBusValue>> _collectProperties(List<TrayMenuItem> items) {
    final result = <int, Map<String, DBusValue>>{};
    void visit(List<TrayMenuItem> entries) {
      for (final item in entries) {
        result[item.id] = itemProperties(item, const []);
        visit(item.children);
      }
    }

    visit(items);
    return result;
  }

  Future<void> update(List<TrayMenuItem> items) async {
    final ids = <int>{0};
    void validate(List<TrayMenuItem> entries) {
      for (final item in entries) {
        if (!ids.add(item.id) || item.id < 1) {
          throw ArgumentError('Menu IDs must be unique positive integers');
        }
        validate(item.children);
      }
    }

    validate(items);
    final previousStructure = _structureKey(_items);
    final previousProps = _collectProperties(_items);
    final nextStructure = _structureKey(items);
    final nextProps = _collectProperties(items);
    final structureChanged = previousStructure != nextStructure;

    final updatedEntries = <DBusValue>[];
    final removedEntries = <DBusValue>[];
    for (final entry in nextProps.entries) {
      final id = entry.key;
      final prevMap = previousProps[id];
      if (prevMap == null) continue;
      final nextMap = entry.value;
      final changed = <String, DBusValue>{};
      for (final prop in nextMap.entries) {
        if (!prevMap.containsKey(prop.key) ||
            prevMap[prop.key] != prop.value) {
          changed[prop.key] = prop.value;
        }
      }
      // Keep toggle-type alongside toggle-state so desktop hosts always
      // know which indicator (radio dot vs checkmark) to redraw.
      if (changed.containsKey('toggle-state') &&
          nextMap.containsKey('toggle-type')) {
        changed['toggle-type'] = nextMap['toggle-type']!;
      }
      final removed = <String>[
        for (final key in prevMap.keys)
          if (!nextMap.containsKey(key)) key,
      ];
      if (changed.isNotEmpty) {
        updatedEntries.add(
          DBusStruct([DBusInt32(id), DBusDict.stringVariant(changed)]),
        );
      }
      if (removed.isNotEmpty) {
        removedEntries.add(
          DBusStruct([DBusInt32(id), DBusArray.string(removed)]),
        );
      }
    }

    _items = List.unmodifiable(items);
    if (!structureChanged &&
        updatedEntries.isEmpty &&
        removedEntries.isEmpty) {
      return;
    }

    _revision = (_revision + 1) & 0xffffffff;
    if (!registered) return;
    if (updatedEntries.isNotEmpty || removedEntries.isNotEmpty) {
      await emitSignal(_menuInterface, 'ItemsPropertiesUpdated', [
        DBusArray(DBusSignature('(ia{sv})'), updatedEntries),
        DBusArray(DBusSignature('(ias)'), removedEntries),
      ]);
    }
    if (structureChanged) {
      await emitSignal(_menuInterface, 'LayoutUpdated', [
        DBusUint32(_revision),
        DBusInt32(0),
      ]);
    }
  }

  TrayMenuItem? find(int id, [List<TrayMenuItem>? entries]) {
    for (final item in entries ?? _items) {
      if (item.id == id) return item;
      final child = find(id, item.children);
      if (child != null) return child;
    }
    return null;
  }

  Map<String, DBusValue> itemProperties(TrayMenuItem item, List<String> names) {
    final values = item.isSeparator
        ? <String, DBusValue>{'type': DBusString('separator')}
        : <String, DBusValue>{
            'label': DBusString(item.label),
            'enabled': DBusBoolean(item.enabled),
            if (item.children.isNotEmpty)
              'children-display': DBusString('submenu'),
            if (item.toggleType != null && item.checked != null)
              'toggle-type': DBusString(item.toggleType!.wireValue),
            if (item.toggleType != null && item.checked != null)
              'toggle-state': DBusInt32(item.checked! ? 1 : 0),
          };
    if (names.isEmpty) return values;
    return Map.fromEntries(
      values.entries.where((entry) => names.contains(entry.key)),
    );
  }

  DBusStruct layout(int id, int depth, List<String> names) {
    final item = id == 0 ? null : find(id);
    final children = item?.children ?? _items;
    return DBusStruct([
      DBusInt32(id),
      DBusDict.stringVariant(item == null ? {} : itemProperties(item, names)),
      DBusArray(
        DBusSignature('v'),
        depth == 0
            ? []
            : children.map(
                (child) => DBusVariant(
                  layout(child.id, depth < 0 ? -1 : depth - 1, names),
                ),
              ),
      ),
    ]);
  }

  @override
  Future<DBusMethodResponse> getProperty(String interface, String name) async {
    if (interface != _menuInterface) {
      return DBusMethodErrorResponse.unknownInterface();
    }
    final value = {
      'Version': DBusUint32(3),
      'TextDirection': DBusString('ltr'),
      'Status': DBusString('normal'),
      'IconThemePath': DBusArray.string([]),
    }[name];
    return value == null
        ? DBusMethodErrorResponse.unknownProperty()
        : DBusGetPropertyResponse(value);
  }

  @override
  Future<DBusMethodResponse> getAllProperties(String interface) async {
    if (interface != _menuInterface) {
      return DBusMethodErrorResponse.unknownInterface();
    }
    return DBusGetAllPropertiesResponse({
      'Version': DBusUint32(3),
      'TextDirection': DBusString('ltr'),
      'Status': DBusString('normal'),
      'IconThemePath': DBusArray.string([]),
    });
  }

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    if (call.interface != _menuInterface) {
      return DBusMethodErrorResponse.unknownInterface();
    }
    if (call.name == 'GetLayout' && call.signature == DBusSignature('iias')) {
      final id = call.values[0].asInt32();
      if (id != 0 && find(id) == null) {
        return DBusMethodErrorResponse.invalidArgs();
      }
      return DBusMethodSuccessResponse([
        DBusUint32(_revision),
        layout(
          id,
          call.values[1].asInt32(),
          call.values[2].asStringArray().toList(),
        ),
      ]);
    }
    if (call.name == 'Event' && call.signature == DBusSignature('isvu')) {
      final id = call.values[0].asInt32();
      if (id == 0) return DBusMethodSuccessResponse();
      final item = find(id);
      if (item == null) return DBusMethodErrorResponse.invalidArgs();
      if (call.values[1].asString() == 'clicked' && item.enabled) {
        item.onActivate?.call();
      }
      return DBusMethodSuccessResponse();
    }
    if (call.name == 'GetGroupProperties' &&
        call.signature == DBusSignature('aias')) {
      final names = call.values[1].asStringArray().toList();
      final values = <DBusValue>[];
      for (final id in call.values[0].asInt32Array()) {
        final item = find(id);
        if (item != null) {
          values.add(
            DBusStruct([
              DBusInt32(id),
              DBusDict.stringVariant(itemProperties(item, names)),
            ]),
          );
        } else if (id == 0) {
          values.add(DBusStruct([DBusInt32(0), DBusDict.stringVariant({})]));
        }
      }
      return DBusMethodSuccessResponse([
        DBusArray(DBusSignature('(ia{sv})'), values),
      ]);
    }
    if (call.name == 'GetProperty' && call.signature == DBusSignature('is')) {
      final item = find(call.values[0].asInt32());
      final name = call.values[1].asString();
      final value = item == null ? null : itemProperties(item, [name])[name];
      if (value == null) return DBusMethodErrorResponse.invalidArgs();
      return DBusMethodSuccessResponse([DBusVariant(value)]);
    }
    if (call.name == 'AboutToShow' && call.signature == DBusSignature('i')) {
      final id = call.values[0].asInt32();
      if (id != 0 && find(id) == null) {
        return DBusMethodErrorResponse.invalidArgs();
      }
      var needUpdate = false;
      final callback = onAboutToShow;
      if (callback != null) {
        try {
          needUpdate = await callback(id);
        } catch (_) {
          needUpdate = false;
        }
      }
      return DBusMethodSuccessResponse([DBusBoolean(needUpdate)]);
    }
    return DBusMethodErrorResponse.unknownMethod();
  }
}
