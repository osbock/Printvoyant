import 'dart:io';

/// Resolves `.local` names once and reuses the address: on macOS every
/// lookup by name took ~5 s in M0 (spikes/m0-prusa-mk3-9s.md), and Android
/// varies. Plain IPs and normal DNS names pass through unchanged.
class HostResolver {
  HostResolver(this.host);

  final String host;
  String? _resolved;

  bool get _needsLookup => host.toLowerCase().endsWith('.local');

  /// The host to put in URLs: an IP for `.local` names, else [host].
  Future<String> address() async {
    if (!_needsLookup) return host;
    if (_resolved != null) return _resolved!;
    final found = await InternetAddress.lookup(host).timeout(const Duration(seconds: 10));
    final v4 = found.where((a) => a.type == InternetAddressType.IPv4);
    _resolved = (v4.isNotEmpty ? v4.first : found.first).address;
    return _resolved!;
  }

  /// Call when the cached address stops answering.
  void forget() => _resolved = null;
}
