/// Key positions, row widths, and accent LEDs used to draw the keyboard preview.
class KeyboardLayout {
  const KeyboardLayout({
    required this.name,
    required this.rows,
    required this.neonLeds,
    required this.mainUnits,
    required this.numpadUnits,
  });

  final String name;
  final List<KeyRow> rows;
  final List<String> neonLeds;
  final double mainUnits;
  final double numpadUnits;

  double get totalUnits => mainUnits + numpadUnits;

  KeyboardLayout withAvailableNeonLeds(List<String> leds) {
    final available = neonLeds.where(leds.contains).toList();
    if (available.length == neonLeds.length) return this;
    return KeyboardLayout(
      name: name,
      rows: rows,
      neonLeds: available,
      mainUnits: mainUnits,
      numpadUnits: numpadUnits,
    );
  }
}

const kLegionAnsiLayout = KeyboardLayout(
  name: 'Legion ANSI with numpad',
  rows: kKeyboardLayout,
  neonLeds: kNeonLeds,
  mainUnits: kMainUnits,
  numpadUnits: kNumpadUnits,
);

/// A key in the preview. Painting uses its OpenRGB [led] name and the cap
/// displays [label]. Width is measured in key units and height in rows.
class KeyCap {
  const KeyCap(this.led, this.label, {this.width = 1, this.height = 1});
  const KeyCap.gap(this.width) : led = '', label = '', height = 1;

  final String led;
  final String label;
  final double width;
  final double height;

  bool get isGap => led.isEmpty;
}

/// The numpad starts at the same column on every row. [height] sets the
/// distance to the next row in key units.
class KeyRow {
  const KeyRow({this.main = const [], this.numpad = const [], this.height = 1});

  final List<KeyCap> main;
  final List<KeyCap> numpad;
  final double height;
}

// Fixed column-group widths (key units). Each row's group content must fit.
const double kMainUnits = 14.5;
const double kNumpadUnits = 4;

/// Positions follow the photographed Legion ANSI keyboard with a numpad.
/// Each key keeps its OpenRGB name so moving it in the preview preserves
/// its LED address and saved colors.
const List<KeyRow> kKeyboardLayout = [
  KeyRow(
    height: 0.75,
    main: [
      KeyCap('Key: Escape', 'Esc', width: kMainUnits / 16),
      KeyCap('Key: F1', 'F1', width: kMainUnits / 16),
      KeyCap('Key: F2', 'F2', width: kMainUnits / 16),
      KeyCap('Key: F3', 'F3', width: kMainUnits / 16),
      KeyCap('Key: F4', 'F4', width: kMainUnits / 16),
      KeyCap('Key: F5', 'F5', width: kMainUnits / 16),
      KeyCap('Key: F6', 'F6', width: kMainUnits / 16),
      KeyCap('Key: F7', 'F7', width: kMainUnits / 16),
      KeyCap('Key: F8', 'F8', width: kMainUnits / 16),
      KeyCap('Key: F9', 'F9', width: kMainUnits / 16),
      KeyCap('Key: F10', 'F10', width: kMainUnits / 16),
      KeyCap('Key: F11', 'F11', width: kMainUnits / 16),
      KeyCap('Key: F12', 'F12', width: kMainUnits / 16),
      KeyCap('Key: Insert', 'Ins', width: kMainUnits / 16),
      KeyCap('Key: Print Screen', 'PrtSc', width: kMainUnits / 16),
      KeyCap('Key: Delete', 'Del', width: kMainUnits / 16),
    ],
    numpad: [
      KeyCap('Key: Home', 'Home'),
      KeyCap('Key: End', 'End'),
      KeyCap('Key: Page Up', 'PgUp'),
      KeyCap('Key: Page Down', 'PgDn'),
    ],
  ),
  // Number row
  KeyRow(
    main: [
      KeyCap('Key: `', '`'),
      KeyCap('Key: 1', '1'),
      KeyCap('Key: 2', '2'),
      KeyCap('Key: 3', '3'),
      KeyCap('Key: 4', '4'),
      KeyCap('Key: 5', '5'),
      KeyCap('Key: 6', '6'),
      KeyCap('Key: 7', '7'),
      KeyCap('Key: 8', '8'),
      KeyCap('Key: 9', '9'),
      KeyCap('Key: 0', '0'),
      KeyCap('Key: -', '-'),
      KeyCap('Key: =', '='),
      KeyCap('Key: Backspace', 'Bksp', width: 1.5),
    ],
    numpad: [
      KeyCap('Key: Num Lock', 'Num'),
      KeyCap('Key: Number Pad /', '/'),
      KeyCap('Key: Number Pad *', '*'),
      KeyCap('Key: Number Pad -', '-'),
    ],
  ),
  // Tab row
  KeyRow(
    main: [
      KeyCap('Key: Tab', 'Tab', width: 1.5),
      KeyCap('Key: Q', 'Q'),
      KeyCap('Key: W', 'W'),
      KeyCap('Key: E', 'E'),
      KeyCap('Key: R', 'R'),
      KeyCap('Key: T', 'T'),
      KeyCap('Key: Y', 'Y'),
      KeyCap('Key: U', 'U'),
      KeyCap('Key: I', 'I'),
      KeyCap('Key: O', 'O'),
      KeyCap('Key: P', 'P'),
      KeyCap('Key: [', '['),
      KeyCap('Key: ]', ']'),
      KeyCap('Key: \\ (ANSI)', '\\'),
    ],
    numpad: [
      KeyCap('Key: Number Pad 7', '7'),
      KeyCap('Key: Number Pad 8', '8'),
      KeyCap('Key: Number Pad 9', '9'),
      KeyCap('Key: Number Pad +', '+', height: 2),
    ],
  ),
  // Caps row
  KeyRow(
    main: [
      KeyCap('Key: Caps Lock', 'Caps', width: 1.75),
      KeyCap('Key: A', 'A'),
      KeyCap('Key: S', 'S'),
      KeyCap('Key: D', 'D'),
      KeyCap('Key: F', 'F'),
      KeyCap('Key: G', 'G'),
      KeyCap('Key: H', 'H'),
      KeyCap('Key: J', 'J'),
      KeyCap('Key: K', 'K'),
      KeyCap('Key: L', 'L'),
      KeyCap('Key: ;', ';'),
      KeyCap("Key: '", "'"),
      KeyCap('Key: Enter', 'Enter', width: 1.75),
    ],
    numpad: [
      KeyCap('Key: Number Pad 4', '4'),
      KeyCap('Key: Number Pad 5', '5'),
      KeyCap('Key: Number Pad 6', '6'),
    ],
  ),
  // Shift row
  KeyRow(
    main: [
      KeyCap('Key: Left Shift', 'Shift', width: 2),
      KeyCap('Key: Z', 'Z'),
      KeyCap('Key: X', 'X'),
      KeyCap('Key: C', 'C'),
      KeyCap('Key: V', 'V'),
      KeyCap('Key: B', 'B'),
      KeyCap('Key: N', 'N'),
      KeyCap('Key: M', 'M'),
      KeyCap('Key: ,', ','),
      KeyCap('Key: .', '.'),
      KeyCap('Key: /', '/'),
      KeyCap('Key: Right Shift', 'Shift', width: 2.5),
    ],
    numpad: [
      KeyCap('Key: Number Pad 1', '1'),
      KeyCap('Key: Number Pad 2', '2'),
      KeyCap('Key: Number Pad 3', '3'),
      KeyCap('Key: Number Pad Enter', 'Ent', height: 2),
    ],
  ),
  // Bottom row
  KeyRow(
    main: [
      KeyCap('Key: Left Control', 'Ctrl'),
      KeyCap('Key: Left Fn', 'Fn'),
      KeyCap('Key: Left Windows', 'Win'),
      KeyCap('Key: Left Alt', 'Alt'),
      KeyCap('Key: Space', '', width: 5.25),
      KeyCap('Key: Right Alt', 'Alt'),
      KeyCap('Key: Right Control', 'Ctrl'),
      KeyCap.gap(1.25),
      KeyCap('Key: Up Arrow', '↑'),
    ],
    numpad: [
      KeyCap('Key: Number Pad 0', '0', width: 2),
      KeyCap('Key: Number Pad .', '.'),
    ],
  ),
  KeyRow(
    main: [
      KeyCap.gap(11.5),
      KeyCap('Key: Left Arrow', '←'),
      KeyCap('Key: Down Arrow', '↓'),
      KeyCap('Key: Right Arrow', '→'),
    ],
  ),
];

/// Named key regions for one-tap "quick fill", mapped to their OpenRGB LED
/// names. Names that a given device doesn't expose are simply skipped.
final Map<String, List<String>> kKeyboardRegions = {
  'Function': [
    'Key: Escape',
    for (var i = 1; i <= 12; i++) 'Key: F$i',
    'Key: Print Screen',
  ],
  'Numbers': [
    'Key: `',
    for (final c in '1234567890'.split('')) 'Key: $c',
    'Key: -',
    'Key: =',
  ],
  'Letters': [
    for (final c in 'ABCDEFGHIJKLMNOPQRSTUVWXYZ'.split('')) 'Key: $c',
  ],
  'WASD': ['Key: W', 'Key: A', 'Key: S', 'Key: D'],
  'Numpad': [
    'Key: Num Lock',
    for (final s in [
      '/',
      '*',
      '-',
      '7',
      '8',
      '9',
      '+',
      '4',
      '5',
      '6',
      '1',
      '2',
      '3',
      '0',
      '.',
      'Enter',
    ])
      'Key: Number Pad $s',
  ],
  'Arrows': [
    'Key: Up Arrow',
    'Key: Down Arrow',
    'Key: Left Arrow',
    'Key: Right Arrow',
  ],
  'Modifiers': [
    'Key: Left Control',
    'Key: Left Fn',
    'Key: Left Windows',
    'Key: Left Alt',
    'Key: Space',
    'Key: Right Alt',
    'Key: Right Control',
    'Key: Left Shift',
    'Key: Right Shift',
    'Key: Caps Lock',
    'Key: Tab',
    'Key: Enter',
    'Key: Backspace',
  ],
  'Neon': kNeonLeds,
};

/// The perimeter "Neon" accent LED names, in order.
const List<String> kNeonLeds = [
  'Neon group 1',
  'Neon group 2',
  'Neon group 3',
  'Neon group 4',
  'Neon group 5',
  'Neon group 6',
  'Neon group 7',
  'Neon group 8',
  'Neon group 9',
  'Neon group 10',
];
