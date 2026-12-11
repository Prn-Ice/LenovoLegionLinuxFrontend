import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yaru/yaru.dart';

import '../../../core/widgets/app_shell_components.dart';
import '../../../core/widgets/surface_card.dart';
import '../bloc/lighting_bloc.dart';
import '../bloc/lighting_event.dart';
import '../bloc/lighting_state.dart';
import '../bloc/rgb_lighting_event.dart';
import '../models/keyboard_layout.dart';
import '../models/rgb_lighting_device.dart';
import '../providers/lighting_provider.dart';
import '../services/openrgb_cli_service.dart';
import '../repository/keyboard_brightness_schedule_store.dart';
import '../repository/keyboard_idle_store.dart';
import '../services/spectrum_effects.dart';
import '../services/spectrum_protocol.dart';
import 'keyboard_preview.dart';

/// Reads the page accent color supplied by the navigation shell.
Color _pageAccent(BuildContext context) =>
    Theme.of(context).colorScheme.primary;

const List<Color> _presetColors = [
  Color(0xFFFFFFFF),
  Color(0xFF960800),
  Color(0xFFFF7A00),
  Color(0xFFFFD400),
  Color(0xFF2ECC40),
  Color(0xFF00C2D1),
  Color(0xFF3D7BFF),
  Color(0xFFD6409F),
];

List<String> _firmwareEffectsFor(List<String> modes) {
  final available = modes.toSet();
  return [
    for (final mode in kSpectrumFirmwareEffectModes)
      if (available.contains(mode)) mode,
  ];
}

const String _wholeKeyboardScope = 'Whole keyboard';
const String _customKeysScope = 'Custom keys';

class LightingPage extends ConsumerStatefulWidget {
  const LightingPage({super.key});

  @override
  ConsumerState<LightingPage> createState() => _LightingPageState();
}

class _LightingPageState extends ConsumerState<LightingPage> {
  /// The scope colors and effects apply to. One of [_wholeKeyboardScope], a
  /// region name in [kKeyboardRegions], or [_customKeysScope] (free painting).
  String _scope = _wholeKeyboardScope;

  List<int> _scopeIndices(String scope, List<String> leds) {
    if (scope == _wholeKeyboardScope) {
      return [for (var i = 0; i < leds.length; i++) i];
    }
    if (scope == _customKeysScope) return const [];
    final indices = <int>[];
    for (final name in kKeyboardRegions[scope] ?? const <String>[]) {
      final index = leds.indexOf(name);
      if (index >= 0) indices.add(index);
    }
    return indices;
  }

  @override
  Widget build(BuildContext context) {
    final rgb = ref.watch(rgbLightingBlocProvider);
    final rgbBloc = ref.read(rgbLightingBlocProvider.bloc);
    final lighting = ref.watch(lightingBlocProvider);
    final lightingBloc = ref.read(lightingBlocProvider.bloc);
    final engine = ref.watch(spectrumEffectEngineProvider);
    final device = rgb.device;

    final hasNeon = rgb.keyboardLayout.neonLeds.isNotEmpty;
    final scope = _scope == 'Neon' && !hasNeon ? _customKeysScope : _scope;
    final scopeIndices = _scopeIndices(scope, device?.leds ?? const []);
    final isCustom = scope == _customKeysScope;

    // Picking a color fills the active scope; in Custom keys it sets the brush.
    void applyColor(Color color) {
      rgbBloc.add(RgbColorSelected(color));
      if (device == null || isCustom) return;
      if (scope == _wholeKeyboardScope) {
        rgbBloc.add(RgbAllKeysFilled(color));
      } else if (scopeIndices.isNotEmpty) {
        rgbBloc.add(RgbRegionFilled(scopeIndices));
      }
    }

    // Picking an effect (null = Solid) updates the active scope.
    void applyEffect(SpectrumEffect? effect) {
      if (device == null) return;
      if (effect == null) {
        rgbBloc.add(RgbScopeEffectCleared(scope));
      } else if (scopeIndices.isNotEmpty) {
        rgbBloc.add(RgbEffectAssigned(scope, scopeIndices, effect));
      }
    }

    SpectrumEffect? scopeEffect;
    for (final effect in rgb.effects) {
      if (effect.label == scope) {
        scopeEffect = effect.effect;
        break;
      }
    }
    final firmwareModes = _firmwareEffectsFor(device?.modes ?? const []);

    return AppPageBody(
      errorMessage: rgb.visibleErrorMessage ?? lighting.errorMessage,
      onErrorDismissed: (error) =>
          ref.read(rgbLightingBlocProvider.bloc).add(RgbErrorDismissed(error)),
      children: [
        if (rgb.available && device != null) ...[
          _DeviceCard(
            device: device,
            activeMode: rgb.activeMode,
            hasSoftwareEffects: rgb.effects.isNotEmpty,
            nativeAvailable: rgb.nativeAvailable,
          ),
          const SizedBox(height: 16),
          ValueListenableBuilder<List<Color>?>(
            valueListenable: engine.frame,
            builder: (context, liveFrame, _) => _KeyboardCard(
              layout: rgb.keyboardLayout,
              leds: device.leds,
              keyColors: liveFrame ?? rgb.keyColors,
              enabled: isCustom && !rgb.isApplying,
              hint: isCustom
                  ? null
                  : 'Select Custom keys below to paint individual keys.',
              highlighted: isCustom ? const {} : scopeIndices.toSet(),
              onPaint: (index) => rgbBloc.add(RgbKeyPainted(index)),
              onErase: (index) => rgbBloc.add(RgbKeyErased(index)),
              onPick: (index) => rgbBloc.add(RgbKeyPicked(index)),
            ),
          ),
          const SizedBox(height: 16),
          _ApplyToCard(
            hasNeon: hasNeon,
            scope: scope,
            enabled: !rgb.isApplying,
            onScope: (next) => setState(() => _scope = next),
          ),
          const SizedBox(height: 16),
          _ColorCard(
            selected: rgb.selectedColor,
            scope: scope,
            enabled: !rgb.isApplying,
            onSelected: applyColor,
          ),
          const SizedBox(height: 16),
          _SoftwareEffectCard(
            scope: scope,
            isCustom: isCustom,
            active: scopeEffect,
            enabled: !rgb.isApplying,
            onSelected: applyEffect,
          ),
          if (firmwareModes.isNotEmpty) ...[
            const SizedBox(height: 16),
            _ControlCard(
              title: 'Firmware effects · whole keyboard',
              child: _EffectPicker(
                modes: firmwareModes,
                activeMode: rgb.activeMode,
                enabled: !rgb.isApplying,
                onSelected: (mode) => rgbBloc.add(RgbModeSelected(mode)),
              ),
            ),
          ],
          const SizedBox(height: 16),
          _BrightnessCard(
            brightness: rgb.brightness,
            enabled: !rgb.isApplying,
            scheduleEnabled: rgb.brightnessScheduleEnabled,
            schedulePeriod: rgb.brightnessSchedulePeriod,
            scheduleManualOverride: rgb.brightnessScheduleManualOverride,
            onChanged: (value) => rgbBloc.add(RgbBrightnessChanged(value)),
            onScheduleChanged: (enabled) =>
                rgbBloc.add(RgbBrightnessScheduleChanged(enabled)),
          ),
          const SizedBox(height: 16),
          _ProfilesCard(
            profileNames: rgb.profileNames,
            enabled: !rgb.isApplying,
            onSave: (name) => rgbBloc.add(RgbProfileSaved(name)),
            onLoad: (name) => rgbBloc.add(RgbProfileLoaded(name)),
            onDelete: (name) => rgbBloc.add(RgbProfileDeleted(name)),
          ),
        ] else
          _UnavailableCard(
            nativeAvailabilityError: rgb.nativeAvailabilityError,
          ),
        const SizedBox(height: 16),
        _ControlCard(
          title: 'Idle lighting',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _LightingSwitchRow(
                icon: YaruIcons.clock,
                title: 'Turn off when idle',
                subtitle:
                    rgb.idleUnavailableReason ??
                    'Typing or moving the pointer restores your lighting.',
                value: rgb.idleEnabled,
                onChanged: rgb.idleUnavailableReason == null || rgb.idleEnabled
                    ? (enabled) => rgbBloc.add(
                        RgbIdleSettingChanged(enabled, rgb.idleTimeout),
                      )
                    : null,
              ),
              if (rgb.idleEnabled) ...[
                const SizedBox(height: 12),
                YaruPopupMenuButton<KeyboardIdleTimeout>(
                  tooltip: 'Idle timeout',
                  initialValue: rgb.idleTimeout,
                  enabled: rgb.idleUnavailableReason == null,
                  itemBuilder: (context) => [
                    for (final timeout in KeyboardIdleTimeout.values)
                      YaruCheckedPopupMenuItem(
                        value: timeout,
                        checked: timeout == rgb.idleTimeout,
                        child: Text(timeout.label),
                      ),
                  ],
                  onSelected: (timeout) =>
                      rgbBloc.add(RgbIdleSettingChanged(true, timeout)),
                  child: Text(rgb.idleTimeout.label),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),
        BacklightSection(state: lighting, bloc: lightingBloc),
      ],
    );
  }
}

/// Scope selector that chooses where colors and software effects apply.
class _ApplyToCard extends StatelessWidget {
  const _ApplyToCard({
    required this.hasNeon,
    required this.scope,
    required this.enabled,
    required this.onScope,
  });

  final bool hasNeon;
  final String scope;
  final bool enabled;
  final ValueChanged<String> onScope;

  @override
  Widget build(BuildContext context) {
    final scopes = [
      _wholeKeyboardScope,
      for (final region in kKeyboardRegions.keys)
        if (region != 'Neon' || hasNeon) region,
      _customKeysScope,
    ];
    return _ControlCard(
      title: 'Apply to',
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final option in scopes)
            ChoiceChip(
              label: Text(option),
              selected: scope == option,
              selectedColor: _pageAccent(context).withValues(alpha: 0.22),
              side: scope == option
                  ? BorderSide(color: _pageAccent(context))
                  : null,
              onSelected: enabled ? (_) => onScope(option) : null,
            ),
        ],
      ),
    );
  }
}

/// Per-scope software animation: Solid (none), Pulse, Wave, Rainbow.
class _SoftwareEffectCard extends StatelessWidget {
  const _SoftwareEffectCard({
    required this.scope,
    required this.isCustom,
    required this.active,
    required this.enabled,
    required this.onSelected,
  });

  final String scope;
  final bool isCustom;
  final SpectrumEffect? active;
  final bool enabled;
  final ValueChanged<SpectrumEffect?> onSelected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (isCustom) {
      return _ControlCard(
        title: 'Effect',
        child: Text(
          'Pick a region or the whole keyboard to animate a section.',
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: scheme.onSurface.withValues(alpha: 0.6)),
        ),
      );
    }
    final options = <(String, SpectrumEffect?)>[
      ('Solid', null),
      ('Pulse', SpectrumEffect.pulse),
      ('Wave', SpectrumEffect.wave),
      ('Rainbow', SpectrumEffect.rainbow),
    ];
    return _ControlCard(
      title: 'Effect · $scope',
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final (label, effect) in options)
            ChoiceChip(
              label: Text(label),
              selected: active == effect,
              selectedColor: _pageAccent(context).withValues(alpha: 0.22),
              side: active == effect
                  ? BorderSide(color: _pageAccent(context))
                  : null,
              onSelected: enabled ? (_) => onSelected(effect) : null,
            ),
        ],
      ),
    );
  }
}

/// A SurfaceCard with a small caps title, for grouping a control.
class _ControlCard extends StatelessWidget {
  const _ControlCard({required this.title, required this.child, this.color});

  final String title;
  final Widget child;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SurfaceCard(
      color: color,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            title.toUpperCase(),
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: scheme.onSurface.withValues(alpha: 0.5),
              letterSpacing: 1.1,
            ),
          ),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }
}

/// Keyboard name, active mode, and selected backend.
class _DeviceCard extends StatelessWidget {
  const _DeviceCard({
    required this.device,
    required this.activeMode,
    required this.hasSoftwareEffects,
    required this.nativeAvailable,
  });

  final RgbLightingDevice device;
  final String? activeMode;
  final bool hasSoftwareEffects;
  final bool nativeAvailable;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final modeLabel = activeMode == 'Direct'
        ? (hasSoftwareEffects ? 'Per-key animation' : 'Per-key')
        : activeMode;
    final facts = <String>[
      if (device.ledCount > 0)
        '${device.leds.where((name) => !kNeonLeds.contains(name)).length} keys',
      ?modeLabel,
      if (nativeAvailable) 'Native Spectrum' else 'OpenRGB',
    ].join('  ·  ');

    return SurfaceCard(
      color: Color.alphaBlend(
        _pageAccent(context).withValues(alpha: 0.10),
        scheme.surface,
      ),
      border: Border.all(color: _pageAccent(context).withValues(alpha: 0.45)),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: _pageAccent(context).withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              YaruIcons.keyboard,
              color: _pageAccent(context),
              size: 22,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(device.name, style: textTheme.titleMedium),
                const SizedBox(height: 2),
                Text(
                  facts,
                  style: textTheme.bodySmall?.copyWith(
                    color: scheme.onSurface.withValues(alpha: 0.7),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Keyboard preview on a darker surface for key contrast.
class _KeyboardCard extends StatelessWidget {
  const _KeyboardCard({
    required this.layout,
    required this.leds,
    required this.keyColors,
    required this.enabled,
    this.hint,
    required this.highlighted,
    required this.onPaint,
    required this.onErase,
    required this.onPick,
  });

  final KeyboardLayout layout;
  final List<String> leds;
  final List<Color> keyColors;
  final bool enabled;
  final String? hint;
  final Set<int> highlighted;
  final ValueChanged<int> onPaint;
  final ValueChanged<int> onErase;
  final ValueChanged<int> onPick;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return _ControlCard(
      title: 'Per-key · ${layout.name}',
      color: Color.alphaBlend(
        Colors.black.withValues(alpha: 0.4),
        scheme.surface,
      ),
      child: KeyboardPreview(
        layout: layout,
        leds: leds,
        keyColors: keyColors,
        enabled: enabled,
        hint: hint,
        highlighted: highlighted,
        onPaint: onPaint,
        onErase: onErase,
        onPick: onPick,
      ),
    );
  }
}

/// Named profiles storing colors, brightness, and effects. Tap a chip to apply
/// a profile, or tap its close icon to delete it.
class _ProfilesCard extends StatefulWidget {
  const _ProfilesCard({
    required this.profileNames,
    required this.enabled,
    required this.onSave,
    required this.onLoad,
    required this.onDelete,
  });

  final List<String> profileNames;
  final bool enabled;
  final ValueChanged<String> onSave;
  final ValueChanged<String> onLoad;
  final ValueChanged<String> onDelete;

  @override
  State<_ProfilesCard> createState() => _ProfilesCardState();
}

class _ProfilesCardState extends State<_ProfilesCard> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    final name = _controller.text.trim();
    if (name.isEmpty) return;
    widget.onSave(name);
    _controller.clear();
  }

  @override
  Widget build(BuildContext context) {
    return _ControlCard(
      title: 'Profiles',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _controller,
                  enabled: widget.enabled,
                  decoration: const InputDecoration(
                    hintText: 'Profile name',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  onSubmitted: (_) => _save(),
                ),
              ),
              const SizedBox(width: 12),
              OutlinedButton(
                onPressed: widget.enabled ? _save : null,
                style: OutlinedButton.styleFrom(
                  foregroundColor: _pageAccent(context),
                  side: BorderSide(
                    color: _pageAccent(context).withValues(alpha: 0.5),
                  ),
                ),
                child: const Text('Save'),
              ),
            ],
          ),
          if (widget.profileNames.isNotEmpty) ...[
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final name in widget.profileNames)
                  InputChip(
                    label: Text(name),
                    onPressed: widget.enabled
                        ? () => widget.onLoad(name)
                        : null,
                    onDeleted: widget.enabled
                        ? () => widget.onDelete(name)
                        : null,
                    deleteIcon: const Icon(YaruIcons.window_close, size: 16),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _ColorCard extends StatelessWidget {
  const _ColorCard({
    required this.selected,
    required this.scope,
    required this.enabled,
    required this.onSelected,
  });

  final Color selected;
  final String scope;
  final bool enabled;
  final ValueChanged<Color> onSelected;

  @override
  Widget build(BuildContext context) {
    return _ControlCard(
      title: 'Color · $scope',
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          _ColorPicker(
            selected: selected,
            onChanged: enabled ? onSelected : (_) {},
          ),
          const SizedBox(width: 20),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                _HexField(
                  color: selected,
                  enabled: enabled,
                  onChanged: onSelected,
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (final color in _presetColors)
                      _Swatch(
                        color: color,
                        selected: color == selected,
                        onTap: enabled ? () => onSelected(color) : null,
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A saturation/value square and hue slider. Remembers the hue while the
/// selected color is gray or white.
class _ColorPicker extends StatefulWidget {
  const _ColorPicker({required this.selected, required this.onChanged});

  final Color selected;
  final ValueChanged<Color> onChanged;

  static const double width = 150;
  static const double svHeight = 110;
  static const double hueHeight = 16;

  @override
  State<_ColorPicker> createState() => _ColorPickerState();
}

class _ColorPickerState extends State<_ColorPicker> {
  late double _hue = HSVColor.fromColor(widget.selected).hue;

  @override
  void didUpdateWidget(_ColorPicker old) {
    super.didUpdateWidget(old);
    final hsv = HSVColor.fromColor(widget.selected);
    if (hsv.saturation > 0.02 && hsv.value > 0.02) _hue = hsv.hue;
  }

  void _pickSv(Offset p) {
    final s = (p.dx / _ColorPicker.width).clamp(0.0, 1.0);
    final v = (1 - p.dy / _ColorPicker.svHeight).clamp(0.0, 1.0);
    widget.onChanged(HSVColor.fromAHSV(1, _hue, s, v).toColor());
  }

  void _pickHue(Offset p) {
    setState(() => _hue = (p.dx / _ColorPicker.width * 360).clamp(0.0, 359.99));
    final hsv = HSVColor.fromColor(widget.selected);
    widget.onChanged(
      HSVColor.fromAHSV(1, _hue, hsv.saturation, hsv.value).toColor(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hsv = HSVColor.fromColor(widget.selected);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        GestureDetector(
          onPanDown: (d) => _pickSv(d.localPosition),
          onPanUpdate: (d) => _pickSv(d.localPosition),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: CustomPaint(
              size: const Size(_ColorPicker.width, _ColorPicker.svHeight),
              painter: _SvPainter(_hue, hsv.saturation, hsv.value),
            ),
          ),
        ),
        const SizedBox(height: 12),
        GestureDetector(
          onPanDown: (d) => _pickHue(d.localPosition),
          onPanUpdate: (d) => _pickHue(d.localPosition),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(_ColorPicker.hueHeight / 2),
            child: CustomPaint(
              size: const Size(_ColorPicker.width, _ColorPicker.hueHeight),
              painter: _HuePainter(_hue),
            ),
          ),
        ),
      ],
    );
  }
}

class _SvPainter extends CustomPainter {
  _SvPainter(this.hue, this.saturation, this.value);

  final double hue;
  final double saturation;
  final double value;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final hueColor = HSVColor.fromAHSV(1, hue, 1, 1).toColor();
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(colors: [const Color(0xFFFFFFFF), hueColor])
            .createShader(rect),
    );
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x00000000), Color(0xFF000000)],
        ).createShader(rect),
    );
    final knob = Offset(saturation * size.width, (1 - value) * size.height);
    canvas.drawCircle(
      knob,
      6,
      Paint()
        ..color = const Color(0xFFFFFFFF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(_SvPainter old) =>
      old.hue != hue || old.saturation != saturation || old.value != value;
}

class _HuePainter extends CustomPainter {
  _HuePainter(this.hue);

  final double hue;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          colors: [
            for (var h = 0; h <= 360; h += 60)
              HSVColor.fromAHSV(1, (h % 360).toDouble(), 1, 1).toColor(),
          ],
        ).createShader(rect),
    );
    final x = hue / 360 * size.width;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(x, size.height / 2),
          width: 5,
          height: size.height,
        ),
        const Radius.circular(2.5),
      ),
      Paint()
        ..color = const Color(0xFFFFFFFF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(_HuePainter old) => old.hue != hue;
}

/// An editable `RRGGBB` hex field for typing an exact color.
class _HexField extends StatefulWidget {
  const _HexField({
    required this.color,
    required this.enabled,
    required this.onChanged,
  });

  final Color color;
  final bool enabled;
  final ValueChanged<Color> onChanged;

  @override
  State<_HexField> createState() => _HexFieldState();
}

class _HexFieldState extends State<_HexField> {
  late final TextEditingController _controller = TextEditingController(
    text: colorToOpenRgbHex(widget.color),
  );
  final FocusNode _focus = FocusNode();

  @override
  void didUpdateWidget(_HexField old) {
    super.didUpdateWidget(old);
    if (!_focus.hasFocus) {
      final hex = colorToOpenRgbHex(widget.color);
      if (_controller.text.toUpperCase() != hex) _controller.text = hex;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _submit(String raw) {
    final cleaned = raw.replaceAll('#', '').trim();
    if (RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(cleaned)) {
      widget.onChanged(Color(0xFF000000 | int.parse(cleaned, radix: 16)));
    } else {
      _controller.text = colorToOpenRgbHex(widget.color);
    }
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return SizedBox(
      width: 132,
      child: TextField(
        controller: _controller,
        focusNode: _focus,
        enabled: widget.enabled,
        style: textTheme.titleMedium?.copyWith(
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
        decoration: const InputDecoration(
          prefixText: '#',
          isDense: true,
          border: OutlineInputBorder(),
        ),
        textCapitalization: TextCapitalization.characters,
        onSubmitted: _submit,
        // Unfocus on outside taps without reverting typed text so swatches and
        // the picker still apply immediately. Press Enter to apply a hex value.
        onTapOutside: (_) {
          if (_focus.hasFocus) _focus.unfocus();
        },
      ),
    );
  }
}

class _EffectPicker extends StatelessWidget {
  const _EffectPicker({
    required this.modes,
    required this.activeMode,
    required this.enabled,
    required this.onSelected,
  });

  final List<String> modes;
  final String? activeMode;
  final bool enabled;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final mode in modes)
          ChoiceChip(
            label: Text(mode),
            selected: activeMode == mode,
            selectedColor: _pageAccent(context).withValues(alpha: 0.22),
            side: activeMode == mode
                ? BorderSide(color: _pageAccent(context))
                : null,
            onSelected: enabled ? (_) => onSelected(mode) : null,
          ),
      ],
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch({required this.color, required this.selected, this.onTap});

  final Color color;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 28,
        height: 28,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(
            color: selected
                ? scheme.onSurface
                : scheme.onSurface.withValues(alpha: 0.2),
            width: selected ? 2.5 : 1,
          ),
        ),
      ),
    );
  }
}

class _BrightnessCard extends StatefulWidget {
  const _BrightnessCard({
    required this.brightness,
    required this.enabled,
    required this.scheduleEnabled,
    required this.schedulePeriod,
    required this.scheduleManualOverride,
    required this.onChanged,
    required this.onScheduleChanged,
  });

  final int brightness;
  final bool enabled;
  final bool scheduleEnabled;
  final KeyboardBrightnessPeriod? schedulePeriod;
  final bool scheduleManualOverride;
  final ValueChanged<int> onChanged;
  final ValueChanged<bool> onScheduleChanged;

  @override
  State<_BrightnessCard> createState() => _BrightnessCardState();
}

class _BrightnessCardState extends State<_BrightnessCard> {
  late double _value = widget.brightness.toDouble();

  @override
  void didUpdateWidget(_BrightnessCard old) {
    super.didUpdateWidget(old);
    if (old.brightness != widget.brightness) {
      _value = widget.brightness.toDouble();
    }
  }

  String _scheduleSubtitle() {
    final period = widget.schedulePeriod;
    if (!widget.scheduleEnabled || period == null) {
      return '100% daytime (07:00), 50% evening (19:00), 10% night (22:00).';
    }
    if (widget.scheduleManualOverride) {
      return 'Manual brightness until ${period.next.formattedStartHour} (${period.next.brightnessPercent}%).';
    }
    return '${period.label} (${period.brightnessPercent}%) · ${period.next.brightnessPercent}% at ${period.next.formattedStartHour}.';
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return SurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Brightness', style: textTheme.titleSmall),
              Text('${_value.round()}%', style: textTheme.bodySmall),
            ],
          ),
          Slider(
            value: _value,
            max: 100,
            activeColor: _pageAccent(context),
            onChanged: widget.enabled
                ? (value) => setState(() => _value = value)
                : null,
            onChangeEnd: (value) => widget.onChanged(value.round()),
          ),
          const Divider(height: 24),
          _LightingSwitchRow(
            switchKey: const ValueKey('brightness-schedule-switch'),
            icon: YaruIcons.clock,
            title: 'Adjust by time of day',
            subtitle: _scheduleSubtitle(),
            value: widget.scheduleEnabled,
            onChanged: widget.enabled ? widget.onScheduleChanged : null,
          ),
        ],
      ),
    );
  }
}

String rgbUnavailableMessage({String? nativeAvailabilityError}) {
  if (nativeAvailabilityError != null) {
    return 'Native Spectrum RGB is unavailable: $nativeAvailabilityError. '
        'Separate backlight controls appear below when supported.';
  }
  return 'Start OpenRGB (with its udev rules) to control the keyboard RGB. '
      'Separate backlight controls appear below when supported.';
}

class _UnavailableCard extends StatelessWidget {
  const _UnavailableCard({this.nativeAvailabilityError});

  final String? nativeAvailabilityError;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return SurfaceCard(
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: _pageAccent(context).withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              YaruIcons.keyboard,
              color: _pageAccent(context),
              size: 22,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Per-key RGB unavailable', style: textTheme.titleSmall),
                const SizedBox(height: 2),
                Text(
                  rgbUnavailableMessage(
                    nativeAvailabilityError: nativeAvailabilityError,
                  ),
                  style: textTheme.bodySmall?.copyWith(
                    color: scheme.onSurface.withValues(alpha: 0.7),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Coarse sysfs backlight zones (white keyboard, Y-logo, and IO-port).
/// Hidden when no zone is supported.
class BacklightSection extends StatelessWidget {
  const BacklightSection({super.key, required this.state, required this.bloc});

  final LightingState state;
  final LightingBloc bloc;

  @override
  Widget build(BuildContext context) {
    final tiles = <Widget>[
      if (state.whiteKeyboardBacklightSupported)
        _BacklightToggleRow(
          icon: YaruIcons.keyboard,
          title: 'Keyboard backlight',
          enabled: state.whiteKeyboardBacklightEnabled,
          isApplying: state.isApplying,
          onApply: (v) => bloc.add(WhiteKeyboardBacklightSetRequested(v)),
          writable: state.whiteKeyboardBacklightWriteSupported,
        ),
      if (state.yLogoLightSupported)
        _BacklightToggleRow(
          icon: YaruIcons.color_select,
          title: 'Y-logo light',
          enabled: state.yLogoLightEnabled,
          isApplying: state.isApplying,
          onApply: (v) => bloc.add(YLogoLightSetRequested(v)),
        ),
      if (state.ioPortLightSupported)
        _BacklightToggleRow(
          icon: YaruIcons.thunderbolt,
          title: 'IO-port light',
          enabled: state.ioPortLightEnabled,
          isApplying: state.isApplying,
          onApply: (v) => bloc.add(IoPortLightSetRequested(v)),
        ),
    ];
    if (tiles.isEmpty) return const SizedBox.shrink();
    return _ControlCard(
      title: 'Backlight',
      child: Column(
        children: [
          for (var i = 0; i < tiles.length; i++) ...[
            if (i > 0) const SizedBox(height: 12),
            tiles[i],
          ],
        ],
      ),
    );
  }
}

class _BacklightToggleRow extends StatelessWidget {
  const _BacklightToggleRow({
    required this.icon,
    required this.title,
    required this.enabled,
    required this.isApplying,
    required this.onApply,
    this.writable = true,
  });

  final IconData icon;
  final String title;
  final bool? enabled;
  final bool isApplying;
  final void Function(bool) onApply;
  final bool writable;

  @override
  Widget build(BuildContext context) {
    final on = enabled ?? false;
    final canToggle = writable && !isApplying;

    return _LightingSwitchRow(
      icon: icon,
      title: title,
      value: on,
      subtitle: writable
          ? (on ? 'On' : 'Off')
          : "${on ? 'On' : 'Off'} (read-only)",
      onChanged: canToggle ? onApply : null,
    );
  }
}

class _LightingSwitchRow extends StatelessWidget {
  const _LightingSwitchRow({
    this.switchKey,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });
  final Key? switchKey;
  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return MergeSemantics(
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _pageAccent(context).withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(icon, color: _pageAccent(context), size: 19),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: GestureDetector(
              excludeFromSemantics: true,
              onTap: onChanged == null ? null : () => onChanged!(!value),
              behavior: HitTestBehavior.opaque,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(title, style: textTheme.titleSmall),
                  Text(
                    subtitle,
                    style: textTheme.bodySmall?.copyWith(
                      color: scheme.onSurface.withValues(alpha: 0.56),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 12),
          YaruSwitch(key: switchKey, value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}
