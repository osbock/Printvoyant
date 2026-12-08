// A driver describes the settings it needs; the add/edit printer form is
// generated from this list, so a new driver gets its setup screen for free.

enum ConfigFieldType { text, host, port, secret, toggle }

class ConfigField {
  const ConfigField({
    required this.key,
    required this.label,
    required this.type,
    this.defaultValue,
    this.required = false,
    this.help,
  });

  final String key;
  final String label;
  final ConfigFieldType type;
  final Object? defaultValue;
  final bool required;
  final String? help;

  /// Secrets go to secure storage, never into the printers file.
  bool get isSecret => type == ConfigFieldType.secret;

  /// Null if valid, else a message for the form.
  String? validate(Object? value) {
    final text = value?.toString().trim() ?? '';
    if (text.isEmpty) return required ? '$label is required' : null;
    switch (type) {
      case ConfigFieldType.port:
        final n = int.tryParse(text);
        if (n == null || n < 1 || n > 65535) return 'Enter a port from 1 to 65535';
      case ConfigFieldType.host:
        if (text.contains('://') || text.contains('/') || text.contains(' ')) {
          return 'Enter only an address, like 192.168.1.50 or printer.local';
        }
      default:
        break;
    }
    return null;
  }
}
