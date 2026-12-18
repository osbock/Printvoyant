// Printvoyant: watch 3D printers and their cameras.
// Copyright (C) 2026 Printvoyant contributors. GPL-3.0-or-later; see LICENSE.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/tv_pairing.dart';
import '../../state/providers.dart';

/// Sends printers, logins included, to the Printvoyant TV app (spec §6.5).
class SendToTvPage extends ConsumerStatefulWidget {
  const SendToTvPage({super.key, this.link});

  /// Address and code from a scanned QR code, if any.
  final PairLink? link;

  @override
  ConsumerState<SendToTvPage> createState() => _SendToTvPageState();
}

class _SendToTvPageState extends ConsumerState<SendToTvPage> {
  late final _address = TextEditingController(text: widget.link?.address ?? '');
  late final _code = TextEditingController(text: widget.link?.code ?? '');
  final _form = GlobalKey<FormState>();
  Set<String>? _chosen;
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _address.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (!_form.currentState!.validate()) return;
    final all = ref.read(printersProvider).value ?? const [];
    final printers = all.where((p) => _chosen!.contains(p.id)).toList();
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final n = await sendPrintersToTv(
        address: _address.text,
        code: _code.text,
        printers: printers,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(n == 1 ? 'Sent 1 printer to the TV' : 'Sent $n printers to the TV')),
      );
      Navigator.of(context).pop();
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final printers = ref.watch(printersProvider).value ?? const [];
    _chosen ??= {for (final p in printers) p.id};
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Send to TV')),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              'On the TV, open Printvoyant and choose Add printers. Scan its QR code '
              'with this phone\'s camera, or type the address and code it shows.',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _address,
              decoration: const InputDecoration(
                labelText: 'TV address',
                hintText: '192.168.1.20:$tvPairPort',
                border: OutlineInputBorder(),
              ),
              keyboardType: TextInputType.url,
              autocorrect: false,
              validator: (v) => (v ?? '').trim().isEmpty ? 'Enter the address the TV shows' : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _code,
              decoration: const InputDecoration(
                labelText: 'Code',
                hintText: 'XXXXX-XXXXX',
                border: OutlineInputBorder(),
              ),
              textCapitalization: TextCapitalization.characters,
              autocorrect: false,
              validator: (v) =>
                  normalizePairCode(v ?? '').length != 10 ? 'The code has 10 letters and digits' : null,
            ),
            const SizedBox(height: 20),
            Text('Printers to send', style: theme.textTheme.titleSmall),
            for (final p in printers)
              CheckboxListTile(
                value: _chosen!.contains(p.id),
                onChanged: (v) => setState(() => v == true ? _chosen!.add(p.id) : _chosen!.remove(p.id)),
                title: Text(p.name),
                subtitle: Text(p.host),
                contentPadding: EdgeInsets.zero,
              ),
            const SizedBox(height: 8),
            Text(
              'Their logins and access codes go too, encrypted, so the TV can connect. '
              'Send only to your own TV.',
              style: theme.textTheme.bodySmall,
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
            ],
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _sending || _chosen!.isEmpty ? null : _send,
              icon: _sending
                  ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.send_to_mobile),
              label: Text(_sending ? 'Waiting for the TV…' : 'Send'),
            ),
          ],
        ),
      ),
    );
  }
}
