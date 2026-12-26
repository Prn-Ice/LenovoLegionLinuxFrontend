/// Toggle indicator style supported by the DBusMenu specification.
enum TrayMenuToggleType {
  radio('radio'),
  checkmark('checkmark');

  const TrayMenuToggleType(this.wireValue);

  final String wireValue;
}

/// A desktop menu entry. Callbacks must use the application's existing
/// confirmation and authorization flows; this layer never changes hardware.
class TrayMenuItem {
  TrayMenuItem({
    required this.id,
    required this.label,
    this.enabled = false,
    this.toggleType,
    this.checked,
    this.onActivate,
    List<TrayMenuItem> children = const [],
    this.isSeparator = false,
  }) : children = List.unmodifiable(children);

  const TrayMenuItem.separator({required this.id})
    : label = '',
      enabled = false,
      toggleType = null,
      checked = null,
      onActivate = null,
      children = const [],
      isSeparator = true;

  final int id;
  final String label;
  final bool enabled;

  /// Null [checked] means the current state is unknown, not unchecked.
  final TrayMenuToggleType? toggleType;
  final bool? checked;
  final void Function()? onActivate;
  final List<TrayMenuItem> children;
  final bool isSeparator;
}
