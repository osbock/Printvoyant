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
  late bool _controls;

  /// Settings the printer taught us during Test connection (Bambu serial
  /// and certificate pin).
  final Map<String, Object?> _learned = {};
  late List<CameraConfig> _cameras;

  /// Ids of cameras the printer reports that are switched off.
  late Set<String> _hiddenCameras;

  /// Camera passwords (`camera.<id>.password`), kept with the printer's
  /// secrets. An empty value deletes the stored one.
  final Map<String, String> _cameraSecrets = {};

  bool get _isNew => widget.existing == null;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _driver =
        (e == null ? null : driverById(e.driverId)) ?? printerDrivers.first;
    _name = TextEditingController(text: e?.name ?? '');
    _cameras = [...?e?.cameras];
    _hiddenCameras = {...?e?.hiddenCameras};
    _controls = e?.controlsEnabled ?? false;
    _cameraSecrets.addAll({
      for (final s in (e?.secrets ?? const <String, String>{}).entries)
        if (s.key.startsWith('camera.')) s.key: s.value,
    });
    _resetFields();
  }

  void _resetFields() {
    for (final c in _fields.values) {
      c.dispose();
    }
    _fields.clear();
    final e = widget.existing;
    for (final f in _driver.configSchema) {
      final value = f.isSecret
          ? e?.secrets[f.key]
          : e?.settings[f.key] ?? f.defaultValue;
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
    final e = widget.existing;
    // Keep keys the form doesn't show (learned ones), unless the address
    // changed: then it may be another printer, so learn them again.
    final settings = <String, Object?>{
      if (e != null && e.driverId == _driver.id) ...e.settings,
    };
    if (e != null && e.host != _fields['host']?.text.trim()) {
      for (final k in _driver.learnedKeys) {
        settings.remove(k);
      }
    }
    settings.addAll(_learned);
    settings['controls'] = _controls;
    if (_hiddenCameras.isEmpty) {
      settings.remove('hiddenCameras');
    } else {
      settings['hiddenCameras'] = _hiddenCameras.toList();
    }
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
    final name = _name.text.trim().isEmpty
        ? (settings['host'] as String? ?? 'Printer')
        : _name.text.trim();
    return PrinterConfig(
      id: e?.id ?? const Uuid().v4(),
      name: name,
      driverId: _driver.id,
      settings: settings,
      secrets: {...secrets, ..._cameraSecrets},
      cameras: List.unmodifiable(_cameras),
    );
  }

  bool get _missingLearned {
    final c = _build();
    return _driver.learnedKeys.any((k) => c.settings[k] == null);
  }

  Future<bool> _test() async {
    if (!_form.currentState!.validate()) return false;
    _learned.clear();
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
        _learned.addAll(session.learnedSettings);
        result =
            'Connected: ${describeState(status).label.toLowerCase()}, '
            '${status.temps.length} temperature sensors'
            '${status.tools.length > 1 ? ', ${status.tools.length} toolheads' : ''}, '
            '${cams.isEmpty ? 'no camera found' : '${cams.length} camera${cams.length > 1 ? 's' : ''}'}.';
      } else if (status.connection == PrinterConnection.authError) {
        result = status.message ?? 'The printer did not accept the login.';
      } else {
        result =
            'Could not connect: ${status.message ?? 'no answer'}. '
            'Check the address and port, and that the phone is on the same network or VPN.';
      }
    } on TimeoutException {
      result = 'No answer within 12 seconds. Check the address and port.';
    } finally {
      await session.dispose();
    }
    if (!mounted) return ok;
    setState(() {
      _testing = false;
      _testResult = result;
      _testOk = ok;
    });
    return ok;
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _saving = true);
    // A Bambu must be reached once to learn its serial and certificate.
    if (_missingLearned && !await _test()) {
      if (mounted) setState(() => _saving = false);
      return;
    }
    await ref.read(printersProvider.notifier).upsert(_build());
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _editCamera(CameraConfig? existing) async {
    final result = await showDialog<(CameraConfig, String?)>(
      context: context,
      builder: (_) => _CameraDialog(
        existing: existing,
        hasPassword:
            existing != null &&
            (_cameraSecrets[existing.passwordKey] ?? '').isNotEmpty,
      ),
    );
    if (result == null || !mounted) return;
    final (cam, password) = result;
    setState(() {
      final i = _cameras.indexWhere((c) => c.id == cam.id);
      i >= 0 ? _cameras[i] = cam : _cameras.add(cam);
      if ((cam.username ?? '').isEmpty) {
        _cameraSecrets[cam.passwordKey] = '';
      } else if (password != null) {
        _cameraSecrets[cam.passwordKey] = password;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final e = widget.existing;
    final reported = e == null || e.driverId != _driver.id
        ? const <CameraConfig>[]
        : ref.watch(printerCamerasProvider(e.id)).value ?? const <CameraConfig>[];
    return Scaffold(
      appBar: AppBar(title: Text(_isNew ? 'Add printer' : 'Edit printer')),
      body: Form(
        key: _form,
        child: ListView(
          // Clear of the system navigation bar (edge-to-edge on Android),
          // which otherwise covers the Save button.
          padding: const EdgeInsets.all(16) +
              EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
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
              decoration: const InputDecoration(
                labelText: 'Name',
                hintText: 'e.g. U1',
              ),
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
                          icon: Icon(
                            _hidden.contains(f.key)
                                ? Icons.visibility
                                : Icons.visibility_off,
                          ),
                          onPressed: () => setState(
                            () => _hidden.contains(f.key)
                                ? _hidden.remove(f.key)
                                : _hidden.add(f.key),
                          ),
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
            const SizedBox(height: 12),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Job controls'),
              subtitle: Text(
                _driver.id == 'bambu'
                    ? 'Pause, resume and cancel prints from this phone. '
                          'Needs Developer Mode on the printer.'
                    : 'Pause, resume and cancel prints from this phone. '
                          'Off: monitor only.',
              ),
              value: _controls,
              onChanged: (v) => setState(() => _controls = v),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Text('Cameras', style: theme.textTheme.titleSmall),
                const Spacer(),
                TextButton.icon(
                  onPressed: () => _editCamera(null),
                  icon: const Icon(Icons.add),
                  label: const Text('Add camera'),
                ),
              ],
            ),
            if (_cameras.isEmpty && reported.isEmpty)
              Text(
                _driver.id == 'prusalink'
                    ? 'PrusaLink has no camera. Add a webcam by its MJPEG or snapshot address.'
                    : 'Cameras the printer reports appear on their own. Add others here.',
                style: theme.textTheme.bodySmall,
              ),
            for (final c in _cameras)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.videocam_outlined),
                title: Text(c.name),
                subtitle: Text(
                  c.url.toString(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () => _editCamera(c),
                trailing: IconButton(
                  icon: const Icon(Icons.delete_outline),
                  tooltip: 'Remove camera',
                  onPressed: () => setState(() {
                    _cameras.remove(c);
                    _cameraSecrets[c.passwordKey] = '';
                  }),
                ),
              ),
            for (final c in reported)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                secondary: const Icon(Icons.videocam_outlined),
                title: Text(c.name),
                subtitle: Text(
                  'From the printer · ${c.url.replace(userInfo: '')}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                value: !_hiddenCameras.contains(c.id),
                onChanged: (show) => setState(
                  () => show ? _hiddenCameras.remove(c.id) : _hiddenCameras.add(c.id),
                ),
              ),
            if (reported.isNotEmpty)
              Text(
                'To give a printer camera a login, turn it off and add it '
                'with Add camera.',
                style: theme.textTheme.bodySmall,
              ),
            const SizedBox(height: 24),
            Row(
              children: [
                OutlinedButton.icon(
                  onPressed: _testing ? null : () => unawaited(_test()),
                  icon: _testing
                      ? const SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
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
                color: _testOk == true
                    ? theme.colorScheme.secondaryContainer
                    : theme.colorScheme.errorContainer,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      Icon(
                        _testOk == true
                            ? Icons.check_circle
                            : Icons.error_outline,
                      ),
                      const SizedBox(width: 12),
                      Expanded(child: Text(_testResult!)),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Add or edit a user camera: an MJPEG stream or a still-image URL.
class _CameraDialog extends StatefulWidget {
  const _CameraDialog({this.existing, this.hasPassword = false});
  final CameraConfig? existing;
  final bool hasPassword;

  @override
  State<_CameraDialog> createState() => _CameraDialogState();
}

class _CameraDialogState extends State<_CameraDialog> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(
    text: widget.existing?.name ?? 'Camera',
  );
  late final _url = TextEditingController(
    text: widget.existing?.url.toString() ?? '',
  );
  late final _snapshot = TextEditingController(
    text: widget.existing?.snapshotUrl?.toString() ?? '',
  );
  late final _user = TextEditingController(
    text: widget.existing?.username ?? '',
  );
  final _password = TextEditingController();
  bool _hidePassword = true;
  late CameraKind _kind = widget.existing?.kind ?? CameraKind.mjpeg;
  late int _rotation = widget.existing?.rotation ?? 0;

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    _snapshot.dispose();
    _user.dispose();
    _password.dispose();
    super.dispose();
  }

  static String? _validUrl(
    String? v, {
    bool required = true,
    bool rtsp = false,
  }) {
    final t = v?.trim() ?? '';
    if (t.isEmpty) return required ? 'Required' : null;
    final u = Uri.tryParse(t);
    final schemes = rtsp ? const ['rtsp', 'rtsps'] : const ['http', 'https'];
    if (u == null || !schemes.contains(u.scheme) || u.host.isEmpty) {
      return rtsp
          ? 'An rtsp:// or rtsps:// address'
          : 'An http:// or https:// address';
    }
    if (u.userInfo.isNotEmpty) {
      return 'Put the login in the fields below, not in the address';
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.existing == null ? 'Add camera' : 'Edit camera'),
      content: Form(
        key: _form,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: _name,
                decoration: const InputDecoration(labelText: 'Name'),
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<CameraKind>(
                initialValue: _kind,
                decoration: const InputDecoration(labelText: 'Type'),
                items: const [
                  DropdownMenuItem(
                    value: CameraKind.mjpeg,
                    child: Text('MJPEG stream'),
                  ),
                  DropdownMenuItem(
                    value: CameraKind.rtsp,
                    child: Text('RTSP stream'),
                  ),
                  DropdownMenuItem(
                    value: CameraKind.snapshot,
                    child: Text('Still image (refreshed)'),
                  ),
                ],
                onChanged: (k) => setState(() => _kind = k!),
              ),
              const SizedBox(height: 8),
              TextFormField(
                controller: _url,
                decoration: InputDecoration(
                  labelText: _kind == CameraKind.snapshot
                      ? 'Image address'
                      : 'Stream address',
                  hintText: _kind == CameraKind.rtsp
                      ? 'rtsp://camera.local:554/ch0'
                      : _kind == CameraKind.mjpeg
                      ? 'http://camera.local/stream.mjpg'
                      : 'http://camera.local/snapshot.jpg',
                ),
                keyboardType: TextInputType.url,
                autocorrect: false,
                validator: (v) => _validUrl(v, rtsp: _kind == CameraKind.rtsp),
              ),
              if (_kind == CameraKind.rtsp) ...[
                const SizedBox(height: 8),
                TextFormField(
                  controller: _user,
                  decoration: const InputDecoration(
                    labelText: 'User (if the camera wants one)',
                  ),
                  autocorrect: false,
                ),
                const SizedBox(height: 8),
                TextFormField(
                  controller: _password,
                  obscureText: _hidePassword,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(
                    labelText: 'Password',
                    hintText: widget.hasPassword ? 'Unchanged' : null,
                    suffixIcon: IconButton(
                      icon: Icon(
                        _hidePassword ? Icons.visibility : Icons.visibility_off,
                      ),
                      onPressed: () =>
                          setState(() => _hidePassword = !_hidePassword),
                    ),
                  ),
                ),
              ],
              if (_kind != CameraKind.snapshot) ...[
                const SizedBox(height: 8),
                TextFormField(
                  controller: _snapshot,
                  decoration: const InputDecoration(
                    labelText: 'Snapshot address (optional)',
                    helperText:
                        'Used for dashboard tiles instead of the stream',
                  ),
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  validator: (v) => _validUrl(v, required: false),
                ),
              ],
              const SizedBox(height: 8),
              DropdownButtonFormField<int>(
                initialValue: _rotation,
                decoration: const InputDecoration(labelText: 'Rotation'),
                items: [
                  for (final r in [0, 90, 180, 270])
                    DropdownMenuItem(value: r, child: Text('$r°')),
                ],
                onChanged: (r) => setState(() => _rotation = r!),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            if (!_form.currentState!.validate()) return;
            final snap = _snapshot.text.trim();
            final password = _password.text;
            Navigator.pop<(CameraConfig, String?)>(context, (
              CameraConfig(
                id: widget.existing?.id ?? const Uuid().v4(),
                name: _name.text.trim().isEmpty ? 'Camera' : _name.text.trim(),
                kind: _kind,
                url: Uri.parse(_url.text.trim()),
                snapshotUrl: _kind != CameraKind.snapshot && snap.isNotEmpty
                    ? Uri.parse(snap)
                    : null,
                username:
                    _kind == CameraKind.rtsp && _user.text.trim().isNotEmpty
                    ? _user.text.trim()
                    : null,
                rotation: _rotation,
                flipHorizontal: widget.existing?.flipHorizontal ?? false,
                flipVertical: widget.existing?.flipVertical ?? false,
                startPaused: widget.existing?.startPaused ?? false,
              ),
              password.isEmpty ? null : password,
            ));
          },
          child: const Text('OK'),
        ),
      ],
    );
  }
}
