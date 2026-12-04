import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show HardwareKeyboard;

import '../models/keyboard_layout.dart';

/// A stylized, paintable keyboard. Each key is colored from [keyColors] (by the
/// LED index of its name in [leds]). Click a key — or press and **drag** across
/// keys — to paint with the active color ([onPaint]). Hold **Shift** to erase
/// ([onErase]) or **Alt** to eyedrop a key's color ([onPick]); all take the LED
/// index. The strip above the keys shows the available chassis lighting zones.
class KeyboardPreview extends StatefulWidget {
  const KeyboardPreview({
    super.key,
    required this.leds,
    required this.keyColors,
    required this.enabled,
    required this.onPaint,
    required this.onErase,
    required this.onPick,
    this.highlighted = const {},
    this.layout = kLegionAnsiLayout,
  });

  final List<String> leds;
  final KeyboardLayout layout;
  final List<Color> keyColors;
  final bool enabled;
  final ValueChanged<int> onPaint;
  final ValueChanged<int> onErase;
  final ValueChanged<int> onPick;

  /// LED indices in the active scope: outlined in accent, the rest dimmed. Empty
  /// = no scope highlight (every key shown normally).
  final Set<int> highlighted;

  @override
  State<KeyboardPreview> createState() => _KeyboardPreviewState();
}

class _KeyboardPreviewState extends State<KeyboardPreview> {
  /// Caps key size so narrower layouts stay compact while letting the full
  /// 18.5-unit Legion layout (1184 px) fill AppPageBody's 1168 px card width.
  static const double _maxUnit = 64.0;

  bool _painting = false;

  int _indexOf(String led) {
    final index = widget.leds.indexOf(led);
    return (index >= 0 && index < widget.keyColors.length) ? index : -1;
  }

  /// Routes a key interaction by held modifier: Shift = erase, Alt = eyedrop
  /// (pick, only on a deliberate press, not a drag), otherwise paint.
  void _apply(int index, {required bool isDrag}) {
    if (!widget.enabled || index < 0) return;
    final keys = HardwareKeyboard.instance;
    if (keys.isShiftPressed) {
      widget.onErase(index);
    } else if (keys.isAltPressed) {
      if (!isDrag) widget.onPick(index);
    } else {
      widget.onPaint(index);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final layout = widget.layout;
    return Listener(
      onPointerDown: (_) => setState(() => _painting = true),
      onPointerUp: (_) => setState(() => _painting = false),
      onPointerCancel: (_) => setState(() => _painting = false),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final unit = (constraints.maxWidth / layout.totalUnits).clamp(
            0.0,
            _maxUnit,
          );
          final keyboardWidth = layout.totalUnits * unit;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  'Click or drag to paint  ·  Shift = erase  ·  Alt = pick color',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: scheme.onSurface.withValues(alpha: 0.5),
                  ),
                ),
              ),
              Center(
                child: SizedBox(
                  width: keyboardWidth,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (layout.neonLeds.isNotEmpty) ...[
                        _neonStrip(),
                        const SizedBox(height: 12),
                      ],
                      _keyboard(layout, unit),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _keyboard(KeyboardLayout layout, double unit) {
    final keys = <Widget>[];
    var top = 0.0;
    for (final row in layout.rows) {
      for (final (caps, start) in [
        (row.main, 0.0),
        (row.numpad, layout.mainUnits),
      ]) {
        var column = start;
        for (final cap in caps) {
          final nextColumn = column + cap.width;
          if (!cap.isGap) {
            final left = column * unit;
            final right = nextColumn * unit;
            final rowTop = top * unit;
            final rowBottom = (top + cap.height * row.height) * unit;
            keys.add(
              Positioned(
                left: left,
                top: rowTop,
                width: right - left,
                height: rowBottom - rowTop,
                child: _keyTile(cap, unit),
              ),
            );
          }
          column = nextColumn;
        }
      }
      top += row.height;
    }
    return SizedBox(
      width: layout.totalUnits * unit,
      height: top * unit,
      child: Stack(children: keys),
    );
  }

  Widget _keyTile(KeyCap cap, double unit) {
    final scheme = Theme.of(context).colorScheme;
    final index = _indexOf(cap.led);
    final mapped = index >= 0;
    final color = mapped ? widget.keyColors[index] : null;
    final off = _isOff(color);
    final inScope = widget.highlighted.contains(index);
    final dimmed = widget.highlighted.isNotEmpty && !inScope;
    final gap = (unit * 0.05).clamp(1.5, 2.5);
    final radius = (unit * 0.12).clamp(4.0, 7.0);
    final fontSize = (unit * 0.24).clamp(8.0, 12.0);

    return Padding(
      key: ValueKey(cap.led),
      padding: EdgeInsets.all(gap),
      child: Opacity(
        opacity: dimmed ? 0.3 : 1,
        child: MouseRegion(
          cursor: (widget.enabled && mapped)
              ? SystemMouseCursors.click
              : MouseCursor.defer,
          onEnter: (_) {
            if (_painting) _apply(index, isDrag: true);
          },
          child: Listener(
            onPointerDown: (_) => _apply(index, isDrag: false),
            child: Container(
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 2),
              decoration: BoxDecoration(
                color: off ? scheme.surfaceContainerHighest : color!,
                borderRadius: BorderRadius.circular(radius),
                border: Border.all(
                  color: inScope
                      ? scheme.primary
                      : scheme.onSurface.withValues(alpha: 0.12),
                  width: inScope ? 2 : 1,
                ),
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  cap.label,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: fontSize,
                    color: off
                        ? scheme.onSurface.withValues(alpha: 0.55)
                        : _contrast(color!),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _neonStrip() {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        for (final name in widget.layout.neonLeds)
          Expanded(
            child: Builder(
              builder: (context) {
                final index = _indexOf(name);
                final color = index >= 0 ? widget.keyColors[index] : null;
                return MouseRegion(
                  onEnter: (_) {
                    if (_painting) _apply(index, isDrag: true);
                  },
                  child: Listener(
                    onPointerDown: (_) => _apply(index, isDrag: false),
                    child: Container(
                      height: 8,
                      margin: const EdgeInsets.symmetric(horizontal: 2),
                      decoration: BoxDecoration(
                        color: _isOff(color)
                            ? scheme.surfaceContainerHighest
                            : color!,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
      ],
    );
  }
}

bool _isOff(Color? color) =>
    color == null || (color.r == 0 && color.g == 0 && color.b == 0);

Color _contrast(Color color) {
  final luminance = 0.299 * color.r + 0.587 * color.g + 0.114 * color.b;
  return luminance > 0.6 ? const Color(0xFF000000) : const Color(0xFFFFFFFF);
}
