import 'dart:ui' show Color;

import 'package:hive_ce/hive.dart';

import '../models/rgb_lighting_snapshot.dart';

/// Stores the last painting, brush, and brightness in Hive. Users can change
/// the brush or brightness before Legion knows the keyboard’s colors.
class RgbLightingStore {
  RgbLightingStore(this._box);

  final Box? _box;
  static const _key = 'config';
  static const _namesKey = 'profileNames';
  String _profileKey(String name) => 'profile:$name';

  int? get brightness => _box?.get('brightness') as int?;
  Color? get brushColor {
    final value = _box?.get('brushColor');
    return value is int ? Color(value) : null;
  }

  bool get hasSavedLighting =>
      (_box?.containsKey(_key) ?? false) || brightness != null;

  Future<void> saveBrush(Color color) async =>
      _box?.put('brushColor', color.toARGB32());
  Future<void> saveBrightness(int percent) async =>
      _box?.put('brightness', percent);

  /// The last saved snapshot, or null if nothing is stored / it's unreadable.
  RgbLightingSnapshot? load() => _readSnapshot(_key, brightness: brightness);

  Future<void> save(RgbLightingSnapshot snapshot) async {
    await _box?.putAll({
      _key: snapshot.toMap(),
      'brightness': snapshot.brightness,
      'brushColor': snapshot.selectedColor.toARGB32(),
    });
  }

  /// The saved named profiles, in creation order.
  List<String> profileNames() {
    final raw = _box?.get(_namesKey);
    return raw is List ? raw.cast<String>() : const [];
  }

  RgbLightingSnapshot? loadProfile(String name) =>
      _readSnapshot(_profileKey(name));

  Future<void> saveProfile(String name, RgbLightingSnapshot snapshot) async {
    await _box?.put(_profileKey(name), snapshot.toMap());
    final names = profileNames();
    if (!names.contains(name)) await _box?.put(_namesKey, [...names, name]);
  }

  Future<void> deleteProfile(String name) async {
    await _box?.delete(_profileKey(name));
    await _box?.put(_namesKey, profileNames().where((n) => n != name).toList());
  }

  RgbLightingSnapshot? _readSnapshot(String key, {int? brightness}) {
    final raw = _box?.get(key);
    if (raw is! Map) return null;
    return RgbLightingSnapshot.fromMap({
      ...Map<String, dynamic>.from(raw),
      'brightness': ?brightness,
    });
  }
}
