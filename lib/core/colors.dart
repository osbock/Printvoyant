/// `D81B60FF` (RRGGBBAA, as Moonraker and Bambu report) -> 0xFFD81B60.
int? rgbaToArgb(String? rgba) {
  if (rgba == null) return null;
  final s = rgba.replaceAll('#', '');
  if (s.length != 8 && s.length != 6) return null;
  final v = int.tryParse(s, radix: 16);
  if (v == null) return null;
  if (s.length == 6) return 0xFF000000 | v;
  return ((v & 0xFF) << 24) | (v >> 8);
}
