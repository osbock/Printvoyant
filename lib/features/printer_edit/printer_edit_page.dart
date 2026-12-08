import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../core/config_schema.dart';
import '../../core/models.dart';
import '../../core/printer_driver.dart';
import '../../core/printer_status.dart';
import '../../drivers/printer/registry.dart';
import '../../state/providers.dart';
import '../../ui/format.dart';

/// Add or edit a printer. The fields come from the driver's configSchema.
class PrinterEditPage extends ConsumerStatefulWidget {
  const PrinterEditPage({super.key, this.existing});
  final PrinterConfig? existing;

  @override
  ConsumerState<PrinterEditPage> createState() => _PrinterEditPageState();
}

class _PrinterEditPageState extends ConsumerState<PrinterEditPage> {
  final _form = GlobalKey<FormState>();
  late PrinterDriver _driver;
  late final TextEditingController _name;
  final Map<String, TextEditingController> _fields = {};
  final Set<String> _hidden = {};
  bool _testing = false;
  String? _testResult;
  bool? _testOk;
  bool _saving = false;

  bool get _isNew => widget.existing == null;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _driver = (e == null ? null : driverById(e.driverId)) ?? printerDrivers.first;
    _name = TextEditingController(text: e?.name ?? '');
    _resetFields();
  }

  void _resetFields() {
    for (final c in _fields.values) {
      c.dispose();
    }
    _fields.clear();
    final e = widget.existing;
    for (final f in _driver.configSchema) {
      final value = f.isSecret ? e?.secrets[f.key] : e?.settings[f.key] ?? f.defaultValue;
      _fields[f.key] = TextEditingController(text: value?.toString() ?? '');
      if (f.isSecret) _hidden.add(f.key);
    }
  }

  @override
  void dispose() {
    _name.dispose();
    for (final c in _fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  PrinterConfig _build() {
    final settings = <String, Object?>{};
    final secrets = <String, String>{};
    for (final f in _driver.configSchema) {
      final text = _fields[f.key]!.text.trim();
      if (f.isSecret) {
        secrets[f.key] = text;
      } else if (f.type == ConfigFieldType.port) {
        settings[f.key] = int.tryParse(text) ?? f.defaultValue;
      } else {
        settings[f.key] = text;
      }
    }
    final name = _name.text.trim().isEmpty ? (settings['host'] as String? ?? 'Printer') : _name.text.trim();
    final e = widget.existing;
    return PrinterConfig(
      id: e?.id ?? const Uuid().v4(),
      name: name,
      driverId: _driver.id,
      settings: settings,
      secrets: secrets,
      cameras: e?.cameras ?? const [],
    );
  }

  Future<void> _test() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _testing = true;
      _testResult = null;
      _testOk = null;
    });
    final session = _driver.connect(_build());
    String result;
    bool ok = false;
    try {
      final status = await session.status
          .firstWhere((s) => s.connection != PrinterConnection.connecting)
          .timeout(const Duration(seconds: 12));
      if (status.isOnline) {
        final cams = await session.discoverCameras();
        ok = true;
        result = 'Connected: ${describeState(status).label.toLowerCase()}, '
            '${status.temps.length} temperature sensors'
            '${status.tools.length > 1 ? ', ${status.tools.length} toolheads' : ''}, '
            '${cams.isEmpty ? 'no camera found' : '${cams.length} camera${cams.length > 1 ? 's' : ''}'}.';
      } else if (status.connection == PrinterConnection.authError) {
        result = 'The printer wants a login: check the API key.';
      } else {
        result = 'Could not connect: ${status.message ?? 'no answer'}. '
            'Check the address and port, and that the phone is on the same network or VPN.';
      }
    } on TimeoutException {
      result = 'No answer within 12 seconds. Check the address and port.';
    } finally {
      await session.dispose();
    }
    if (!mounted) return;
    setState(() {
      _testing = false;
      _testResult = result;
      _testOk = ok;
    });
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _saving = true);
    await ref.read(printersProvider.notifier).upsert(_build());
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(_isNew ? 'Add printer' : 'Edit printer')),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            DropdownButtonFormField<String>(
              initialValue: _driver.id,
              decoration: const InputDecoration(labelText: 'Printer type'),
              items: [
                for (final d in printerDrivers)
                  DropdownMenuItem(value: d.id, child: Text(d.displayName)),
              ],
              onChanged: _isNew
                  ? (id) => setState(() {
                        _driver = driverById(id!)!;
                        _resetFields();
                      })
                  : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _name,
              decoration: const InputDecoration(labelText: 'Name', hintText: 'e.g. U1'),
              textCapitalization: TextCapitalization.sentences,
            ),
            for (final f in _driver.configSchema) ...[
              const SizedBox(height: 12),
              TextFormField(
                controller: _fields[f.key],
                decoration: InputDecoration(
                  labelText: f.required ? '${f.label} *' : f.label,
                  helperText: f.help,
                  suffixIcon: f.isSecret
                      ? IconButton(
                          icon: Icon(_hidden.contains(f.key) ? Icons.visibility : Icons.visibility_off),
                          onPressed: () => setState(() =>
                              _hidden.contains(f.key) ? _hidden.remove(f.key) : _hidden.add(f.key)),
                        )
                      : null,
                ),
                obscureText: f.isSecret && _hidden.contains(f.key),
                autocorrect: false,
                enableSuggestions: !f.isSecret,
                keyboardType: switch (f.type) {
                  ConfigFieldType.port => TextInputType.number,
                  ConfigFieldType.host => TextInputType.url,
                  _ => TextInputType.text,
                },
                validator: f.validate,
              ),
            ],
            const SizedBox(height: 24),
            Row(
              children: [
                OutlinedButton.icon(
                  onPressed: _testing ? null : _test,
                  icon: _testing
                      ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.network_check),
                  label: const Text('Test connection'),
                ),
                const Spacer(),
                FilledButton(
                  onPressed: _saving ? null : _save,
                  child: const Text('Save'),
                ),
              ],
            ),
            if (_testResult != null) ...[
              const SizedBox(height: 16),
              Card.outlined(
                color: _testOk == true ? theme.colorScheme.secondaryContainer : theme.colorScheme.errorContainer,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(children: [
                    Icon(_testOk == true ? Icons.check_circle : Icons.error_outline),
                    const SizedBox(width: 12),
                    Expanded(child: Text(_testResult!)),
                  ]),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
