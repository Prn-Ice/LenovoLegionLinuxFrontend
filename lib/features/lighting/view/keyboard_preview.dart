import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show HardwareKeyboard;

import '../models/keyboard_layout.dart';

/// Interactive, paintable keyboard preview. Each key takes its color from
/// [keyColors] using its LED index in [leds]. Click or drag across keys to
/// paint ([onPaint]), hold Shift to erase ([onErase]), or hold Alt to pick a
/// key's color ([onPick]). The strip above the keys shows available chassis
/// lighting zones.
class KeyboardPreview extends StatefulWidget {
  const KeyboardPreview({
    super.key,
    required this.leds,
    required this.keyColors,
    required this.enabled,
    required this.onPaint,
    required this.onErase,
    required this.onPick,
    this.hint,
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

  /// Guidance shown above the keyboard; defaults to the paint modifier hint.
  final String? hint;

  /// LED indices in the active scope: outlined in accent, the rest dimmed.
  /// When empty, every key renders at full opacity.
  final Set<int> highlighted;

  @override
  State<KeyboardPreview> createState() => _KeyboardPreviewState();
}

class _KeyboardPreviewState extends State<KeyboardPreview> {
  /// Caps key size so narrower layouts stay compact while letting the full
  /// 18.5-unit Legion layout (1184 px) fill AppPageBody's 1168 px card width.
  static const double _maxUnit = 64.0;

  bool _painting = false;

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

  void _handleKeyPressed(int index) => _apply(index, isDrag: false);

  void _handleKeyEntered(int index) {
    if (_painting) _apply(index, isDrag: true);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final layout = widget.layout;
    return Listener(
      onPointerDown: (_) => _painting = true,
      onPointerUp: (_) => _painting = false,
      onPointerCancel: (_) => _painting = false,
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
                  widget.hint ??
                      'Click or drag to paint  ·  Shift erases  ·  Alt picks color',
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
                        _NeonStrip(
                          neonLeds: layout.neonLeds,
                          leds: widget.leds,
                          keyColors: widget.keyColors,
                          onKeyPressed: _handleKeyPressed,
                          onKeyEntered: _handleKeyEntered,
                        ),
                        const SizedBox(height: 12),
                      ],
                      _KeyboardGrid(
                        layout: layout,
                        unit: unit,
                        leds: widget.leds,
                        keyColors: widget.keyColors,
                        enabled: widget.enabled,
                        highlighted: widget.highlighted,
                        onKeyPressed: _handleKeyPressed,
                        onKeyEntered: _handleKeyEntered,
                      ),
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
}

class _KeyboardGrid extends StatelessWidget {
  const _KeyboardGrid({
    required this.layout,
    required this.unit,
    required this.leds,
    required this.keyColors,
    required this.enabled,
    required this.highlighted,
    required this.onKeyPressed,
    required this.onKeyEntered,
  });

  final KeyboardLayout layout;
  final double unit;
  final List<String> leds;
  final List<Color> keyColors;
  final bool enabled;
  final Set<int> highlighted;
  final ValueChanged<int> onKeyPressed;
  final ValueChanged<int> onKeyEntered;

  @override
  Widget build(BuildContext context) {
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
            final index = _ledIndex(leds, keyColors, cap.led);
            keys.add(
              Positioned(
                left: left,
                top: rowTop,
                width: right - left,
                height: rowBottom - rowTop,
                child: _KeyTile(
                  key: ValueKey(cap.led),
                  cap: cap,
                  unit: unit,
                  index: index,
                  color: index >= 0 ? keyColors[index] : null,
                  enabled: enabled,
                  inScope: highlighted.contains(index),
                  hasHighlights: highlighted.isNotEmpty,
                  onPressed: () => onKeyPressed(index),
                  onEntered: () => onKeyEntered(index),
                ),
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
}

class _KeyTile extends StatelessWidget {
  const _KeyTile({
    super.key,
    required this.cap,
    required this.unit,
    required this.index,
    required this.color,
    required this.enabled,
    required this.inScope,
    required this.hasHighlights,
    required this.onPressed,
    required this.onEntered,
  });

  final KeyCap cap;
  final double unit;
  final int index;
  final Color? color;
  final bool enabled;
  final bool inScope;
  final bool hasHighlights;
  final VoidCallback onPressed;
  final VoidCallback onEntered;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final mapped = index >= 0;
    final off = _isOff(color);
    final dimmed = hasHighlights && !inScope;
    final gap = (unit * 0.05).clamp(1.5, 2.5);
    final radius = (unit * 0.12).clamp(4.0, 7.0);
    final fontSize = (unit * 0.24).clamp(8.0, 12.0);

    return Padding(
      padding: EdgeInsets.all(gap),
      child: Opacity(
        opacity: dimmed ? 0.3 : 1,
        child: MouseRegion(
          cursor: (enabled && mapped)
              ? SystemMouseCursors.click
              : MouseCursor.defer,
          onEnter: (_) => onEntered(),
          child: Listener(
            onPointerDown: (_) => onPressed(),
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
}

class _NeonStrip extends StatelessWidget {
  const _NeonStrip({
    required this.neonLeds,
    required this.leds,
    required this.keyColors,
    required this.onKeyPressed,
    required this.onKeyEntered,
  });

  final List<String> neonLeds;
  final List<String> leds;
  final List<Color> keyColors;
  final ValueChanged<int> onKeyPressed;
  final ValueChanged<int> onKeyEntered;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        for (final name in neonLeds)
          Expanded(
            child: _NeonSegment(
              index: _ledIndex(leds, keyColors, name),
              keyColors: keyColors,
              onKeyPressed: onKeyPressed,
              onKeyEntered: onKeyEntered,
            ),
          ),
      ],
    );
  }
}

class _NeonSegment extends StatelessWidget {
  const _NeonSegment({
    required this.index,
    required this.keyColors,
    required this.onKeyPressed,
    required this.onKeyEntered,
  });

  final int index;
  final List<Color> keyColors;
  final ValueChanged<int> onKeyPressed;
  final ValueChanged<int> onKeyEntered;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = index >= 0 ? keyColors[index] : null;
    return MouseRegion(
      onEnter: (_) => onKeyEntered(index),
      child: Listener(
        onPointerDown: (_) => onKeyPressed(index),
        child: Container(
          height: 8,
          margin: const EdgeInsets.symmetric(horizontal: 2),
          decoration: BoxDecoration(
            color: _isOff(color) ? scheme.surfaceContainerHighest : color!,
            borderRadius: BorderRadius.circular(4),
          ),
        ),
      ),
    );
  }
}

int _ledIndex(List<String> leds, List<Color> keyColors, String led) {
  final index = leds.indexOf(led);
  return (index >= 0 && index < keyColors.length) ? index : -1;
}

bool _isOff(Color? color) =>
    color == null || (color.r == 0 && color.g == 0 && color.b == 0);

Color _contrast(Color color) {
  final luminance = 0.299 * color.r + 0.587 * color.g + 0.114 * color.b;
  return luminance > 0.6 ? const Color(0xFF000000) : const Color(0xFFFFFFFF);
}
