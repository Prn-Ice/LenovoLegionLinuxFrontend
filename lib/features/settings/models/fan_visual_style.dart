/// Visual style for the dual-fan cooling header on the Fans page.
enum FanVisualStyle {
  flat('Flat', 'Flat 2D Yaru schematic'),
  machined('Machined', 'Shaded hardware view');

  const FanVisualStyle(this.label, this.description);

  final String label;
  final String description;
}
